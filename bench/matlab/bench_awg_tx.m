function result = bench_awg_tx(cfg)
%BENCH_AWG_TX 停播台架 AWG、连续播放单帧或按历元计划播放指定批次。
%
% 功能说明：
%   固定 CH1/3/4 电平及双帧同步标记。保留原分批单次播放脚本，循环
%   多帧单独记录批次和可用历元。仅计划时不连接仪器，停播时跳过场景构建。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。waveform 默认 zxt4，可选 rcs10、
%         multiframe 或 rv_rf。zxt4、rcs10 用 epochSec 指定单帧 RV 起始历元
%         (s，非负有限实数标量，默认 0)。rv_rf 仅发射 1.2 ms 六段 RV，采用 zxt4，
%         applyMicroMotion 默认 false。多帧需 sessionDir，targetModel 默认 zxt4，可选 rcs10。
%         frameEpochsSec 为递增秒向量，默认 0:0.2:2。firstFrameId 默认 0
%         (uint32 范围)，framesPerBatch、batchIndex 默认 1，maxBatchSamplesAwg
%         默认 2e9 点，scheduleOnly 默认 false。playbackMode 默认 "arb"，
%         可选 "sequence"。cyclicSequence 默认 false，启用后默认每批 3 帧、
%         上限 8e9 点、overlapFrames 默认 1（否则 0）。stopOutput 默认 false，
%         启用时仅停止播放并关闭输出。targetIndices 默认 []（全部
%         10 个目标），非空为一基索引。也可用 targetsJson 路径或
%         customTargets 结构数组指定 1..10 个目标。ipAddress 默认 192.168.1.3。
%         useMock 默认 false，true 时使用模拟连接并将复合帧缩短为一个 ISAR 脉冲。
%         resultJsonPath 为可选摘要路径。
%
% 输出参数：
%   result - 标量 struct，含波形、目标数、电平 (V)、计划路径、批数和上传摘要。
%            单帧另含 epochSec (1×1 double，s)，rv_rf 固定为 0。停播时含 stop 状态。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
defaults = struct('waveform',"zxt4",'targetModel',"zxt4",'sessionDir',"", ...
    'playbackMode',"arb",'cyclicSequence',false,'overlapFrames',0,'stopOutput',false, ...
    'epochSec',0,'frameEpochsSec',0:0.2:2,'firstFrameId',0,'framesPerBatch',1,'batchIndex',1, ...
    'maxBatchSamplesAwg',2e9,'scheduleOnly',false,'useMock',false,'applyMicroMotion',false, ...
    'targetIndices',[],'targetsJson',"",'customTargets',[], ...
    'ipAddress',"192.168.1.3",'resultJsonPath',"");
% 仅接收白名单配置，避免隐藏在 awg 或 hilCfg 子树中的电平/驱动覆盖。
extra = setdiff(fieldnames(cfg),[fieldnames(defaults);{'mode'}]);
assert(isempty(extra),'bench:AwgConfig','不允许覆盖台架设置或传入未知字段 %s。',strjoin(extra,', '));
if isfield(cfg,'cyclicSequence')
    validateattributes(cfg.cyclicSequence,{'logical','numeric'},{'scalar','binary'});
    if cfg.cyclicSequence
        defaults.overlapFrames = 1;
        defaults.framesPerBatch = 3;
        defaults.maxBatchSamplesAwg = 8e9;
    end
end
for name = string(fieldnames(defaults)).'
    if ~isfield(cfg,name), cfg.(name) = defaults.(name); end
end
mustBeTextScalar(cfg.waveform);
mustBeTextScalar(cfg.targetModel);
mustBeTextScalar(cfg.playbackMode);
cfg.playbackMode = lower(string(cfg.playbackMode));
mustBeMember(cfg.playbackMode,["arb","sequence"]);
validateattributes(cfg.overlapFrames,{'numeric'},{'scalar','integer','nonnegative','finite'});
validateattributes(cfg.stopOutput,{'logical','numeric'},{'scalar','binary'});
waveform = lower(string(cfg.waveform));
model = lower(string(cfg.targetModel));
mustBeMember(waveform,["zxt4","rcs10","multiframe","rv_rf"]);
mustBeMember(model,["zxt4","rcs10"]);
validateattributes(cfg.epochSec,{'numeric'},{'real','finite','scalar','nonnegative'});
validateattributes(cfg.useMock,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.scheduleOnly,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.applyMicroMotion,{'logical','numeric'},{'scalar','binary'});
mustBeTextScalar(cfg.ipAddress);
mustBeNonzeroLengthText(cfg.ipAddress);
mustBeTextScalar(cfg.resultJsonPath);
if strlength(string(cfg.resultJsonPath)) > 0
    [~,stem,ext] = fileparts(cfg.resultJsonPath);
    assert(~any(strcmpi(string(stem)+ext,["epoch_schedule.json","awg_cyclic_batch.json"])), ...
        'bench:Output','摘要路径不能指向计划。');
