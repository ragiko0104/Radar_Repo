function library = bench_awg_cache_build(cfg)
%BENCH_AWG_CACHE_BUILD 离线生成按历元分帧、可逐块接续的双标记波形库。
%
% 功能说明：
%   只扫描第一帧，复用扫描流写首帧，固定全库归一化除数。每块小端 int16 关闭文件后再
%   原子提交断点；重启核对库配置和断点，丢弃未提交尾部。不连接仪器。
%
% 输入参数：
%   cfg - UTF-8 JSON 文件路径或 1×1 struct。必填 libraryDir。targetModel
%         默认 zxt4，可选 rcs10；bodyRotationMode 默认 coneSwingSpin，也可
%         为 spin、coneSpin、swingSpin 或 perTarget。perTarget 要求逐目标
%         给出模式且不能传全局微动标量。frameEpochsSec 为严格递增非负秒向量
%         （默认 0:0.2:2）。targetsJson、targetIndices、customTargets 任选
%         一种，默认全部目标。headroomScale 默认 1.20，fixedPeakScale 默认
%         []，非空时直接指定正有限除数。maxThreads 默认 []（不限制），
%         正整数时仅在本次生成期间生效。useMock 默认 false，true 时 Na=1。
%         spinFrequencyHz、precessionFrequencyHz、swingFrequencyHz（Hz）及
%         precessionHalfAngleDeg、swingAngleMinDeg、swingAngleMaxDeg（度）
%         为可选实数标量，默认 [] 沿用工程值。compactZeroRuns 默认 false，
%         true 时只写有效段。zeroTileSamples 默认 5120 点，须按 256 对齐且
%         整除块和帧。minZeroRunTiles 默认 12，指定压缩所需的连续全零块数。
%
% 输出参数：
%   library - 标量 struct，含配置、peakScale、frameBytes（字节）、各帧
%             文件名、历元（s）、状态、峰值和削波点数。紧凑帧另含索引名、
%             有效点数、字节数、段数及有效点数占比。
%
% 无 JVM 回归（仓库根目录，Mock 建库、断点截断与缓存回放）：
%   assert(ispc && NET.isNETSupported && ~usejava('jvm'));
%   assertSuccess(runtests('tests/test_hil_awg_cache.m'));

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
modeSpecified = isfield(cfg,'bodyRotationMode');
defaults = struct('libraryDir',"",'targetModel',"zxt4",'bodyRotationMode',"coneSwingSpin", ...
    'frameEpochsSec',0:0.2:2,'targetsJson',"",'targetIndices',[],'customTargets',[], ...
    'spinFrequencyHz',[],'precessionFrequencyHz',[],'precessionHalfAngleDeg',[], ...
    'swingFrequencyHz',[],'swingAngleMinDeg',[],'swingAngleMaxDeg',[], ...
    'compactZeroRuns',false,'zeroTileSamples',5120,'minZeroRunTiles',12, ...
    'headroomScale',1.20,'fixedPeakScale',[],'maxThreads',[],'useMock',false);
extra = setdiff(fieldnames(cfg),fieldnames(defaults));
assert(isempty(extra),'bench:CacheConfig','未知配置字段：%s',strjoin(extra,', '));
for name = string(fieldnames(defaults)).'
    if ~isfield(cfg,name), cfg.(name) = defaults.(name); end
end
mustBeTextScalar(cfg.libraryDir);
folder = string(cfg.libraryDir);
mustBeNonzeroLengthText(strip(folder));
mustBeTextScalar(cfg.targetModel);
mustBeTextScalar(cfg.bodyRotationMode);
model = string(cfg.targetModel);
motion = string(cfg.bodyRotationMode);
mustBeMember(model,["zxt4","rcs10"]);
mustBeMember(motion,["spin","coneSpin","swingSpin","coneSwingSpin","perTarget"]);
validateattributes(cfg.frameEpochsSec,{'numeric'},{'real','finite','vector','nonempty','nonnegative','increasing'});
epochs = double(cfg.frameEpochsSec(:));
validateattributes(cfg.useMock,{'logical'},{'scalar'});
validateattributes(cfg.compactZeroRuns,{'logical'},{'scalar'});
validateattributes(cfg.zeroTileSamples,{'numeric'},{'real','scalar','integer','finite','>=',1280});
validateattributes(cfg.minZeroRunTiles,{'numeric'},{'real','scalar','integer','finite','positive'});
tileLen = double(cfg.zeroTileSamples);
validateattributes(cfg.headroomScale,{'numeric'},{'real','finite','scalar','positive'});
if ~isempty(cfg.fixedPeakScale)
    validateattributes(cfg.fixedPeakScale,{'numeric'},{'real','finite','scalar','positive'});
