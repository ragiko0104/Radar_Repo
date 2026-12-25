function [result,mockSnapshot] = bench_awg_tx(cfg)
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
%         customTargets 结构数组指定 1..10 个目标。在线 bodyRotationMode
%         默认 coneSpin，perTarget 要求每项指定模式。缓存以清单为准。
%         ipAddress 默认 192.168.1.3。可选顶层字段 visaAddress（文本标量）
%         和 binblockChunkSamples（正整数点数，256 的倍数）分别覆盖
%         HIL 默认连接（Raw Socket，端口 5025）和传输块上限（8 MSa）。
%         useMock 默认 false，true 时使用模拟连接并将复合帧缩短为一个 ISAR 脉冲。
%         fromCacheDir 默认 ""。非空时按 epochSec 直传缓存单帧，或用
%         cyclicSequence 循环播放全库/指定历元子集（默认 sequence），
%         无需构建场景。紧凑库单帧自动使用 sequence，循环每批至少 3 帧，
%         容量只计共享零段和有效段。resultJsonPath 为可选摘要路径。
%
% 输出参数：
%   result - 标量 struct，含波形、目标数、电平 (V)、计划路径、批数和上传摘要。
%            单帧另含 epochSec (1×1 double，s)，rv_rf 固定为 0。停播时含 stop 状态。
%   mockSnapshot - 可选，缓存 Mock 上传后的内存快照结构，其他情况为 []。
%
% 无 JVM 回归（仓库根目录，Mock 循环计划发布与复用）：
%   assert(ispc && NET.isNETSupported && ~usejava('jvm'));
%   assertSuccess(runtests('tests/test_hil_awg_sequence.m'));

mockSnapshot = [];
files = [];
if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
provided = fieldnames(cfg);
cached = isfield(cfg,'fromCacheDir') && strlength(string(cfg.fromCacheDir))>0;
defaults = struct('waveform',"zxt4",'targetModel',"zxt4",'sessionDir',"", ...
    'fromCacheDir',"", ...
    'playbackMode',"arb",'cyclicSequence',false,'overlapFrames',0,'stopOutput',false, ...
    'epochSec',0,'frameEpochsSec',0:0.2:2,'firstFrameId',0,'framesPerBatch',1,'batchIndex',1, ...
    'maxBatchSamplesAwg',2e9,'scheduleOnly',false,'useMock',false,'applyMicroMotion',false, ...
    'targetIndices',[],'targetsJson',"",'customTargets',[],'bodyRotationMode',"coneSpin", ...
    'ipAddress',"192.168.1.3",'resultJsonPath',"");
% 仅接收白名单配置，避免隐藏在 awg 或 hilCfg 子树中的电平/驱动覆盖。
extra = setdiff(provided,[fieldnames(defaults);{'mode';'visaAddress';'binblockChunkSamples'}]);
assert(isempty(extra),'bench:AwgConfig','不允许覆盖台架设置或传入未知字段 %s。',strjoin(extra,', '));
if isfield(cfg,'cyclicSequence')
    validateattributes(cfg.cyclicSequence,{'logical','numeric'},{'scalar','binary'});
    if cfg.cyclicSequence
        if cached, defaults.playbackMode = "sequence"; end
        defaults.overlapFrames = 1;
        defaults.framesPerBatch = 3;
        defaults.maxBatchSamplesAwg = 8e9;
    end
end
for name = string(fieldnames(defaults)).'
    if ~isfield(cfg,name), cfg.(name) = defaults.(name); end
end
mustBeTextScalar(cfg.waveform);
mustBeTextScalar(cfg.fromCacheDir);
mustBeTextScalar(cfg.targetModel);
mustBeTextScalar(cfg.bodyRotationMode);
mustBeMember(string(cfg.bodyRotationMode),["spin","coneSpin","swingSpin","coneSwingSpin","perTarget"]);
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
    assert(~any(strcmpi(string(stem)+ext,["epoch_schedule.json","awg_cyclic_batch.json", ...
        "waveform_library.json","progress.json","cache_job.json"])) && ...
        ~(cached && startsWith(string(stem),"frame_",'IgnoreCase',true)), ...
        'bench:Output','摘要路径不能指向计划或波形库文件。');
