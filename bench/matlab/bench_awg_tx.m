function result = bench_awg_tx(cfg)
%BENCH_AWG_TX 生成台架单帧连续回波或按历元计划单次播放指定批次。
%
% 功能说明：
%   固定 CH1/3/4 电平及双帧同步标记。多帧直接调用工程分批脚本，
%   由它校验已有计划、对齐段长并控制单次触发。仅计划时不连接仪器。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。waveform 默认 zxt4，可选 rcs10、
%         multiframe 或 rv_rf。zxt4、rcs10 用 epochSec 指定单帧 RV 起始历元
%         (s，非负有限实数标量，默认 0)。rv_rf 仅发射 1.2 ms 六段 RV，采用 zxt4，
%         applyMicroMotion 默认 false。多帧需 sessionDir，targetModel 默认 zxt4，可选 rcs10。
%         frameEpochsSec 为递增秒向量，默认 0:0.2:2。firstFrameId 默认 0
%         (uint32 范围)，framesPerBatch、batchIndex 默认 1，maxBatchSamplesAwg
%         默认 2e9 点，scheduleOnly 默认 false。targetIndices 默认 []（全部
%         10 个目标），非空为一基索引。也可用 targetsJson 路径或
%         customTargets 结构数组指定 1..10 个目标。ipAddress 默认 192.168.1.102。
%         useMock 默认 false，true 时使用模拟连接并将复合帧缩短为一个 ISAR 脉冲。
%         resultJsonPath 为可选摘要路径。
%
% 输出参数：
%   result - 标量 struct，含波形、目标数、电平 (V)、计划路径、批数和上传摘要。
%            单帧另含 epochSec (1×1 double，s)，rv_rf 固定为 0。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
defaults = struct('waveform',"zxt4",'targetModel',"zxt4",'sessionDir',"", ...
    'epochSec',0,'frameEpochsSec',0:0.2:2,'firstFrameId',0,'framesPerBatch',1,'batchIndex',1, ...
    'maxBatchSamplesAwg',2e9,'scheduleOnly',false,'useMock',false,'applyMicroMotion',false, ...
    'targetIndices',[],'targetsJson',"",'customTargets',[], ...
    'ipAddress',"192.168.1.102",'resultJsonPath',"");
% 仅接收白名单配置，避免隐藏在 awg 或 hilCfg 子树中的电平/驱动覆盖。
extra = setdiff(fieldnames(cfg),[fieldnames(defaults);{'mode'}]);
assert(isempty(extra),'bench:AwgConfig','不允许覆盖台架设置或传入未知字段 %s。',strjoin(extra,', '));
for name = string(fieldnames(defaults)).'
    if ~isfield(cfg,name), cfg.(name) = defaults.(name); end
end
mustBeTextScalar(cfg.waveform);
mustBeTextScalar(cfg.targetModel);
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
if strlength(string(cfg.resultJsonPath)) > 0
    [~,stem,ext] = fileparts(cfg.resultJsonPath);
    assert(~strcmpi(string(stem)+ext,"epoch_schedule.json"),'bench:Output','摘要路径不能指向计划。');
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
awg = struct('ipAddress',string(cfg.ipAddress),'useMock',logical(cfg.useMock), ...
    'timeoutSec',240,'markerMode',"ch3_ch4",'ch3MarkerType',"frame_sync", ...
    'ch4MarkerType',"frame_sync",'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5]);
hilCfg = hil_default_config(struct('simCfg',sim,'awg',awg, ...
    'tx',struct('waveformType',waveformType,'frameEpochsSec',epochSec)));
result = struct('waveform',waveform,'targetModel',model,'targetCount',summary.targetCount, ...
    'targets',summary.targets, ...
    'awg',awg,'scheduleOnly',logical(cfg.scheduleOnly),'schedulePath',"", ...
    'batchIndex',cfg.batchIndex,'numBatches',1,'upload',[]);
if waveform == "multiframe"
    planned = run_batch(hilCfg,cfg);
    result.schedulePath = planned.schedulePath;
    result.numBatches = height(planned.batchTable);
    result.batches = table2struct(planned.batchTable);
    result.firstFrameId = cfg.firstFrameId;
    if ~cfg.scheduleOnly, info = planned.uploads{cfg.batchIndex}; end
else
    scene = rv_isar_build_scene(hilCfg.simCfg);
    if waveform == "rv_rf"
        result.applyMicroMotion = logical(cfg.applyMicroMotion);
        stream = hil_stream_rv_rf(scene,hilCfg,struct('applyMicroMotion',result.applyMicroMotion));
    else
        stream = hil_stream_composite_rf(scene,hilCfg,struct('priorMotion',[]));
    end
    result.epochSec = stream.plan.frames.epochSec;
    info = upload_continuous(stream,hilCfg);
end
marker = 'AWG_SCHEDULE_DONE';
if ~cfg.scheduleOnly
    result.upload = rmfield(info,intersect(fieldnames(info),{'mockSnapshot','scpiLog'}));
    fprintf('AWG batch %d/%d samples=%d elapsed=%.2f s\n', ...
        cfg.batchIndex,result.numBatches,info.totalSamples,info.elapsedSec);
    marker = 'AWG_TX_DONE';
end
if strlength(string(cfg.resultJsonPath)) > 0
    [fid,msg] = fopen(cfg.resultJsonPath,'w','n','UTF-8');
    assert(fid>=0,'bench:Output','%s',msg);
    guard = onCleanup(@() fclose(fid));
    fprintf(fid,'%s\n',jsonencode(result));
end
fprintf('%s\n',marker);
end

function result = run_batch(hilCfg,cfg) %#ok<INUSD>
%RUN_BATCH 在独立工作区执行工程分批脚本。
% 功能说明：仅向原脚本传入声明的参数，保留计划一致性和单次播放逻辑。
% 输入参数：hilCfg、cfg 分别为标量 HIL 和台架配置结构体。
% 输出参数：result 为含计划和各批上传信息的标量结构体。
sessionDir = cfg.sessionDir; %#ok<NASGU>
allFrameEpochsSec = cfg.frameEpochsSec; %#ok<NASGU>
firstFrameId = cfg.firstFrameId; %#ok<NASGU>
framesPerBatch = cfg.framesPerBatch; %#ok<NASGU>
batchIndex = cfg.batchIndex; %#ok<NASGU>
maxBatchSamplesAwg = cfg.maxBatchSamplesAwg; %#ok<NASGU>
scheduleOnly = cfg.scheduleOnly; %#ok<NASGU>
autoContinue = true; %#ok<NASGU>
hil_run_multiframe_batch_tx;
result = multiframeTxResult;
end

function info = upload_continuous(stream,hilCfg)
%UPLOAD_CONTINUOUS 上传单帧波形并检查连续播放状态。
% 功能说明：按照指南第 5.1 节设置连续播放，离开本函数时关闭连接。
% 输入参数：stream、hilCfg 分别为标量复合波形流和 HIL 配置结构体。
% 输出参数：info 为驱动返回的标量上传记录，含点数、字节数和耗时 (s)。
conn = hil_awg_connect(hilCfg);
guard = onCleanup(conn.close);
conn.writeLine('*CLS');
conn.writeLine(':ABOR');
conn.writeLine(':INIT:CONT ON');
opts.progressFcn = @(k,n) fprintf('AWG upload chunk %d/%d\n',k,n);
info = hil_awg_stream_upload(conn,stream,hilCfg,opts);
if ~hilCfg.awg.useMock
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