end
if ~isempty(cfg.maxThreads)
    validateattributes(cfg.maxThreads,{'numeric'},{'real','finite','scalar','positive','integer'});
    previousThreads = maxNumCompThreads(cfg.maxThreads);
    threadGuard = onCleanup(@() maxNumCompThreads(previousThreads));
end
sim = rv_isar_default_config();
fields = ["spinFrequencyHz","precessionFrequencyHz","precessionHalfAngleDeg", ...
    "swingFrequencyHz","swingAngleMinDeg","swingAngleMaxDeg"];
hasGlobalOverride = false;
for name = fields
    defaultMotion.(name) = sim.isar.(name);
    if ~isempty(cfg.(name))
        assert(motion~="perTarget",'bench:CacheConfig', ...
            'perTarget 模式不能同时指定全局 %s，请在各目标的 microMotion 中设置。',name);
        hasGlobalOverride = true;
        validateattributes(cfg.(name),{'numeric'},{'real','finite','scalar'},mfilename,char(name));
        sim.isar.(name) = double(cfg.(name));
    end
    params.(name) = sim.isar.(name);
end
assert(params.spinFrequencyHz>=0 && params.precessionHalfAngleDeg>=0 && ...
    params.precessionFrequencyHz>0 && params.swingFrequencyHz>0 && ...
    params.swingAngleMaxDeg>=params.swingAngleMinDeg,'bench:CacheConfig', ...
    '自旋频率与进动半角须非负，进动和摆动频率须为正，摆动上限须不低于下限。');
% 先落实全局值，使只覆盖一侧摆角的目标按实际上下限校验。
[sim,summary] = bench_apply_targets_config(sim,cfg);
allModes = isfield(sim.isar,'perTargetMicroMotion') && ...
    all(cellfun(@(m) isfield(m,'bodyRotationMode'),sim.isar.perTargetMicroMotion));
if ~modeSpecified && ~hasGlobalOverride && allModes
    motion = "perTarget";
end
assert(motion~="perTarget" || allModes,'bench:CacheConfig', ...
    'perTarget 要求每个目标在 microMotion 中指定有效的 bodyRotationMode。');
sim.switches.runMode = "both";
sim.isar.bodyRotationMode = motion;
if model=="rcs10"
    sim.scatterer.modelTypes = "rcs_cone";
    sim.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
end
if cfg.useMock, sim.isar.Na = 1; end
hilCfg = hil_default_config(struct('simCfg',sim,'tx',struct('waveformType',"composite_rf", ...
    'frameEpochsSec',epochs(1),'normalizationMode',"exactScan"), ...
    'awg',struct('markerMode',"ch3_ch4",'ch3MarkerType',"frame_sync",'ch4MarkerType',"frame_sync")));
scene = rv_isar_build_scene(hilCfg.simCfg);
plan = hil_plan_waveforms(scene,hilCfg);
assert(mod(tileLen,256)==0 && mod(plan.chunkSamples,tileLen)==0 && mod(plan.totalSamplesAwg,tileLen)==0, ...
    'bench:CacheConfig','zeroTileSamples 须按 256 点对齐并整除块长和帧长。');