end
awg = struct('ipAddress',string(cfg.ipAddress),'useMock',logical(cfg.useMock), ...
    'timeoutSec',240,'markerMode',"ch3_ch4",'ch3MarkerType',"frame_sync", ...
    'ch4MarkerType',"frame_sync",'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5]);
if isfield(cfg,'visaAddress')
    mustBeTextScalar(cfg.visaAddress);
    awg.visaAddress = string(cfg.visaAddress);
end
if isfield(cfg,'binblockChunkSamples')
    validateattributes(cfg.binblockChunkSamples,{'double'},{'scalar','real','integer','positive','finite'});
    awg.binblockChunkSamples = cfg.binblockChunkSamples;
end
if cached
    assert(~cfg.stopOutput && ~cfg.applyMicroMotion && isempty(cfg.targetIndices) && ...
        isempty(cfg.customTargets) && strlength(string(cfg.targetsJson))==0, ...
        'bench:AwgConfig','缓存回放不能停播、修改目标或指定微动。');
    hilCfg = hil_default_config(struct('awg',awg));
    [cache,files,cfg] = read_cache(cfg,provided,hilCfg);
    assert(~ismember('bodyRotationMode',provided) || strcmp(cfg.bodyRotationMode,cache.bodyRotationMode), ...
        'bench:AwgConfig','微动模式与缓存不一致。');
    model = string(cache.targetModel);
    waveform = model;
    if cfg.cyclicSequence, waveform = "multiframe"; end
    assert((~ismember('waveform',provided) || strcmpi(cfg.waveform,waveform)) && ...
        (~ismember('targetModel',provided) || strcmpi(cfg.targetModel,model)), ...
        'bench:AwgConfig','波形或目标模型与缓存不一致。');
    summary = cache;
    if nargout>1 && cfg.useMock && cache.useMock
        hilCfg.awg.mockSegmentByteLimit = 320*1024^2;
    end
end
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

if ~cached
    [hilCfg,summary,model] = build_config(cfg,awg,waveform,model);
end
result = struct('waveform',waveform,'targetModel',model,'targetCount',summary.targetCount, ...
    'targets',summary.targets, ...
    'awg',awg,'scheduleOnly',logical(cfg.scheduleOnly),'schedulePath',"", ...
    'batchIndex',cfg.batchIndex,'numBatches',1,'upload',[]);
if cached
    result.fromCacheDir = string(cfg.fromCacheDir);
    result.bodyRotationMode = string(cache.bodyRotationMode);
end
if waveform == "multiframe"
    if cfg.cyclicSequence
        if cached
            samples = cache.frameSamplesAwg;
            isarDelaySec = cache.isarDelaySec;
        else
            scene = rv_isar_build_scene(hilCfg.simCfg);
            one = hil_plan_waveforms(scene,hilCfg);
            samples = one.totalSamplesAwg;
            isarDelaySec = one.frames.isarOffsetSamples(1)/one.fsAwgHz;
        end
        planned = plan_cyclic(samples,isarDelaySec,cfg,model,summary,files);
        result.cyclicSequence = true;
        result.playbackMode = cfg.playbackMode;
        result.batchEpochsSec = planned.batchTable.epochsSec{cfg.batchIndex};
        result.validEpochsSec = planned.batchTable.validEpochsSec{cfg.batchIndex};
        if cached
            row = planned.batchTable(cfg.batchIndex,:);
            files = files(row.firstFrame:row.lastFrame);
        elseif ~cfg.scheduleOnly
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
elseif cached
    result.epochSec = cfg.epochSec;
    result.playbackMode = cfg.playbackMode;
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
    if cached
        if isstruct(files)
            descriptor = struct('mode',"compact_zero_runs",'zeroTileSamples',cache.zeroTileSamples,'frames',files);
            source = struct('binFiles',descriptor,'lengths',[]);
        else
            source = struct('binFiles',files,'lengths',repmat(cache.frameSamplesAwg,size(files)));
        end
        [info,mockSnapshot] = upload_stream(source,hilCfg,cfg.playbackMode,"continuous");
        info.peakScale = cache.peakScale;
    end
    result.upload = rmfield(info,intersect(fieldnames(info),{'mockSnapshot','scpiLog'}));
    fprintf('AWG batch %d/%d samples=%d elapsed=%.2f s\n', ...
        cfg.batchIndex,result.numBatches,info.totalSamples,info.elapsedSec);
    marker = 'AWG_TX_DONE';
end
save_result(cfg.resultJsonPath,result,marker);
end

function [hilCfg,summary,model] = build_config(cfg,awg,waveform,model)
%BUILD_CONFIG 仅为在线合成路径构建场景配置。
% 功能说明：沿用原有单帧、RV 与多帧的建模设置。
% 输入参数：cfg、awg 为标量配置，waveform、model 为波形与模型标量字符串。
% 输出参数：hilCfg、summary 为标量 HIL 配置及目标摘要，model 为实际模型名。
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
sim.isar.bodyRotationMode = string(cfg.bodyRotationMode);
if sim.isar.bodyRotationMode=="perTarget"
    assert(isfield(sim.isar,'perTargetMicroMotion') && ...
        all(cellfun(@(m) isfield(m,'bodyRotationMode'),sim.isar.perTargetMicroMotion)), ...
        'bench:AwgConfig','perTarget 要求每个目标在 microMotion 中指定有效的 bodyRotationMode。');
end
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
end

function [cache,files,cfg] = read_cache(cfg,provided,hilCfg)
%READ_CACHE 在连接前核对双标记格式、历元、缩放和文件长度。
% 功能说明：仅从清单选择已完成帧，不创建场景、不读取波形载荷。
% 输入参数：cfg、hilCfg 为标量配置，provided 为用户输入字段名元胞列向量。
% 输出参数：cache 为标量清单，files 为 1×K 路径字符串或紧凑帧索引结构向量，
%   cfg 含命中的实际历元（s）和播放方式。
folder = string(cfg.fromCacheDir);
[found,attributes] = fileattrib(folder);
assert(found && isscalar(attributes) && attributes.directory,'bench:CacheMissing','找不到波形库：%s',folder);
folder = string(attributes.Name);
cfg.fromCacheDir = folder;
path = fullfile(folder,'waveform_library.json');
assert(isfile(path),'bench:CacheMissing','找不到波形库清单：%s',path);
cache = jsondecode(fileread(path,'Encoding','UTF-8'));
if ~isfield(cache,'storageFormat'), cache.storageFormat = 'raw'; end
mustBeMember(string(cache.storageFormat),["raw","compact_zero_runs"]);
compact = strcmp(cache.storageFormat,'compact_zero_runs');
mustBeMember(string(cache.targetModel),["zxt4","rcs10"]);
mustBeMember(string(cache.bodyRotationMode),["spin","coneSpin","swingSpin","coneSwingSpin","perTarget"]);
if strcmp(cache.bodyRotationMode,'perTarget')
    assert(isstruct(cache.targets) && isvector(cache.targets) && ~isempty(cache.targets) && ...
        isfield(cache.targets,'microMotion'),'bench:CacheFormat','perTarget 清单缺少逐目标微动配置。');
    for k = 1:numel(cache.targets)
        motion = cache.targets(k).microMotion;
        assert(isstruct(motion) && isscalar(motion) && isfield(motion,'bodyRotationMode') && ...
            ischar(motion.bodyRotationMode) && isrow(motion.bodyRotationMode) && ...
            ismember(string(motion.bodyRotationMode),["spin","coneSpin","swingSpin","coneSwingSpin","constantBodyRate"]), ...
            'bench:CacheFormat','perTarget 清单中目标 %d 的 bodyRotationMode 无效。',k);
    end
end
validateattributes(cache.frameSamplesAwg,{'double'},{'integer','positive','scalar','finite'});
validateattributes(cache.peakScale,{'double'},{'real','positive','scalar','finite'});
validateattributes(cache.isarDelaySec,{'double'},{'real','nonnegative','scalar','finite'});
assert(cache.formatVersion==1 && cache.fsAwgHz==hilCfg.tx.fsAwgHz && ...
    strcmp(cache.markerMode,hilCfg.awg.markerMode) && strcmp(cache.ch3MarkerType,'frame_sync') && ...
    strcmp(cache.ch4MarkerType,'frame_sync') && cache.markerPulseWidthSec==hilCfg.awg.markerPulseWidthSec && ...
    cache.frameBytes==2*cache.frameSamplesAwg && mod(cache.frameSamplesAwg,256)==0 && ...
    (cache.useMock || cache.frameBytes==4249600000) && cache.targetCount==numel(cache.targets), ...
    'bench:CacheFormat','波形库格式、时钟、标记或帧长不符。');
assert(~cache.useMock || cfg.useMock || cfg.scheduleOnly,'bench:CacheMock','禁止将缩短的 Mock 帧发送到仪器。');
if compact
    validateattributes(cache.minZeroRunTiles,{'double'},{'scalar','integer','positive','finite'});
    validateattributes(cache.zeroTileSamples,{'double'},{'scalar','integer','>=',1280,'finite'});
    assert(mod(cache.chunkSamples,cache.zeroTileSamples)==0,'bench:CacheFormat','零段长度须整除块长。');
    assert(~cfg.cyclicSequence || cfg.playbackMode=="sequence",'bench:AwgConfig', ...
        '紧凑零段缓存无法使用 ARB，循环回放请指定 playbackMode="sequence"。');
    cfg.playbackMode = "sequence";
end
epochs = cache.frameEpochsSec(:).';
validateattributes(epochs,{'double'},{'vector','nonempty','finite','nonnegative','increasing'});
assert(isequal(epochs,[cache.frames.epochSec]),'bench:CacheFormat','帧清单历元不一致。');
if cfg.cyclicSequence
    assert(~ismember('epochSec',provided),'bench:AwgConfig','缓存循环请用 frameEpochsSec 选择子集。');
    assert(compact || ismember(cfg.framesPerBatch,[3 4]), ...
        'bench:AwgConfig','原始缓存循环需要每批 3 或 4 帧。');
    requested = epochs;
    if ismember('frameEpochsSec',provided), requested = cfg.frameEpochsSec; end
else
    assert((compact || cfg.playbackMode=="arb") && ~ismember('frameEpochsSec',provided), ...
        'bench:AwgConfig','单帧请用 epochSec 选择历元，原始缓存单帧仅支持 ARB。');
    requested = cfg.epochSec;
end
validateattributes(requested,{'numeric'},{'vector','nonempty','real','finite','nonnegative','increasing'});
items = cell(1,numel(requested));
selected = zeros(size(items));
for index = 1:numel(requested)
    match = find(abs(epochs-double(requested(index)))<=1e-9);
    assert(isscalar(match),'bench:CacheEpoch','历元 %.12g s 无唯一匹配。可用历元 (s)：%s', ...
        requested(index),mat2str(epochs,15));
    selected(index) = epochs(match);
    frame = cache.frames(match);
    stem = string(sprintf('frame_%04d_%ss',match,strrep(sprintf('%.4f',frame.epochSec),'.','p')));
    assert(strcmp(frame.status,'completed') && isequal(frame.peakScale,cache.peakScale), ...
        'bench:CacheIncomplete','缓存帧未完成或缩放不符：%s',stem);
    if compact
        assert(strcmp(frame.fileName,stem+".cbin"),'bench:CacheIncomplete','紧凑帧文件名不符：%s',stem);
        items{index} = bench_awg_read_compact_frame(folder,frame,cache);
    else
        items{index} = fullfile(folder,stem+".bin");
        assert(strcmp(frame.fileName,stem+".bin") && frame.bytesWritten==cache.frameBytes && ...
            isfile(items{index}) && file_bytes(items{index})==cache.frameBytes, ...
            'bench:CacheIncomplete','缓存帧缺失或长度不符：%s',items{index});
    end
end
files = [items{:}];
if cfg.cyclicSequence
    cfg.frameEpochsSec = selected;
else
    cfg.epochSec = selected;
end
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

function planned = plan_cyclic(samples,isarDelaySec,cfg,model,summary,files)
%PLAN_CYCLIC 校验循环批容量并为选定批次保存独立的会话计划。
% 功能说明：紧凑库按各批物理段占用核算，短尾批向前补足三帧，禁止覆盖不同计划。
% 输入参数：samples、isarDelaySec 为单帧点数和 ISAR 起点（s），cfg、summary
%   为配置和目标摘要标量结构，model 为目标模型名，files 为按所选历元排列的
%   帧路径或紧凑帧结构行向量，在线合成时为 []。
% 输出参数：planned 为含 batchTable 和 schedulePath 的标量结构。
epochs = double(cfg.frameEpochsSec(:).');
assert(numel(epochs)>=3 && cfg.framesPerBatch>=3,'bench:CyclicFrames','循环解卷每批至少需要三个历元。');
compact = isstruct(files);
assert(compact || cfg.framesPerBatch<=floor(double(cfg.maxBatchSamplesAwg)/samples), ...
    'hil:BatchCapacity','每帧 %d 点，%d 帧超过每批 %d 点上限。', ...
    samples,cfg.framesPerBatch,cfg.maxBatchSamplesAwg);
batches = hil_plan_overlap_batches(epochs,cfg.framesPerBatch,cfg.overlapFrames,3);
batches.samplesAwg = batches.numFrames*samples;
if compact
    for k = 1:height(batches)
        batch = files(batches.firstFrame(k):batches.lastFrame(k));
        batches.samplesAwg(k) = summary.zeroTileSamples+sum([batch.activeSamples]);
        assert(batches.samplesAwg(k)<=cfg.maxBatchSamplesAwg,'hil:BatchCapacity', ...
            '第 %d 批紧凑波形占用 %d 点，超过每批 %d 点上限。',k,batches.samplesAwg(k),cfg.maxBatchSamplesAwg);
        entries = sum(arrayfun(@(frame) numel(frame.runs),batch));
        assert(entries<=524288 && 1+sum([batch.activeSegments])<=524288, ...
            'hil:AwgSequence','第 %d 批的段数或序列表项数超过 524288。',k);
    end
end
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
    'isarDelaySec',isarDelaySec, ...
    'framesPerBatch',cfg.framesPerBatch,'samplesAwg',batches.samplesAwg(b),'targets',summary.targets);
if strlength(string(cfg.fromCacheDir))>0
    record.fromCacheDir = string(cfg.fromCacheDir);
    record.bodyRotationMode = string(summary.bodyRotationMode);
    record.peakScale = summary.peakScale;
    % 保留无微动字段的历史原始库计划，便于原会话继续复用。
    if compact || isfield(summary,'microMotionParams')
        record.storageFormat = summary.storageFormat;
        record.logicalSamplesAwg = samples*batches.numFrames(b);
        if isfield(summary,'microMotionParams'), record.microMotionParams = summary.microMotionParams; end
    end
end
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
    if ispc && NET.isNETSupported
        System.IO.File.Move(char(tmp),char(file));
    else
        assert(~isfile(file),'hil:ExistingSchedule','会话已有循环批次计划：%s',file);
        movefile(tmp,file);
    end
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

function count = file_bytes(path)
%FILE_BYTES 查询文件的实际长度。
% 功能说明：通过目录信息读取大文件长度，不存在时返回零。
% 输入参数：path 为标量文本文件路径。
% 输出参数：count 为非负 double 标量（字节）。
details = dir(path);
if isempty(details)
    count = 0;
else
    count = double(details(1).bytes);
end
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

function [info,snapshot] = upload_stream(stream,hilCfg,playbackMode,loopMode)
%UPLOAD_STREAM 上传波形流并检查连续播放状态。
% 功能说明：连续 ARB 保留原启动流程，Sequence 由驱动设置循环与触发。
% 输入参数：stream、hilCfg 为波形流和 HIL 配置，playbackMode、loopMode 为标量字符串。
% 输出参数：info 为驱动返回的标量上传记录，含点数、字节数和耗时 (s)，snapshot 为 Mock 快照或 []。
snapshot = [];
cached = isfield(stream,'binFiles');
conn = hil_awg_connect(hilCfg);
guard = onCleanup(conn.close);
conn.writeLine('*CLS');
conn.writeLine(':ABOR');
if playbackMode == "arb" && ~cached
    conn.writeLine(':INIT:CONT ON');
end
opts = struct('playbackMode',playbackMode,'sequenceLoopMode',loopMode);
opts.progressFcn = @(k,n) fprintf('AWG upload chunk %d/%d\n',k,n);
if cached
    info = hil_awg_upload_cache(conn,stream.binFiles,stream.lengths,hilCfg,opts);
    if hilCfg.awg.useMock, snapshot = conn.snapshot(); end
else
    info = hil_awg_stream_upload(conn,stream,hilCfg,opts);
end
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