end
awg = struct('ipAddress',string(cfg.ipAddress),'useMock',logical(cfg.useMock), ...
    'timeoutSec',240,'markerMode',"ch3_ch4",'ch3MarkerType',"frame_sync", ...
    'ch4MarkerType',"frame_sync",'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5]);
if cfg.stopOutput
    assert(~cfg.scheduleOnly && ~cfg.cyclicSequence,'bench:AwgConfig','停播与计划、循环上传互斥。');
    hilCfg = hil_default_config(struct('awg',awg));
    result = struct('stopOutput',true,'awg',awg,'stop',hil_awg_stop(hilCfg));
    save_result(cfg.resultJsonPath,result,'AWG_STOP_DONE');
    return
end
assert(~cfg.cyclicSequence || waveform=="multiframe",'bench:AwgConfig','仅多帧支持循环分批。');
assert(cfg.cyclicSequence || cfg.overlapFrames==0,'bench:AwgConfig','重叠帧需要循环分批。');
if waveform == "multiframe"
    mustBeTextScalar(cfg.sessionDir);
    assert(isfolder(cfg.sessionDir),'bench:Session','多帧需要已有会话目录。');
    validateattributes(cfg.frameEpochsSec,{'numeric'},{'real','finite','vector','increasing'});
    assert(numel(cfg.frameEpochsSec)>=2,'bench:Epochs','至少需要两个历元。');
    validateattributes(cfg.firstFrameId,{'numeric'},{'scalar','integer','>=',0,'<',2^32});
    for name = ["framesPerBatch","batchIndex","maxBatchSamplesAwg"]
        validateattributes(cfg.(name),{'numeric'},{'scalar','integer','positive','<=',flintmax});
    end
else
    assert(~cfg.scheduleOnly,'bench:ScheduleOnly','仅多帧支持 scheduleOnly。');
    model = waveform;
end

[sim,summary] = bench_apply_targets_config(rv_isar_default_config(),cfg);
sim.switches.runMode = "both";
waveformType = "composite_rf";
epochSec = 0;
if ismember(waveform,["zxt4","rcs10"])
    epochSec = cfg.epochSec;
elseif waveform == "rv_rf"
    model = "zxt4";
    sim.switches.runMode = "rv";
    waveformType = waveform;
end
sim.isar.bodyRotationMode = "coneSpin";
if model == "rcs10"
    sim.scatterer.modelTypes = "rcs_cone";
    sim.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
end
if cfg.useMock
    % 保持 64 GSa/s、完整 RV 和真实目标距离，缩短离线负载。
    sim.isar.Na = 1;
end
hilCfg = hil_default_config(struct('simCfg',sim,'awg',awg, ...
    'tx',struct('waveformType',waveformType,'frameEpochsSec',epochSec)));
result = struct('waveform',waveform,'targetModel',model,'targetCount',summary.targetCount, ...
    'targets',summary.targets, ...
    'awg',awg,'scheduleOnly',logical(cfg.scheduleOnly),'schedulePath',"", ...
    'batchIndex',cfg.batchIndex,'numBatches',1,'upload',[]);
if waveform == "multiframe"
    if cfg.cyclicSequence
        scene = rv_isar_build_scene(hilCfg.simCfg);
        planned = plan_cyclic(scene,hilCfg,cfg,model,summary.targets);
        result.cyclicSequence = true;
        result.playbackMode = cfg.playbackMode;
        result.batchEpochsSec = planned.batchTable.epochsSec{cfg.batchIndex};
        result.validEpochsSec = planned.batchTable.validEpochsSec{cfg.batchIndex};
        if ~cfg.scheduleOnly
            hilCfg.tx.frameEpochsSec = result.batchEpochsSec;
            stream = hil_stream_composite_rf(scene,hilCfg);
            info = upload_stream(stream,hilCfg,cfg.playbackMode,"continuous");
        end
    else
        planned = run_batch(hilCfg,cfg);
        if ~cfg.scheduleOnly, info = planned.uploads{cfg.batchIndex}; end
    end
    result.schedulePath = planned.schedulePath;
    result.numBatches = height(planned.batchTable);
    result.batches = table2struct(planned.batchTable);
    result.firstFrameId = cfg.firstFrameId;
else
    scene = rv_isar_build_scene(hilCfg.simCfg);
    if waveform == "rv_rf"
        result.applyMicroMotion = logical(cfg.applyMicroMotion);
        stream = hil_stream_rv_rf(scene,hilCfg,struct('applyMicroMotion',result.applyMicroMotion));
    else
        stream = hil_stream_composite_rf(scene,hilCfg,struct('priorMotion',[]));
    end
    result.epochSec = stream.plan.frames.epochSec;
    info = upload_stream(stream,hilCfg,cfg.playbackMode,"continuous");
end
marker = 'AWG_SCHEDULE_DONE';
if ~cfg.scheduleOnly
    result.upload = rmfield(info,intersect(fieldnames(info),{'mockSnapshot','scpiLog'}));
    fprintf('AWG batch %d/%d samples=%d elapsed=%.2f s\n', ...
        cfg.batchIndex,result.numBatches,info.totalSamples,info.elapsedSec);
    marker = 'AWG_TX_DONE';
end
save_result(cfg.resultJsonPath,result,marker);
end

function save_result(path,result,marker)
%SAVE_RESULT 保存可选的 JSON 摘要并打印结束标记。
% 功能说明：先写摘要后报告成功，停播和上传共用。
% 输入参数：path 为文件路径，result 为标量结构，marker 为字符向量。
% 输出参数：无。
if strlength(string(path)) > 0
    [fid,msg] = fopen(path,'w','n','UTF-8');
    assert(fid>=0,'bench:Output','%s',msg);
    guard = onCleanup(@() fclose(fid));
    fprintf(fid,'%s\n',jsonencode(result));
end
fprintf('%s\n',marker);
end

function planned = plan_cyclic(scene,hilCfg,cfg,model,targets)
%PLAN_CYCLIC 校验循环批容量并为选定批次保存独立的会话计划。
% 功能说明：以实际单帧的对齐点数为准，短尾批向前补足三帧，禁止覆盖不同计划。
% 输入参数：scene、hilCfg、cfg 为场景和配置标量结构，model 为目标模型名，
%   targets 为 N×1 目标真值结构数组。
% 输出参数：planned 为含 batchTable 和 schedulePath 的标量结构。
epochs = double(cfg.frameEpochsSec(:).');
assert(numel(epochs)>=3 && cfg.framesPerBatch>=3,'bench:CyclicFrames','循环解卷每批至少需要三个历元。');
one = hil_plan_waveforms(scene,hilCfg);
assert(cfg.framesPerBatch<=floor(double(cfg.maxBatchSamplesAwg)/one.totalSamplesAwg), ...
    'hil:BatchCapacity','每帧 %d 点，%d 帧超过每批 %d 点上限。', ...
    one.totalSamplesAwg,cfg.framesPerBatch,cfg.maxBatchSamplesAwg);
batches = hil_plan_overlap_batches(epochs,cfg.framesPerBatch,cfg.overlapFrames,3);
batches.samplesAwg = batches.numFrames*one.totalSamplesAwg;
b = cfg.batchIndex;
assert(b<=height(batches),'hil:BatchIndex','批号超过计划批数。');
step = epochs(2)-epochs(1);
if any(abs(diff(epochs)-step)>8*eps(max(1,max(abs(epochs)))))
    step = [];  % 非等间隔计划以完整历元向量为准
end
record = struct('targetModel',model,'playbackMode',cfg.playbackMode,'batchIndex',b, ...
    'numBatches',height(batches),'allEpochsSec',epochs,'batchEpochsSec',batches.epochsSec{b}, ...
    'overlapFrames',cfg.overlapFrames,'overlapCount',batches.overlapCount(b), ...
    'cycleLength',batches.numFrames(b),'epochStepSec',step, ...
    'isarDelaySec',one.frames.isarOffsetSamples(1)/one.fsAwgHz, ...
    'framesPerBatch',cfg.framesPerBatch,'samplesAwg',batches.samplesAwg(b),'targets',targets);
record.validEpochsSec = num2cell(batches.validEpochsSec{b});
file = fullfile(cfg.sessionDir,'awg_cyclic_batch.json');
data = jsonencode(record,'PrettyPrint',true);
if isfile(file)
    assert(isequaln(jsondecode(fileread(file,'Encoding','UTF-8')),jsondecode(data)), ...
        'hil:ExistingSchedule','会话已有不同的循环批次计划，请为每批使用独立的 sessionDir。');
else
    % 先在同一目录写完，再用不允许覆盖目标的移动操作发布。
    tmp = [char(tempname(cfg.sessionDir)) '.json'];
    cleanup = onCleanup(@() remove_temp(tmp));
    writelines(string(data),tmp,'Encoding','UTF-8');
    java.nio.file.Files.move(java.io.File(tmp).toPath(),java.io.File(char(file)).toPath(), ...
        javaArray('java.nio.file.CopyOption',0));
end
planned = struct('batchTable',batches,'schedulePath',string(file));
fprintf('AWG cyclic batch %d/%d, %d frames, %d samples: %s\n', ...
    b,height(batches),batches.numFrames(b),batches.samplesAwg(b),file);
end

function remove_temp(file)
%REMOVE_TEMP 清理未发布的临时计划。
% 功能说明：仅清理本次写入的临时文件。
% 输入参数：file 为临时路径。
% 输出参数：无。
if isfile(file), delete(file); end
end

function result = run_batch(hilCfg,cfg)
%RUN_BATCH 在独立工作区执行工程分批脚本。
% 功能说明：仅向原脚本传入声明的参数，保留计划一致性和单次播放逻辑。
% 输入参数：hilCfg、cfg 分别为标量 HIL 和台架配置结构体。
% 输出参数：result 为含计划和各批上传信息的标量结构体。
sessionDir = cfg.sessionDir; %#ok<NASGU>
allFrameEpochsSec = cfg.frameEpochsSec;
firstFrameId = cfg.firstFrameId; %#ok<NASGU>
framesPerBatch = cfg.framesPerBatch; %#ok<NASGU>
batchIndex = cfg.batchIndex;
maxBatchSamplesAwg = cfg.maxBatchSamplesAwg; %#ok<NASGU>
scheduleOnly = cfg.scheduleOnly || cfg.playbackMode=="sequence"; %#ok<NASGU>
autoContinue = true; %#ok<NASGU>
hil_run_multiframe_batch_tx;
result = multiframeTxResult;
if ~cfg.scheduleOnly && cfg.playbackMode=="sequence"
    row = result.batchTable(batchIndex,:);
    hilCfg.tx.frameEpochsSec = allFrameEpochsSec(row.firstFrame:row.lastFrame);
    stream = hil_stream_composite_rf(rv_isar_build_scene(hilCfg.simCfg),hilCfg);
    result.uploads{batchIndex} = upload_stream(stream,hilCfg,"sequence","single");
end
end

function info = upload_stream(stream,hilCfg,playbackMode,loopMode)
%UPLOAD_STREAM 上传波形流并检查连续播放状态。
% 功能说明：连续 ARB 保留原启动流程，Sequence 由驱动设置循环与触发。
% 输入参数：stream、hilCfg 为波形流和 HIL 配置，playbackMode、loopMode 为标量字符串。
% 输出参数：info 为驱动返回的标量上传记录，含点数、字节数和耗时 (s)。
conn = hil_awg_connect(hilCfg);
guard = onCleanup(conn.close);
conn.writeLine('*CLS');
conn.writeLine(':ABOR');
if playbackMode == "arb"
    conn.writeLine(':INIT:CONT ON');
end
opts = struct('playbackMode',playbackMode,'sequenceLoopMode',loopMode);
opts.progressFcn = @(k,n) fprintf('AWG upload chunk %d/%d\n',k,n);
info = hil_awg_stream_upload(conn,stream,hilCfg,opts);
if loopMode == "continuous" && ~hilCfg.awg.useMock
    continuous = str2double(conn.query(':INIT:CONT?'));
    if continuous == 0
        conn.writeLine(':ABOR');
        conn.writeLine(':INIT:CONT ON');
        conn.writeLine(':INIT:IMM');
        continuous = str2double(conn.query(':INIT:CONT?'));
    end
    assert(continuous==1,'bench:AwgMode','连续播放未启用或回读异常。');
end
reply = conn.query(':SYST:ERR?');
assert(~isempty(regexp(char(reply),'^\s*[+]?0\s*,','once')),'bench:AwgError','%s',reply);
end