frameBytes = 2*plan.totalSamplesAwg;
assert(cfg.useMock || frameBytes==4249600000,'bench:CacheSize','完整帧应为 4249600000 字节。');
if ~isfolder(folder), mkdir(folder); end
[found,attributes] = fileattrib(folder);
assert(found && isscalar(attributes),'bench:CacheDirectory','无法确定库目录：%s',folder);
folder = string(attributes.Name);
lockGuard = acquire_lock(fullfile(folder,'.cache.lock'),folder);
manifestPath = fullfile(folder,'waveform_library.json');
progressPath = fullfile(folder,'progress.json');
stopPath = fullfile(folder,'.cache.stop');
header = struct('formatVersion',1,'targetModel',model,'bodyRotationMode',motion, ...
    'frameEpochsSec',epochs,'targetCount',summary.targetCount,'targets',summary.targets, ...
    'markerMode',hilCfg.awg.markerMode,'ch3MarkerType',hilCfg.awg.ch3MarkerType, ...
    'ch4MarkerType',hilCfg.awg.ch4MarkerType,'markerPulseWidthSec',hilCfg.awg.markerPulseWidthSec, ...
    'fsAwgHz',plan.fsAwgHz,'frameSamplesAwg',plan.totalSamplesAwg,'frameBytes',frameBytes, ...
    'isarDelaySec',plan.frames.isarOffsetSamples(1)/plan.fsAwgHz,'chunkSamples',plan.chunkSamples, ...
    'totalChunks',plan.numChunks,'useMock',cfg.useMock,'headroomScale',double(cfg.headroomScale), ...
    'fixedPeakScale',double(cfg.fixedPeakScale),'microMotionParams',params,'storageFormat',"raw");
if cfg.compactZeroRuns
    header.storageFormat = "compact_zero_runs";
    header.zeroTileSamples = tileLen;
    header.minZeroRunTiles = double(cfg.minZeroRunTiles);
end
library = open_library(folder,manifestPath,header,defaultMotion);
timer = tic;
written = 0;
progress = struct('state',"running",'targetModel',model,'bodyRotationMode',motion, ...
    'totalFrames',numel(epochs),'completedFrames',0,'currentFrameIndex',1, ...
    'currentEpochSec',epochs(1),'currentChunk',0,'totalChunks',plan.numChunks, ...
    'overallPct',0,'elapsedSec',0,'avgSecPerChunk',0,'etaSec',[],'updatedAtUtc',"",'pid',feature('getpid'));
try
    for index = 1:numel(epochs)
        frame = library.frames(index);
        binPath = fullfile(folder,string(frame.fileName));
        partPath = binPath+".part";
        statePath = regexprep(binPath,'\.c?bin$','.state.json');
        progress.currentFrameIndex = index;
        progress.currentEpochSec = epochs(index);
        progress.currentChunk = 0;
        if isfile(binPath)
            if cfg.compactZeroRuns
                bench_awg_read_compact_frame(folder,frame,library);
            else
                assert(file_bytes(binPath)==frameBytes && frame.bytesWritten==frameBytes, ...
                    'bench:CacheSize','帧长度校验失败：%s',binPath);
            end
            assert(~isfile(partPath) && frame.completedChunks==plan.numChunks && ...
                isequal(frame.peakScale,library.peakScale) && ~isempty(library.peakScale), ...
                'bench:CacheSize','完整帧与清单不符：%s',binPath);
        else
            check_stop(stopPath);
            hilCfg.tx.frameEpochsSec = epochs(index);
            scanStream = [];
            if isempty(library.peakScale)
                assert(index==1 && ~isfile(partPath) && ~isfile(statePath),'bench:CacheScale','缺少全库缩放。');
                publish_progress(progressPath,progress,library,timer,written);
                fprintf('AWG cache exactScan: %s\n',binPath);
                [peak,scanStream] = first_peak(scene,hilCfg,stopPath);
                library.peakScale = peak*double(cfg.headroomScale);
                validateattributes(library.peakScale,{'double'},{'real','finite','scalar','positive'});
                publish_json(manifestPath,library);
                progress.scanSec = toc(timer);
            end
            [frame,runs] = resume_frame(frame,partPath,statePath,library);
            library.frames(index) = frame;
            progress.currentChunk = frame.completedChunks;
            publish_json(manifestPath,library);
            publish_progress(progressPath,progress,library,timer,written);
            check_stop(stopPath);
            if ~isempty(scanStream) && frame.completedChunks==0
                stream = scanStream;
            elseif frame.completedChunks<plan.numChunks
                stream = hil_stream_composite_rf(scene,hilCfg,struct('fixedPeakScale',library.peakScale));
            end
            for chunk = frame.completedChunks+1:plan.numChunks
                check_stop(stopPath);
                [frame,runs] = append_chunk(partPath,frame,runs,stream,chunk,hilCfg,header);
                state = frame;
                if cfg.compactZeroRuns, state.runs = num2cell(runs); end
                publish_json(statePath,state);
                library.frames(index) = frame;
                publish_json(manifestPath,library);
                written = written+1;
                progress.currentChunk = chunk;
                publish_progress(progressPath,progress,library,timer,written);
                fprintf('AWG cache frame %d/%d chunk %d/%d bytes=%d clipped=%d\n', ...
                    index,numel(epochs),chunk,plan.numChunks,frame.bytesWritten,frame.clippedSamples);
            end
            clear stream scanStream  % 释放闭包持有的脉冲缓存，再为下一帧查询可用内存。
            if cfg.compactZeroRuns
                assert(isfile(partPath) && file_bytes(partPath)==frame.activeBytes, ...
                    'bench:CacheSize','有效段文件长度不符：%s',partPath);
                hil_awg_validate_runs(runs,tileLen,plan.totalSamplesAwg,frame.activeBytes);
                runIndex = struct('frameSamplesAwg',plan.totalSamplesAwg,'zeroTileSamples',tileLen, ...
                    'activeSamples',frame.activeSamples,'activeBytes',frame.activeBytes);
                runIndex.runs = num2cell(runs);
                % 先发布索引，最后更名载荷。任一步中断均可由断点或已发布的文件对恢复。
                publish_json(fullfile(folder,frame.runsFileName),runIndex);
            else
                assert(frame.bytesWritten==frameBytes && file_bytes(partPath)==frameBytes, ...
                    'bench:CacheSize','帧长度校验失败：%s',partPath);
            end
            atomic_move(partPath,binPath);
        end
        frame.status = 'completed';
        library.frames(index) = frame;
        progress.currentChunk = plan.numChunks;
        publish_json(manifestPath,library);
        if isfile(statePath), delete(statePath); end
        publish_progress(progressPath,progress,library,timer,written);
    end
    progress.state = "completed";
    publish_progress(progressPath,progress,library,timer,written);
catch cause
    progress.state = "failed";
    progress.message = cause.message;
    publish_progress(progressPath,progress,library,timer,written);
    rethrow(cause);
end
fprintf('AWG_CACHE_DONE %s\n',folder);
end

function guard = acquire_lock(lockPath,folder)
%ACQUIRE_LOCK 获取波形库排他写锁。
% 功能说明：Windows 优先独占打开文件，其他环境回退到原子建目录。
% 输入参数：lockPath、folder 为 string 标量，分别为锁文件和波形库目录的绝对路径。
% 输出参数：guard 为标量 onCleanup 对象，销毁时释放写锁。
if ispc && NET.isNETSupported
    try
        lockStream = System.IO.File.Open(char(lockPath),System.IO.FileMode.OpenOrCreate, ...
            System.IO.FileAccess.ReadWrite,System.IO.FileShare.None);
    catch cause
        error('bench:CacheBusy','无法获取波形库写锁：%s（%s）',folder,cause.message);
    end
    guard = onCleanup(@() lockStream.Close());
else
    lockDir = lockPath+'.dir';
    [created,~,messageId] = mkdir(lockDir);
    assert(created && isempty(messageId),'bench:CacheBusy','无法获取波形库写锁：%s',folder);
    guard = onCleanup(@() rmdir(lockDir));
end
end

function [peak,scanStream] = first_peak(scene,hilCfg,stopPath)
%FIRST_PEAK 扫描首帧并保留带脉冲缓存的流。
% 功能说明：去掉流的默认余量，保留原流供首帧写块时复用。
% 输入参数：scene、hilCfg 为标量场景与 HIL 配置，stopPath 为停止标记路径。
% 输出参数：peak 为正有限 double 标量，原始波形幅度。scanStream 为 1×1 struct。
scanStream = hil_stream_composite_rf(scene,hilCfg,struct('scanProgressFcn',@() check_stop(stopPath)));
peak = scanStream.peakScale/hilCfg.tx.peakHeadroom;
end

function library = open_library(folder,manifestPath,header,defaultMotion)
%OPEN_LIBRARY 初始化清单或严格核对原库身份。
% 功能说明：以 JSON 往返后的字段比较，未通过校验前不改写原库。
% 输入参数：folder、manifestPath 为目录和文件路径，header 为标量库配置，
%   defaultMotion 为原始库默认的六个微动标量（Hz、度）。
% 输出参数：library 为标量清单结构，frames 为逐历元结构数组。
stems = compose("frame_%04d_%.4fs",(1:numel(header.frameEpochsSec)).',header.frameEpochsSec);
stems = replace(stems,".","p");
compact = header.storageFormat=="compact_zero_runs";
names = stems+".bin";
if compact, names = stems+".cbin"; end
if isfile(manifestPath)
    library = jsondecode(fileread(manifestPath,'Encoding','UTF-8'));
    expected = jsondecode(jsonencode(header));
    if ~isfield(library,'storageFormat'), library.storageFormat = 'raw'; end
    if strcmp(library.storageFormat,'raw') && ~isfield(library,'microMotionParams') && ...
            ~isfield(header.targets,'microMotion')
        % 旧版原始库只能以工程默认微动接续，禁止用覆盖值补写历史参数。
        library.microMotionParams = defaultMotion;
    end
    % targets 的每个外层结构体字段一致，嵌套覆盖的字段可不同。
    % 两侧均按同一 JSON 解码规则比较，保留目标顺序、空覆盖及所有微动真值。
    for name = string(fieldnames(expected)).'
        assert(isfield(library,name) && isequaln(library.(name),expected.(name)), ...
            'bench:CacheMismatch','已有波形库的 %s 不一致，请改用新目录。',name);
    end
    assert(numel(library.frames)==numel(names) && isequal(string({library.frames.fileName}).',names) && ...
        isequal([library.frames.epochSec].',expected.frameEpochsSec),'bench:CacheMismatch','帧索引与历元不符。');
    assert(~compact || isequal(string({library.frames.runsFileName}).',stems+".runs.json"), ...
        'bench:CacheMismatch','紧凑帧索引文件名不符。');
    if ~isempty(library.peakScale)
        validateattributes(library.peakScale,{'double'},{'scalar','positive','finite'});
    end
    assert(isempty(expected.fixedPeakScale) || isequal(library.peakScale,expected.fixedPeakScale), ...
        'bench:CacheMismatch','固定缩放与原库不一致。');
    return
end
assert(isempty(dir(fullfile(folder,'frame_*.bin*'))) && isempty(dir(fullfile(folder,'frame_*.cbin*'))) && ...
    isempty(dir(fullfile(folder,'frame_*.runs.json'))) && isempty(dir(fullfile(folder,'frame_*.state.json'))), ...
    'bench:CacheMismatch','存在无清单的波形或断点，请改用新目录。');
library = header;
library.peakScale = header.fixedPeakScale;
library.frames = struct('epochSec',num2cell(header.frameEpochsSec),'fileName',cellstr(names), ...
    'status','pending','completedChunks',0,'bytesWritten',0,'maxAbsRaw',0,'clippedSamples',0,'peakScale',[]);
if compact
    for k = 1:numel(names)
        library.frames(k).runsFileName = char(stems(k)+".runs.json");
        library.frames(k).activeSamples = 0;
        library.frames(k).activeBytes = 0;
        library.frames(k).activeSegments = 0;
        library.frames(k).compressionRatio = 0;
    end
end
publish_json(manifestPath,library);
end

function [frame,runs] = resume_frame(frame,partPath,statePath,library)
%RESUME_FRAME 校验断点并截断未提交尾部。
% 功能说明：块状态先于清单提交，因此仅以状态文件决定接续位置。
% 输入参数：frame、library 为帧与清单标量结构，partPath、statePath 为文件路径。
% 输出参数：frame 为更新后的帧结构，bytesWritten 为已提交字节数，runs 为已提交段行向量。
frame.status = 'running';
frame.peakScale = library.peakScale;
compact = strcmp(library.storageFormat,'compact_zero_runs');
runs = struct('kind',{},'samples',{},'loopCount',{},'fileOffsetBytes',{});
if ~isfile(statePath)
    assert(~isfile(partPath) && frame.completedChunks==0 && frame.bytesWritten==0, ...
        'bench:CacheState','缺少断点或数据：%s',partPath);
    state = frame;
    if compact, state.runs = {}; end
    publish_json(statePath,state);
    return
end
state = jsondecode(fileread(statePath,'Encoding','UTF-8'));
validateattributes(state.completedChunks,{'double'},{'scalar','integer','>=',0,'<=',library.totalChunks});
validateattributes(state.maxAbsRaw,{'double'},{'scalar','finite','nonnegative'});
logicalSamples = min(library.frameSamplesAwg,state.completedChunks*library.chunkSamples);
validateattributes(state.clippedSamples,{'double'},{'scalar','integer','>=',0,'<=',logicalSamples});
expected = 2*logicalSamples;
if compact
    assert(isfield(state,'runs') && isfield(state,'activeSamples') && ...
        isequal(state.bytesWritten,2*state.activeSamples),'bench:CacheState','紧凑断点不完整。');
    expected = state.bytesWritten;
    active = hil_awg_validate_runs(state.runs,library.zeroTileSamples,logicalSamples,expected);
    if ~isempty(state.runs)
        runs = reshape(state.runs,1,[]);
        assert(all([runs(~active).loopCount]>=library.minZeroRunTiles), ...
            'bench:CacheState','紧凑断点中的零段低于压缩阈值。');
    end
    frame.activeSamples = state.activeSamples;
    frame.activeBytes = expected;
    frame.activeSegments = nnz(active);
    frame.compressionRatio = frame.activeSamples/library.frameSamplesAwg;
end
actualBytes = file_bytes(partPath);
assert(isequal(state.peakScale,library.peakScale) && isequal(state.bytesWritten,expected) && ...
    (~isfield(state,'fileName') || strcmp(state.fileName,frame.fileName)) && ...
    (~isfield(state,'epochSec') || state.epochSec==frame.epochSec) && ...
    (logicalSamples==0 || isfile(partPath)) && actualBytes>=expected, ...
    'bench:CacheState','断点与波形不符：%s',partPath);
if actualBytes>expected
    truncate_file(partPath,expected);
end
for name = ["completedChunks","bytesWritten","maxAbsRaw","clippedSamples"]
    frame.(name) = state.(name);
end
end

function truncate_file(partPath,expected)
%TRUNCATE_FILE 丢弃断点之后未提交的字节。
% 功能说明：优先通过 .NET 原地截断，否则复制已提交前缀并在同目录替换。
% 输入参数：partPath 为 string 标量临时帧路径，expected 为非负整数 double 标量（字节）。
% 输出参数：无。
if ispc && NET.isNETSupported
    fs = System.IO.FileStream(char(partPath),System.IO.FileMode.Open,System.IO.FileAccess.ReadWrite);
    guard = onCleanup(@() fs.Close());
    fs.SetLength(int64(expected));
else
    temporary = tempname(fileparts(partPath));
    try
        copy_prefix(partPath,temporary,expected);
        assert(file_bytes(temporary)==expected,'bench:CacheWrite','截断副本长度不符：%s',temporary);
        atomic_move(temporary,partPath);
    catch cause
        if isfile(temporary), delete(temporary); end
        rethrow(cause);
    end
end
end

function copy_prefix(source,destination,expected)
%COPY_PREFIX 按最多 4 MiB 一块复制指定长度的文件前缀。
% 功能说明：逐块校验读写字节数，返回前关闭两个文件以便替换。
% 输入参数：source、destination 为标量文本路径，expected 为非负整数 double 标量（字节）。
% 输出参数：无。
[inputId,msg] = fopen(source,'rb');
assert(inputId>=0,'bench:CacheRead','%s',msg);
inputGuard = onCleanup(@() fclose(inputId));
[outputId,msg] = fopen(destination,'wb');
assert(outputId>=0,'bench:CacheWrite','%s',msg);
outputGuard = onCleanup(@() fclose(outputId));
remaining = expected;
while remaining>0
    count = min(remaining,4*1024*1024);
    bytes = fread(inputId,count,'*uint8');
    assert(numel(bytes)==count,'bench:CacheRead','读取已提交数据失败：%s',source);
    assert(fwrite(outputId,bytes,'uint8')==count,'bench:CacheWrite','写入截断副本失败：%s',destination);
    remaining = remaining-count;
end
end

function [frame,runs] = append_chunk(partPath,frame,runs,stream,chunk,hilCfg,header)
%APPEND_CHUNK 打包一块并关闭文件后确认写入长度。
% 功能说明：按全帧绝对偏移生成标记，统计量化前峰值和超满幅点数。
% 输入参数：partPath 为临时文件路径，frame、stream、hilCfg、header 为标量结构，
%   runs 为已有段行向量，chunk 为一基块号。
% 输出参数：frame 为本块写入后的帧结构，runs 为合并后的段行向量。
[analog,offset,count] = stream.getChunk(chunk);
assert(offset==frame.completedChunks*header.chunkSamples && numel(analog)==count && ...
    count==min(header.chunkSamples,header.frameSamplesAwg-offset),'bench:CacheOffset','波形块不连续。');
% 扫描流按自身余量归一化。先还原原始峰值，再按全库除数统计削波和量化。
frame.maxAbsRaw = max(frame.maxAbsRaw,max(abs(analog))*stream.peakScale);
if stream.peakScale ~= frame.peakScale
    analog = analog .* (stream.peakScale / frame.peakScale);
end
packed = hil_build_marker_chunk(analog,offset,stream.plan,hilCfg);
frame.clippedSamples = frame.clippedSamples+nnz(abs(analog)>1);
frame.completedChunks = chunk;
if header.storageFormat=="compact_zero_runs"
    [packed,runs] = compact_chunk(packed,runs,header,frame.bytesWritten);
    frame.activeSamples = frame.activeSamples+numel(packed);
    frame.activeBytes = 2*frame.activeSamples;
    frame.activeSegments = nnz(strcmp({runs.kind},'active'));
    frame.compressionRatio = frame.activeSamples/header.frameSamplesAwg;
end
frame.bytesWritten = frame.bytesWritten+2*numel(packed);
[fid,msg] = fopen(partPath,'ab','ieee-le');
assert(fid>=0,'bench:CacheWrite','%s',msg);
try
    written = 0;
    if ~isempty(packed), written = fwrite(fid,packed,'int16'); end
catch cause
    fclose(fid);
    rethrow(cause);
end
assert(fclose(fid)==0 && written==numel(packed) && file_bytes(partPath)==frame.bytesWritten, ...
    'bench:CacheWrite','块写入失败，请检查可用空间：%s',partPath);
end

function [payload,runs] = compact_chunk(packed,runs,header,offsetBytes)
%COMPACT_CHUNK 从完整双标记字中提取连续全零区间并合并跨块段。
% 功能说明：只移除达到阈值的全零区间，按列顺序一次写出其余采样点。
% 输入参数：packed 为 N 元 int16 向量，runs 为已提交段行向量，header 为库配置，
%   offsetBytes 为本块写入前的文件字节偏移。
% 输出参数：payload 为 zeroTileSamples×K int16 有效采样矩阵，runs 为更新后的索引。
tileLen = header.zeroTileSamples;
tiles = reshape(packed,tileLen,[]);
isZero = all(tiles==0,1);
pairs = reshape(find(diff([false isZero false])),2,[]);
pairs = pairs(:,diff(pairs,1,1)>=header.minZeroRunTiles);
% 区间右端为开边界，保留不足阈值的零点并与相邻有效数据一并写盘。
changes = zeros(1,size(tiles,2)+1);
changes(pairs(1,:)) = 1;
changes(pairs(2,:)) = -1;
zero = cumsum(changes(1:end-1))~=0;
payload = tiles(:,~zero);
edges = [1 find(diff(zero))+1 numel(zero)+1];
for k = 1:numel(edges)-1
    nTiles = edges(k+1)-edges(k);
    samples = tileLen*nTiles;
    if zero(edges(k))
        kind = 'zero';
        loops = nTiles;
        position = 0;
    else
        kind = 'active';
        loops = 1;
        position = offsetBytes;
        offsetBytes = offsetBytes+2*samples;
    end
    if ~isempty(runs) && strcmp(runs(end).kind,kind)
        runs(end).samples = runs(end).samples+samples;
        if strcmp(kind,'zero'), runs(end).loopCount = runs(end).loopCount+loops; end
    else
        runs(end+1) = struct('kind',kind,'samples',samples,'loopCount',loops,'fileOffsetBytes',position);
    end
end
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

function check_stop(path)
%CHECK_STOP 在扫描及写盘块边界响应协作停止请求。
% 功能说明：抛出可接续错误，保留已提交块。
% 输入参数：path 为停止标记路径。
% 输出参数：无。
assert(~isfile(path),'bench:CacheStopped','已请求停止，保留断点。');
end

function publish_progress(path,progress,library,timer,written)
%PUBLISH_PROGRESS 更新全库进度和本次运行的剩余耗时估计。
% 功能说明：跳过的块计入完成率，但不参与本次写入速率估算。
% 输入参数：path 为路径，progress、library 为标量结构，timer 为计时器，written 为新写块数。
% 输出参数：无。
progress.completedFrames = nnz(strcmp({library.frames.status},'completed'));
done = sum([library.frames.completedChunks]);
total = progress.totalFrames*progress.totalChunks;
progress.overallPct = 100*done/total;
progress.elapsedSec = toc(timer);
if written>0
    elapsed = progress.elapsedSec;
    if isfield(progress,'scanSec'), elapsed = elapsed-progress.scanSec; end
    progress.avgSecPerChunk = elapsed/written;
    progress.etaSec = (total-done)*progress.avgSecPerChunk;
elseif done==total
    progress.etaSec = 0;
end
progress.updatedAtUtc = string(datetime('now','TimeZone','UTC','Format',"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"));
publish_json(path,progress);
end

function publish_json(path,value)
%PUBLISH_JSON 在同一目录完整写入 UTF-8 文件后发布。
% 功能说明：临时文件由库写锁保护，读者只能看到完整版本。
% 输入参数：path 为标量路径，value 为标量结构。
% 输出参数：无。
temporary = path+".tmp";
writelines(string(jsonencode(value)),temporary,'Encoding','UTF-8');
atomic_move(temporary,path);
end

function atomic_move(source,destination)
%ATOMIC_MOVE 发布同目录下的库文件。
% 功能说明：优先使用 .NET 原子替换，其他环境回退到 movefile。
% 输入参数：source、destination 为同目录下的源和目标文件路径（标量文本）。
% 输出参数：无。
if ispc && NET.isNETSupported
    try
        if isfile(destination)
            System.IO.File.Replace(char(source),char(destination),[]);
        else
            System.IO.File.Move(char(source),char(destination));
        end
    catch cause
        error('bench:CachePublish','发布波形库文件失败：%s -> %s（%s）',source,destination,cause.message);
    end
else
    movefile(source,destination,'f');
end
end
