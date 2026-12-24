function result = bench_eval_md_zt(cfg)
%BENCH_EVAL_MD_ZT 调用 MD_ZT 实测评估并保存每个目标的微动识别摘要。
%
% 功能说明：
%   单目录直接传入评估器。多个独立批次先按批内 CPI 选帧，匹配本振和
%   距速测量，再按物理历元联合评估。按同一后缀保存摘要、锥尖轨迹、
%   逐帧诊断、模型检验、紧凑工作区及可选图像。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。单会话 sessionDir 为已有目录。
%         多会话 sessionDirs 为目录 string 数组或 cellstr，按输入次序合并。
%         batchFrameSelection 默认 'last'（每批最大完整 CPI），'all' 取全部。
%         两者首选 frameEpochsSec，否则按 epochStepSec 或 cyclicEpochStepSec
%         正步长从零生成历元 (s)。'cyclic' 逐批读取 awg_cyclic_batch.json，
%         无计划时用 expectedCycleLength、步长及 overlapFrames（默认 1 帧）
%         推算，frameEpochsSec 可给出完整 RV 历元向量 (s) 以恢复短尾批。
%         输出根目录依次取 sessionDir、outputDir
%         或首批同级的新目录。associationGateM 可选非负标量 (默认 500 m)。
%         targetIds 默认为 'auto'（按实测槽号选择），也可指定零基向量。
%         targetsJson 为可选真值路径，仅用于归档。cyclicMode 默认 'off'，
%         可选 'auto' 或 'force'。cyclicEpochStepSec 为正步长 (s)，默认 []；
%         cyclicStrategy 默认 'best_cycle'，可选 'merge_cycles'；
%         expectedCycleLength 为预期周期帧数，默认 []。tipGateSearchBoundsM 为
%         递增二元向量（默认 [-0.85 -0.36] m），[] 表示全幅搜索。
%         phaseCompensationMode 为文本标量，默认 "MODEL_CA"，可选
%         "VARIANCE_UNIT" 或 "DOMINANT"。tipGateReference 默认 "prior"，
%         可选 "peak"。useFittedVelocityPrior 为 logical 标量，默认 false。
%         tipLeverM 为锥尖力臂 (m)，须为正有限实标量。rangeFitMethod 为
%         文本标量 "robust" 或 "ols"。两者留空时均沿用 MD_ZT 默认值。
%         tipGateRangeOffsetM 默认 0 m。loOffsetUs（或 LoOffsetUs）为可选本振
%         偏移 (µs)，默认 []，由评估器读取 frame_manifest.jsonl。
%         frequencyBiasHz 为按槽循环的有限正实数向量 (Hz)。省略或留空时
%         读取各输入会话 logs/capture_meta.json 的 bias_khz，须全部一致
%         或全部缺省。全部缺省时沿用 MD_ZT 默认值 [20e6; 45e6] Hz。
%         adcDelayUs 为 .2 FPGA G2 截窗零点至实板 RF/LO 到达的公共时延
%         (µs)，须为有限实标量。省略或留空时不传，沿用 MD_ZT 默认值 0。
%         dopplerCarrierHz 为识别用软件等效多普勒载频 (Hz，有限正实标量)，
%         省略或留空时沿用 MD_ZT 默认值。
%         rcmcSearchRadiusBins 为可选板端半径 (bin)。hrrpFrameIds
%         和 frameEpochsSec 为按 CPI 升序的可选线缆帧号和 ISAR 历元 (s)。
%         noPlots 默认 false，evalFcn 默认为 @md_zt_eval_measured_session。
%
% 输出参数：
%   result - 标量 struct，含 options、逐目标 summary 结构数组及 csvPath、
%            jsonPath、pngPaths，有轨迹时含 tipCsvPath，可含 cyclicInfo。
%            options.frequencyBiasHz 记录显式或继承的 N×1 double 偏置表 (Hz)。
%            sessionMeta 和 identificationDetails 记录实际采用的参数与逐目标模型比较。
%            sessionMeta.tipLeverM 记录显式指定的力臂 (m)，未指定时为 NaN。
%            sessionMeta.adcDelayUs 优先记录评估器返回的时延 (µs)，
%            缺失时取传入值，未传时为 0。
%            sessionMeta 保留评估器返回的 dopplerCarrierHz (Hz) 和 dopplerLambdaM (m)。
%            diagnosticsCsvPath、isarGalleryPngPaths、workspaceMatPath 分别指向
%            逐帧表、各目标画廊及含单精度局部幅度图的 MAT 文件。
%            多会话另含 mergedSessions、batchFrameSelection、mergedFrameCount
%            和逐批 sourceBatches，含原始编号、历元、LO / RV 回退标记及
%            实测 RV 行数。wireIdAlignmentSource、wireIdOffset 记录每批匹配方式
%            和对外层帧号施加的偏移量，steadyTxToBinMs 为稳态中位时延 (ms，
%            无配对时间戳时 NaN)，fifoLagWarning 标记时延是否超过 70 ms。
%            循环另含 batchCyclicInfo、去重的重复历元
%            deduplicatedEpochsSec、成像物理历元 mergedEpochsSec、首脉冲
%            mergedIsarEpochsSec 和 mergedRvEpochsSec (s)。
%            加速度单位 m/s²，距离拟合 RMS 单位 m。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
merge = isfield(cfg,'sessionDirs') && ~isempty(cfg.sessionDirs);
if merge
    assert(isstring(cfg.sessionDirs) || iscellstr(cfg.sessionDirs), ...
        'bench:Session','sessionDirs 须为 string 数组或 cellstr。');
    dirs = string(cfg.sessionDirs(:));
    assert(all(~ismissing(dirs) & strlength(strip(dirs))>0 & isfolder(dirs)), ...
        'bench:Session','sessionDirs 中含空路径或不存在的会话目录。');
    if ~isfield(cfg,'batchFrameSelection'), cfg.batchFrameSelection = 'last'; end
    mustBeTextScalar(cfg.batchFrameSelection);
    selection = lower(string(cfg.batchFrameSelection));
    mustBeMember(selection,["last","all","cyclic"]);
else
    mustBeTextScalar(cfg.sessionDir);
    assert(isfolder(cfg.sessionDir),'bench:Session','会话目录不存在。');
    dirs = string(cfg.sessionDir);
end
if ~isfield(cfg,'targetIds'), cfg.targetIds = 'auto'; end
if ~isfield(cfg,'cyclicMode'), cfg.cyclicMode = 'off'; end
if ~isfield(cfg,'cyclicStrategy'), cfg.cyclicStrategy = 'best_cycle'; end
if ~isfield(cfg,'cyclicEpochStepSec'), cfg.cyclicEpochStepSec = []; end
if ~isfield(cfg,'expectedCycleLength'), cfg.expectedCycleLength = []; end
if ~isfield(cfg,'tipGateSearchBoundsM'), cfg.tipGateSearchBoundsM = [-0.85 -0.36]; end
if ~isfield(cfg,'tipGateRangeOffsetM'), cfg.tipGateRangeOffsetM = 0; end
if isfield(cfg,'LoOffsetUs')
    assert(~isfield(cfg,'loOffsetUs'),'bench:LoOffsetUs','请只指定一次本振偏移。');
    cfg.loOffsetUs = cfg.LoOffsetUs;
end
if ~isfield(cfg,'loOffsetUs'), cfg.loOffsetUs = []; end
if ~isfield(cfg,'noPlots'), cfg.noPlots = false; end
if ~isfield(cfg,'evalFcn'), cfg.evalFcn = @md_zt_eval_measured_session; end
validateattributes(cfg.evalFcn,{'function_handle'},{'scalar'});
validateattributes(cfg.noPlots,{'logical','numeric'},{'scalar','binary'});
if ~isnumeric(cfg.tipGateSearchBoundsM) || ~isempty(cfg.tipGateSearchBoundsM)
    validateattributes(cfg.tipGateSearchBoundsM,{'numeric'},{'vector','real','finite','numel',2,'increasing'});
    cfg.tipGateSearchBoundsM = double(cfg.tipGateSearchBoundsM(:).');
end
if ~isnumeric(cfg.loOffsetUs) || ~isempty(cfg.loOffsetUs)
    validateattributes(cfg.loOffsetUs,{'numeric'},{'scalar','real','finite'});
end
validateattributes(cfg.tipGateRangeOffsetM,{'numeric'},{'scalar','real','finite'});
ids = cfg.targetIds;
if (ischar(ids) || isStringScalar(ids)) && strcmpi(ids,'auto')
    ids = [];
elseif ~isnumeric(ids) || ~isempty(ids)
    ids = checked_ids(ids);
    assert(all(ids <= 9),'bench:TargetIds','目标编号须为 0..9。');
end
mustBeTextScalar(cfg.cyclicMode);
mustBeTextScalar(cfg.cyclicStrategy);
mode = lower(string(cfg.cyclicMode));
strategy = lower(string(cfg.cyclicStrategy));
mustBeMember(mode,["off","auto","force"]);
mustBeMember(strategy,["best_cycle","merge_cycles"]);
if ~isempty(cfg.cyclicEpochStepSec)
    validateattributes(cfg.cyclicEpochStepSec,{'numeric'},{'scalar','real','positive','finite'});
end
if ~isempty(cfg.expectedCycleLength)
    validateattributes(cfg.expectedCycleLength,{'numeric'},{'scalar','integer','positive','finite'});
end
opts = struct('targetIds',ids,'cyclicMode',mode,'cyclicStrategy',strategy, ...
    'cyclicEpochStepSec',cfg.cyclicEpochStepSec,'expectedCycleLength',cfg.expectedCycleLength, ...
    'tipGateSearchBoundsM',cfg.tipGateSearchBoundsM,'loOffsetUs',cfg.loOffsetUs, ...
    'tipGateRangeOffsetM',cfg.tipGateRangeOffsetM,'enablePlot',~cfg.noPlots,'figureVisible','off');
if isfield(cfg,'frequencyBiasHz') && ~isempty(cfg.frequencyBiasHz)
    validateattributes(cfg.frequencyBiasHz,{'numeric'},{'vector','real','finite','positive'});
    opts.frequencyBiasHz = double(cfg.frequencyBiasHz(:));
else
    biasHz = read_capture_bias(dirs(1));
    for b = 2:numel(dirs)
        assert(isequal(biasHz,read_capture_bias(dirs(b))),'bench:BiasMismatch', ...
            '会话 %s 和 %s 的 bias_khz 不一致或部分缺失，请核对采集配置。',dirs(1),dirs(b));
    end
    if ~isempty(biasHz), opts.frequencyBiasHz = biasHz; end
end
if isfield(cfg,'adcDelayUs') && ~isempty(cfg.adcDelayUs)
    validateattributes(cfg.adcDelayUs,{'numeric'},{'scalar','real','finite'});
    opts.adcDelayUs = double(cfg.adcDelayUs);
end
if isfield(cfg,'dopplerCarrierHz') && ~isempty(cfg.dopplerCarrierHz)
    validateattributes(cfg.dopplerCarrierHz,{'numeric'},{'scalar','real','finite','positive'});
    opts.dopplerCarrierHz = double(cfg.dopplerCarrierHz);
end
if isfield(cfg,'phaseCompensationMode') && ~isempty(cfg.phaseCompensationMode)
    mustBeTextScalar(cfg.phaseCompensationMode);
    phase = upper(string(cfg.phaseCompensationMode));
    if phase ~= ""
        mustBeMember(phase,["MODEL_CA","VARIANCE_UNIT","DOMINANT"]);
        opts.phaseCompensationMode = phase;
    end
end
if isfield(cfg,'tipGateReference') && ~isempty(cfg.tipGateReference)
    mustBeTextScalar(cfg.tipGateReference);
    reference = lower(string(cfg.tipGateReference));
    if reference ~= ""
        mustBeMember(reference,["prior","peak"]);
        opts.tipGateReference = reference;
    end
end
if isfield(cfg,'useFittedVelocityPrior') && ~isempty(cfg.useFittedVelocityPrior)
    validateattributes(cfg.useFittedVelocityPrior,{'logical'},{'scalar'});
    opts.useFittedVelocityPrior = cfg.useFittedVelocityPrior;
end
tipLeverM = NaN;
if isfield(cfg,'tipLeverM') && ~isempty(cfg.tipLeverM)
    validateattributes(cfg.tipLeverM,{'numeric'},{'scalar','real','finite','positive'});
    tipLeverM = double(cfg.tipLeverM);
    opts.idCfg.tipLeverM = tipLeverM;
end
if isfield(cfg,'rangeFitMethod') && ~isempty(cfg.rangeFitMethod)
    mustBeTextScalar(cfg.rangeFitMethod);
    method = lower(string(cfg.rangeFitMethod));
    if ~isequal(method,"")
        mustBeMember(method,["robust","ols"]);
        opts.rangeFitMethod = method;
    end
end
if isfield(cfg,'associationGateM') && ~isempty(cfg.associationGateM)
    validateattributes(cfg.associationGateM,{'numeric'},{'scalar','real','nonnegative','finite'});
    opts.associationGateM = double(cfg.associationGateM);
end
if isfield(cfg,'rcmcSearchRadiusBins') && ~isempty(cfg.rcmcSearchRadiusBins)
    validateattributes(cfg.rcmcSearchRadiusBins,{'numeric'},{'scalar','integer','>=',0,'<=',1024});
    opts.rcmcSearchRadiusBins = cfg.rcmcSearchRadiusBins;
end
if isfield(cfg,'hrrpFrameIds') && ~isempty(cfg.hrrpFrameIds)
    opts.hrrpFrameIds = checked_ids(cfg.hrrpFrameIds);
end
epochs = [];
if isfield(cfg,'frameEpochsSec') && ~isempty(cfg.frameEpochsSec)
    validateattributes(cfg.frameEpochsSec,{'numeric'},{'vector','finite','real','increasing'});
    epochs = double(cfg.frameEpochsSec(:).');
    assert(~isfield(opts,'hrrpFrameIds') || numel(opts.hrrpFrameIds)==numel(epochs), ...
        'bench:FrameCount','历元和帧号数量不一致。');
    if ~merge, opts.frameEpochsSec = epochs; end
end

if isfield(cfg,'targetsJson') && ~isempty(cfg.targetsJson) && strlength(string(cfg.targetsJson)) > 0
    [~,truth] = bench_apply_targets_config(rv_isar_default_config(),cfg);
    opts.targetsJson = cfg.targetsJson;
end
if merge
    step = cfg.cyclicEpochStepSec;
    if isfield(cfg,'epochStepSec') && ~isempty(cfg.epochStepSec)
        validateattributes(cfg.epochStepSec,{'numeric'},{'scalar','real','positive','finite'});
        step = cfg.epochStepSec;
    end
    if selection=="cyclic"
        if ~isempty(cfg.cyclicEpochStepSec), step = cfg.cyclicEpochStepSec; end
        if ~isfield(cfg,'overlapFrames'), cfg.overlapFrames = 1; end
        opts.cyclicMode = "off";  % 已按各批的实际周期解卷，合并后使用绝对时刻。
        [source,batches,audit] = merge_cyclic_sessions(dirs,epochs,step,cfg.overlapFrames,opts);
    else
        assert(~isempty(epochs) || ~isempty(step),'bench:Epochs', ...
            '多会话评估请显式提供 frameEpochsSec 或 epochStepSec。');
        [source,batches] = merge_sessions(dirs,selection,epochs,step,opts);
    end
else
    source = cfg.sessionDir;
end
evaluation = cfg.evalFcn(source,opts);
figs = gobjects(0);
if isfield(evaluation,'figureHandles') && ~isempty(evaluation.figureHandles)
    figs = evaluation.figureHandles(:);
    figs = figs(isgraphics(figs,'figure'));
    figureGuard = onCleanup(@() close_hidden(figs));
end
rows = evaluation.summaryTable;
required = {'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'};
assert(istable(rows) && ~isempty(rows) && all(ismember(required,rows.Properties.VariableNames)), ...
    'bench:MdSummary','MD_ZT 摘要缺少必要列或无有效结果。');
rows.meetsMinEpochs = rows.numFrames >= 9;
for k = 1:height(rows)
    threshold = "<9";
    if rows.meetsMinEpochs(k), threshold = ">=9"; end
    mode = string(rows.selectedMode(k));
    if ismissing(mode) || strlength(mode)==0, mode = "unidentified"; end
    fprintf('Target %d validEpochs=%d (%s) accel=%.6g m/s^2 rangeRMS=%.6g m mode=%s\n', ...
        rows.targetIndex(k),rows.numFrames(k),threshold,rows.fittedAccelMps2(k),rows.rangeFitRmsM(k),mode);
end
stamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
if merge
    root = merged_output_root(cfg,dirs(1),stamp);
else
    root = string(cfg.sessionDir);
end
folder = fullfile(root,"eval_md");
if ~isfolder(folder), mkdir(folder); end
[~,key] = fileparts(tempname(folder));
suffix = stamp+"_"+key;
stem = fullfile(folder,"eval_md_"+suffix);
result = struct('options',opts,'summary',table2struct(rows),'csvPath',stem+".csv",'jsonPath',stem+".json");
if merge
    result.mergedSessions = dirs;
    result.batchFrameSelection = selection;
    result.mergedFrameCount = numel(source.hrrpFrames);
    result.sourceBatches = batches;
    if selection=="cyclic"
        result.batchCyclicInfo = audit.batchCyclicInfo;
        result.deduplicatedEpochsSec = audit.deduplicatedEpochsSec;
        result.deduplicatedRvEpochsSec = audit.deduplicatedRvEpochsSec;
        result.mergedEpochsSec = audit.mergedEpochsSec;
        result.mergedIsarEpochsSec = cellfun(@(f) f.epochSec,source.hrrpFrames);
        result.mergedRvEpochsSec = [source.rvMeasurements.epochSec].';
    end
end
if isfield(opts,'targetsJson'), result.targets = truth.targets; end
if isfield(evaluation,'cyclicInfo') && ~isempty(evaluation.cyclicInfo)
    info = evaluation.cyclicInfo;
    result.cyclicInfo = info;
    fprintf('Cyclic unwrap: applied=%d firstFrame=%d lastFrame=%d K=%d selectedCycle=%s\n', ...
        info.applied,info.firstFrameId,info.lastFrameId,info.cycleLength,mat2str(info.selectedCycleIndex));
end
session = field_or(evaluation,'sessionInfo',struct());
result.sessionMeta = struct('wireIdOffset',field_or(session,'wireIdOffset',NaN), ...
    'wireIdAlignmentSource',field_or(session,'wireIdAlignmentSource',""), ...
    'phaseCompensationMode',field_or(session,'phaseCompensationMode',field_or(opts,'phaseCompensationMode',"MODEL_CA")), ...
    'tipGateReference',field_or(session,'tipGateReference',field_or(opts,'tipGateReference',"prior")), ...
    'tipLeverM',tipLeverM, ...
    'adcDelayUs',field_or(session,'adcDelayUs',field_or(opts,'adcDelayUs',0)), ...
    'useFittedVelocityPrior',field_or(session,'useFittedVelocityPrior',field_or(opts,'useFittedVelocityPrior',false)));
for name = ["dopplerCarrierHz","dopplerLambdaM"]
    if isfield(session,name), result.sessionMeta.(name) = session.(name); end
end
tracks = field_or(evaluation,'perTarget',struct([]));
[diagnostics,archive,result.identificationDetails] = collect_targets( ...
    tracks,result.summary,field_or(session,'dopplerHz',[]));
result.diagnosticsCsvPath = fullfile(folder,"frame_diagnostics_"+suffix+".csv");
result.workspaceMatPath = stem+"_workspace.mat";
result.isarGalleryPngPaths = strings(0,1);
assert(~any(isfile([result.csvPath,result.jsonPath,result.diagnosticsCsvPath,result.workspaceMatPath])), ...
    'bench:Output','评估文件已存在。');
writetable(rows,result.csvPath,'Encoding','UTF-8');
writetable(diagnostics,result.diagnosticsCsvPath,'Encoding','UTF-8');
if ~isempty(tracks)
    result.tipCsvPath = fullfile(folder,"tip_trajectories_"+suffix+".csv");
    assert(~isfile(result.tipCsvPath),'bench:Output','轨迹文件已存在。');
    tipColumns = {'targetIndex','cpi','epochSec','rangeM','velocityMps','tipPeakHz', ...
        'tipRangeBin','fittedAccelMps2','status'};
    writetable(diagnostics(:,tipColumns),result.tipCsvPath,'Encoding','UTF-8');
end
workspace = struct('options',opts,'summary',result.summary,'cyclicInfo',field_or(result,'cyclicInfo',[]), ...
    'sessionMeta',result.sessionMeta,'identificationDetails',result.identificationDetails, ...
    'perTargetArchive',archive);
save(result.workspaceMatPath,'-struct','workspace','-v7');
result.pngPaths = strings(0,1);
if ~cfg.noPlots
    for k = 1:numel(figs)
        result.pngPaths(k,1) = stem+"_fig"+k+".png";
        assert(~isfile(result.pngPaths(k)),'bench:Output','图像文件已存在。');
        exportgraphics(figs(k),result.pngPaths(k),'Resolution',150);
    end
    if isempty(figs) && ~isempty(archive)
        result.pngPaths = stem+"_tip_tracks.png";
        plot_tip_tracks(archive,result.pngPaths);
    end
    for k = 1:numel(archive)
        path = stem+"_isar_gallery_t"+archive(k).targetIndex+".png";
        if plot_isar_gallery(archive(k),path)
            result.isarGalleryPngPaths(end+1,1) = path;
        end
    end
end
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid>=0,'bench:Output','%s',msg);
guard = onCleanup(@() fclose(fid));
% 单目标也输出 JSON 数组，保持不同目标数下的读取方式一致。
payload = result;
payload.identificationDetails = num2cell(result.identificationDetails);
payload.isarGalleryPngPaths = cellstr(result.isarGalleryPngPaths);
fprintf(fid,'%s\n',jsonencode(payload));
fprintf('EVAL_MD_DONE %s\n',result.jsonPath);
end

function biasHz = read_capture_bias(folder)
%READ_CAPTURE_BIAS 读取单次采集记录的循环中频偏置。
% 功能说明：校验逗号分隔的 1..16 个整数 (1..100000 kHz)，按槽序换算为 Hz。
% 输入参数：folder 为输入会话目录标量 string。
% 输出参数：biasHz 为 N×1 double (Hz)，元数据文件或字段缺失时为 []。
biasHz = [];
path = fullfile(folder,'logs','capture_meta.json');
if ~isfile(path), return; end
try
    meta = jsondecode(fileread(path,'Encoding','UTF-8'));
catch err
    error('bench:CaptureMeta','无法读取 %s，%s',path,err.message);
end
assert(isstruct(meta) && isscalar(meta),'bench:CaptureMeta','%s 须为 JSON 对象。',path);
if ~isfield(meta,'bias_khz'), return; end
csv = meta.bias_khz;
assert(ischar(csv) && isrow(csv) && ~isempty(regexp(csv,'^\s*[0-9]+\s*(,\s*[0-9]+\s*){0,15}$','once')), ...
    'bench:BiasKhz','%s 的 bias_khz 须为 1..16 个逗号分隔的整数字符串。',path);
khz = str2double(split(string(csv),','));
assert(all(khz>=1 & khz<=100000),'bench:BiasKhz','%s 的 bias_khz 超出 1..100000 kHz。',path);
biasHz = khz(:)*1000;
end

function ids = checked_ids(value)
%CHECKED_IDS 校验目标编号或线缆帧号。
% 功能说明：检查 uint32 范围和唯一性，保持原有顺序。
% 输入参数：value 为非空数值向量。
% 输出参数：ids 为 1×N double 行向量。
validateattributes(value,{'numeric'},{'vector','nonempty','integer','>=',0,'<',2^32});
ids = double(value(:).');
assert(numel(unique(ids))==numel(ids),'bench:DuplicateIds','编号不能重复。');
end

function root = merged_output_root(cfg,firstDir,stamp)
%MERGED_OUTPUT_ROOT 确定合并结果的独立输出根目录。
% 功能说明：优先使用显式根目录，自动命名时拒绝复用同名目录。
% 输入参数：cfg 为标量配置，firstDir、stamp 为首批路径和时间戳标量 string。
% 输出参数：root 为输出根目录标量 string。
for name = ["sessionDir","outputDir"]
    if isfield(cfg,name) && ~isempty(cfg.(name))
        mustBeTextScalar(cfg.(name));
        root = string(cfg.(name));
        if strlength(root)>0, return; end
    end
end
[ok,first] = fileattrib(firstDir);
assert(ok,'bench:Session','无法解析首批目录 %s。',firstDir);
root = fullfile(fileparts(first.Name),"eval_md_merged_"+stamp);
[ok,msg,msgId] = mkdir(root);
assert(ok && isempty(msgId),'bench:Output','无法新建合并目录 %s，%s',root,msg);
end

function [selected,batches,count] = select_bins(dirs,selection)
%SELECT_BINS 按各批二进制文件头筛选完整帧。
% 功能说明：按原始 CPI 排序，last 只取末帧，其他模式保留全部完整帧。
% 输入参数：dirs 为 B×1 string，selection 为选帧模式标量 string。
% 输出参数：selected 为 B×1 文件列表 cell，附各文件的全槽 Q5 匹配键，
%   batches 为 B×1 溯源结构数组，
%   count 为完整入选帧总数标量 double。
selected = cell(size(dirs));
batches = repmat(struct('sessionDir',"",'binFiles',[],'sourceCpis',[],'mergedCpis',[], ...
    'epochSec',[],'hrrpFrameIds',[],'rvFrameIds',[],'loFallback',false, ...
    'wireIdAlignmentSource',"direct",'wireIdOffset',0,'steadyTxToBinMs',NaN,'fifoLagWarning',false, ...
    'rvFallback',false,'rvMeasurementCount',[]),size(dirs));
count = 0;
for b = 1:numel(dirs)
    files = dir(fullfile(dirs(b),'cpi_*.bin'));
    files = files(~[files.isdir]);
    cpis = nan(size(files));
    for j = 1:numel(files)
        [cpis(j),files(j).q5Key] = read_bin(files(j));
    end
    [cpis,order] = sort(cpis);
    keep = find(isfinite(cpis));
    assert(~isempty(keep),'bench:Frames','%s 中没有完整的 cpi_*.bin。',dirs(b));
    if selection=="last", keep = keep(end); end
    selected{b} = files(order(keep));
    batches(b).sessionDir = dirs(b);
    batches(b).binFiles = string({selected{b}.name});
    batches(b).sourceCpis = reshape(cpis(keep),1,[]);
    batches(b).mergedCpis = count+(0:numel(keep)-1);
    count = count+numel(keep);
end
end

function [session,batches] = merge_sessions(dirs,selection,epochs,step,opts)
%MERGE_SESSIONS 将独立采集的板端距离像按物理时钟拼接。
% 功能说明：先按文件头筛选完整帧并校验总数，仅解包选中的 I/Q。各批独立
%   匹配原始帧号，重编号后将每帧的 RV 观测放在 ISAR 首脉冲前一个 RV 段。
% 输入参数：dirs 为 B×1 string，selection 为 "last" 或 "all"，epochs 为
%   1×K 历元 (s) 或 []，step 为步长 (s) 或 []，opts 为评估选项标量结构。
% 输出参数：session 为 MD_ZT 内存会话，batches 为 B×1 逐批溯源结构数组。
[selected,batches,count] = select_bins(dirs,selection);
if isempty(epochs), epochs = (0:count-1)*double(step); end
assert(numel(epochs)==count && (~isfield(opts,'hrrpFrameIds') || numel(opts.hrrpFrameIds)==count), ...
    'bench:FrameCount','历元或线缆帧号数量与选中的 %d 帧不一致。',count);
validateattributes(epochs,{'double'},{'finite','increasing'});
board = rv_isar_default_config();
isarDelaySec = board.rv.Na*board.rv.Ta;
frames = cell(count,1);
rv = repmat(struct('epochSec',[],'rangeM',[],'velocityMps',[]),count,1);
for b = 1:numel(dirs)
    batch = batches(b);
    indices = batch.mergedCpis+1;
    batch.epochSec = epochs(indices);
    if isfield(opts,'hrrpFrameIds'), batch.hrrpFrameIds = opts.hrrpFrameIds(indices); end
    [loRows,batch] = match_manifest(batch,selection,[selected{b}.q5Key]);
    csv = read_rv_csv(batch.sessionDir);
    batch.rvMeasurementCount = zeros(size(indices));
    for j = 1:numel(indices)
        k = indices(j);
        frames{k} = load_frame(selected{b}(j),batch.sourceCpis(j),loRows{j},epochs(k));
        frames{k}.cpi = k-1;
        if isempty(csv), continue; end
        take = csv.frame_id==batch.rvFrameIds(j);
        if ~any(take) && selection=="last"
            batch.rvFallback = true;
            batch.rvFrameIds(j) = csv.frame_id(end);
            take = csv.frame_id==batch.rvFrameIds(j);
        end
        if any(take)
            batch.rvMeasurementCount(j) = nnz(take);
            rv(k).epochSec = epochs(k)-isarDelaySec;
            rv(k).rangeM = csv.range_m(take);
            rv(k).velocityMps = csv.vel_mps(take);
        end
    end
    batches(b) = batch;
end
rv = rv(~cellfun(@isempty,{rv.epochSec}));
session = struct('hrrpFrames',{frames},'rvMeasurements',rv);
end

function [session,batches,audit] = merge_cyclic_sessions(dirs,epochs,step,overlap,opts)
%MERGE_CYCLIC_SESSIONS 逐批解卷并独立合并成像帧和实测距速。
% 功能说明：只在批内关联线缆号，跨批按物理历元择优，再分配零基 CPI。
% 输入参数：dirs 为 B×1 string，epochs 为完整 RV 历元向量 (s) 或 []，
%   step 为步长 (s) 或 []，overlap 为无计划时重叠帧数，opts 为评估选项。
% 输出参数：session 为 MD_ZT 内存会话，batches 为 B×1 溯源结构数组，
%   audit 为含逐批解卷、去重和合并历元 (s) 的标量结构。
[files,batches,count] = select_bins(dirs,"cyclic");
if isfield(opts,'hrrpFrameIds')
    assert(numel(opts.hrrpFrameIds)==count,'bench:FrameCount','线缆帧号需覆盖各批全部完整 CPI。');
end
images = cell(size(dirs));
counts = cell(size(dirs));
details = cell(size(dirs));
model = "";
for b = 1:numel(dirs)
    plan = cyclic_plan(dirs(b),b,epochs,step,opts.expectedCycleLength,overlap);
    if plan.targetModel~=""
        assert(model=="" || model==plan.targetModel,'bench:CyclicModel','不能合并不同目标模型的会话。');
        model = plan.targetModel;
    end
    if isfield(opts,'hrrpFrameIds')
        batches(b).hrrpFrameIds = opts.hrrpFrameIds(batches(b).mergedCpis+1);
    end
    [images{b},counts{b},details{b},batches(b)] = unwrap_batch(files{b},batches(b),plan,opts);
end
frames = vertcat(images{:});
rv = vertcat(counts{:});
info = vertcat(details{:});
assert(~isempty(frames),'bench:CyclicFrames','解卷后没有可用的 HRRP 帧。');
assert(~isempty(rv),'bench:CyclicFrames','解卷后没有可用的 RV 观测。');
physical = vertcat(info.selectedEpochsSec);
[keep,audit.deduplicatedEpochsSec] = best_records(physical, ...
    false(size(frames)),cellfun(@(f) numel(f.targetId),frames));
[keepRv,audit.deduplicatedRvEpochsSec] = best_records([rv.epochSec].', ...
    vertcat(info.rvLoError),arrayfun(@(r) numel(r.rangeM),rv));
frames = frames(keep);
for k = 1:numel(frames), frames{k}.cpi = k-1; end
assert(all(diff(cellfun(@(f) f.epochSec,frames))>0),'bench:CyclicTime','合并后的 ISAR 时刻须严格递增。');
session = struct('hrrpFrames',{frames},'rvMeasurements',rv(keepRv));
audit.mergedEpochsSec = physical(keep);

% sourceBatches 的数组沿原始 CPI 排列，未进入最终结果的 mergedCpis 写为 null。
imageBatch = repelem((1:numel(dirs)).',cellfun(@numel,images));
rvBatch = repelem((1:numel(dirs)).',cellfun(@numel,counts));
cpis = vertcat(info.selectedCpis);
rvIds = vertcat(info.rvFrameIds);
for b = 1:numel(dirs)
    dest = find(imageBatch(keep)==b);
    info(b).retainedCpis = cpis(keep(dest));
    info(b).deduplicatedCpis = setdiff(info(b).selectedCpis,info(b).retainedCpis,'stable');
    info(b).mergedCpis = dest-1;
    info(b).retainedRvFrameIds = rvIds(keepRv(rvBatch(keepRv)==b));
    [~,pos] = ismember(info(b).retainedCpis,batches(b).sourceCpis);
    batches(b).mergedCpis = nan(size(batches(b).sourceCpis));
    batches(b).mergedCpis(pos) = dest-1;
end
audit.batchCyclicInfo = info;
end

function plan = cyclic_plan(folder,b,epochs,step,k,overlap)
%CYCLIC_PLAN 获取循环批的真实时间轴。
% 功能说明：优先读取 AWG 记录的实际批长和历元。无记录时按等步长推算，
%   若提供了全局历元，则复用上传端规划器还原末批前移和实际长度。
% 输入参数：folder 为会话目录 string，b 为一基批号，epochs 为全局 RV 历元
%   向量 (s) 或 []，step 为步长 (s) 或 []，k 为预期帧数或 []，overlap 为重叠帧数。
% 输出参数：plan 为含物理历元、步长、ISAR 延迟 (s)、周期长度及模型的标量结构。
path = fullfile(folder,'awg_cyclic_batch.json');
if isfile(path)
    plan = jsondecode(fileread(path,'Encoding','UTF-8'));
    assert(isstruct(plan) && isscalar(plan) && all(isfield(plan, ...
        {'batchEpochsSec','cycleLength','epochStepSec','isarDelaySec','targetModel'})), ...
        'bench:CyclicPlan','%s 缺少循环批次字段。',path);
    mustBeTextScalar(plan.targetModel);
    plan.targetModel = lower(string(plan.targetModel));
    mustBeMember(plan.targetModel,["zxt4","rcs10"]);
else
    assert(~isempty(k) && ~isempty(step),'bench:CyclicPlan', ...
        '%s 不存在，请提供 expectedCycleLength 和 cyclicEpochStepSec 或 epochStepSec。',path);
    validateattributes(k,{'numeric'},{'scalar','integer','>=',3});
    validateattributes(overlap,{'numeric'},{'scalar','integer','nonnegative','<',k});
    if isempty(epochs)
        times = ((b-1)*(k-overlap)+(0:k-1))*step;
    else
        schedule = hil_plan_overlap_batches(epochs,k,overlap,3);
        assert(b<=height(schedule),'bench:CyclicPlan','第 %d 批超出给定的 RV 历元计划。',b);
        times = schedule.epochsSec{b};
    end
    board = rv_isar_default_config();
    plan = struct('batchEpochsSec',times,'epochStepSec',step,'cycleLength',numel(times), ...
        'isarDelaySec',board.rv.Na*board.rv.Ta,'targetModel',"");
end
validateattributes(plan.cycleLength,{'numeric'},{'scalar','integer','finite','>=',3});
validateattributes(plan.isarDelaySec,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(plan.batchEpochsSec,{'numeric'}, ...
    {'vector','numel',plan.cycleLength,'real','finite','increasing'});
plan.batchEpochsSec = double(plan.batchEpochsSec(:));
assert(~isempty(plan.epochStepSec),'bench:CyclicPlan','%s 循环解卷需要等步长计划。',folder);
validateattributes(plan.epochStepSec,{'numeric'},{'scalar','real','finite','positive'});
assert(all(abs(diff(plan.batchEpochsSec)-plan.epochStepSec)<=1e-6), ...
    'bench:CyclicPlan','%s 历元与批内步长不一致。',folder);
end

function [frames,rv,info,batch] = unwrap_batch(files,batch,plan,opts)
%UNWRAP_BATCH 从采集顺序恢复一批的有效 CPI 和独立 RV 测量。
% 功能说明：按同一线缆号连接当前 RV 与 HRRP，清单只提供目的帧的 LO。
%   缺 BIN 的 RV 仍参与解卷。用相对时刻索引原始计划，避免累加时延。
% 输入参数：files 为完整 BIN 的 dir 结构数组，batch、plan、opts 依次为单批
%   溯源、AWG 计划和 MD_ZT 选项标量结构。
% 输出参数：frames 为 M×1 成像帧 cell，rv 为 N×1 实测距速结构数组，
%   info、batch 为批内解卷摘要及更新后的溯源结构，所有时刻单位为 s。
csv = read_rv_csv(batch.sessionDir);
assert(~isempty(csv),'bench:RvCsv','%s 缺少有效 rv_frames.csv。',batch.sessionDir);
ids = unique(csv.frame_id,'stable');
[loRows,batch] = match_manifest(batch,"cyclic",[files.q5Key],ids);
wire = batch.hrrpFrameIds(:);
assert(all(isfinite(wire)) && numel(unique(wire))==numel(wire), ...
    'bench:WireIds','%s 无法唯一确定 HRRP 线缆帧号。',batch.sessionDir);
assert(any(~cellfun(@isempty,loRows)),'bench:Manifest', ...
    '%s 没有匹配的 frame_manifest.jsonl 记录。',batch.sessionDir);
if ~all(ismember(wire,ids))
    % 两路独立丢帧时，以首条 RV 为参考按 uint32 帧号恢复前后顺序。
    ids = union(ids,wire,'stable');
    [~,order] = sort(mod(ids-ids(1)+2^31,2^32)-2^31);
    ids = ids(order);
end
[~,bin] = ismember(ids,wire);
failed = cellfun(@lo_failed,loRows);
input = repmat(struct('frameId',0,'rangesM',[],'velsMps',[],'cpi',NaN, ...
    'hasCompleteCpi',false,'loError',false),numel(ids),1);
batch.rvMeasurementCount = zeros(size(batch.sourceCpis));
for j = 1:numel(ids)
    take = csv.frame_id==ids(j);
    input(j).frameId = ids(j);
    input(j).rangesM = csv.range_m(take);
    input(j).velsMps = csv.vel_mps(take);
    i = bin(j);
    if i>0
        input(j).cpi = batch.sourceCpis(i);
        input(j).hasCompleteCpi = true;
        input(j).loError = failed(i);
        batch.rvMeasurementCount(i) = nnz(take);
    end
end
args = struct('mode','force','strategy',opts.cyclicStrategy, ...
    'expectedCycleLength',plan.cycleLength,'epochStepSec',plan.epochStepSec);
if isfield(opts,'associationGateM'), args.associationGateM = opts.associationGateM; end
[u,info] = md_zt_unwrap_cyclic_frames(input,args);
assert(info.cycleLength==plan.cycleLength,'bench:CyclicLength', ...
    '%s 解卷周期 %d 与计划 %d 不符。',batch.sessionDir,info.cycleLength,plan.cycleLength);
% 采集恰从相位 1 开始时，首条记录之前的回卷在日志中不可见。
phase = 1+round(u.isarEpochsSec/plan.epochStepSec);
first = phase==1;
idx = bin(u.isarIndices(~first));
info.applied = true;
info.sessionDir = batch.sessionDir;
info.targetModel = plan.targetModel;
info.batchEpochsSec = plan.batchEpochsSec;
info.epochStepSec = plan.epochStepSec;
info.isarDelaySec = plan.isarDelaySec;
info.rawCpis = batch.sourceCpis(:);
info.relayRvFrameIds = batch.rvFrameIds(:);  % 下发参数的上一条 RV，不参与当前帧计时。
batch.rvFrameIds = batch.hrrpFrameIds;
batch.rvFrameIds(batch.rvMeasurementCount==0) = NaN;
info.selectedCpis = info.rawCpis(idx);
info.excludedCpis = setdiff(info.rawCpis,info.selectedCpis,'stable');
info.loErrorCpis = info.rawCpis(failed);
info.excludedWrapCpis = [info.rawCpis(bin(u.isarIndices(first)));info.excludedWrapCpis];
info.excludedWrapFrameIds = [ids(u.isarIndices(first));info.excludedWrapFrameIds];
info.selectedEpochsSec = plan.batchEpochsSec(phase(~first));
info.isarEpochsSec = info.selectedEpochsSec+plan.isarDelaySec;
batch.epochSec = nan(size(batch.sourceCpis));
batch.epochSec(idx) = info.isarEpochsSec;
frames = cell(numel(idx),1);
for j = 1:numel(idx)
    i = idx(j);
    frames{j} = load_frame(files(i),batch.sourceCpis(i),loRows{i},info.isarEpochsSec(j));
end
info.rvFrameIds = ids(u.rvIndices);
info.rvEpochsSec = plan.batchEpochsSec(1+round(u.rvEpochsSec/plan.epochStepSec));
info.rvLoError = [input(u.rvIndices).loError].';
rv = repmat(struct('epochSec',[],'rangeM',[],'velocityMps',[]),numel(u.rvIndices),1);
for j = 1:numel(u.rvIndices)
    obs = input(u.rvIndices(j));
    rv(j).epochSec = info.rvEpochsSec(j);
    rv(j).rangeM = obs.rangesM;
    rv(j).velocityMps = obs.velsMps;
end
end

function [keep,duplicates] = best_records(times,failed,targets)
%BEST_RECORDS 选择每个物理历元的最佳记录。
% 功能说明：按绝对 1 µs 容差分组，优先无 LO 错误、目标多的记录，平局取先到者。
% 输入参数：times 为 N×1 double 历元 (s)，failed 为 N×1 logical 错误标志，
%   targets 为 N×1 double 目标数。
% 输出参数：keep 为按时刻升序的一基下标列向量，duplicates 为发生重复的历元 (s)。
[~,~,group] = uniquetol(times,1e-6,'DataScale',1);
[~,order] = sortrows([group,failed,targets],[1 2 -3]);
keep = order([true;diff(group(order))~=0]);
duplicates = times(keep(accumarray(group,1)>1));
end

function frame = load_frame(file,sourceCpi,row,epochSec)
%LOAD_FRAME 解包选中帧并附上对应本振参数。
% 功能说明：复核原始 CPI，保留清单中本振相关字段的名称和类型。
% 输入参数：file 为 dir 标量结构，sourceCpi 为原始帧号，row 为清单标量
%   结构或 []，epochSec 为 ISAR 首脉冲时刻标量 double (s)。
% 输出参数：frame 为尚未重编号的 MD_ZT 帧标量结构。
[cpi,~,frame] = read_bin(file);
assert(cpi==sourceCpi,'bench:Frames','选帧后 BIN 已发生变化。');
frame.epochSec = epochSec;
if isempty(row), return; end
names = string(fieldnames(row));
fields = startsWith(names,"lo_") | ismember(names,["loStartSecPerPulse","loError","status"]);
for name = names(fields).'
    frame.(name) = row.(name);
end
end

function [cpi,q5Key,frame] = read_bin(file)
%READ_BIN 检查完整 HRRP 文件，按需解包板端距离像。
% 功能说明：选帧时只读小端头、描述符和补零，按文件大小检查载荷；
%   请求第三个输出时再读取交织 int32 I/Q。
% 输入参数：file 为 dir 返回的标量文件结构。
% 输出参数：cpi 为 double 帧号（不完整时 NaN），q5Key 为按槽序串接的
%   距离、带符号速度 Q5 标量 string，frame 为含 32×1024×N
%   complex double、零基槽号、距离 (m) 和速度 (m/s) 的标量结构。
cpi = NaN;
q5Key = "";
frame = [];
if file.bytes<16, return; end
path = fullfile(file.folder,file.name);
[fid,msg] = fopen(path,'rb','ieee-le');
assert(fid>=0,'bench:BinOpen','%s，%s',path,msg);
guard = onCleanup(@() fclose(fid));
magic = fread(fid,4,'*char').';
version = fread(fid,1,'uint8');
n = fread(fid,1,'uint8');
header = fread(fid,1,'uint16');
id = fread(fid,1,'uint32');
bytes = fread(fid,1,'uint32');
if isempty(bytes) || ~strcmp(magic,'HRRP') || version~=1 || n<1 || n>16 || ...
        header~=8*ceil((16+12*n)/8) || bytes~=32*1024*8*n || file.bytes~=header+bytes
    return
end
d = fread(fid,[3 n],'*uint32');
padding = fread(fid,header-16-12*n,'*uint8');
if ftell(fid)~=header || any(padding) || ~isequal(double(d(1,:)),0:n-1), return; end
cpi = id;
rangeQ5 = double(d(2,:));
velocityQ5 = double(typecast(d(3,:),'int32'));
q5Key = string(sprintf('%d,%d;',[rangeQ5;velocityQ5]));
if nargout<3, return; end
words = fread(fid,[2 bytes/8],'int32');
assert(numel(words)==bytes/4 && isempty(fread(fid,1,'*uint8')), ...
    'bench:BinSize','HRRP 载荷长度异常 %s。',path);
iq = permute(reshape(complex(words(1,:),words(2,:)),1024,32,n),[2 1 3]);
frame = struct('iq',iq,'targetId',double(d(1,:)),'rangeM',rangeQ5/32, ...
    'velocityMps',velocityQ5/32);
end

function [loRows,batch] = match_manifest(batch,selection,binKeys,loggedIds)
%MATCH_MANIFEST 由原始 CPI 关联本批 viewer、relay 和 RV 记录。
% 功能说明：优先使用显式帧号或直接命中。外层编号完全错开时按 Q5 和
%   收发时间推断固定偏移。仅用匹配帧统计时延，last 另允许回退到末条有效 LO。
% 输入参数：batch 为单批溯源结构，selection 为选帧模式标量 string，
%   binKeys 为与原始 CPI 一一对应的 1×K 全槽 Q5 字符串，
%   loggedIds 为循环采集顺序的 RV 帧号列向量（可选，默认 []）。
% 输出参数：loRows 为 1×K 清单 cell，batch 补充对齐后的线缆和 RV 帧号、
%   偏移依据以及稳态时延 (ms) 和 FIFO 告警标志。
if nargin<4, loggedIds = []; end
wire = batch.hrrpFrameIds;
rvIds = nan(size(batch.sourceCpis));
if ~isempty(wire)
    batch.wireIdAlignmentSource = "explicit";
else
    wire = nan(size(rvIds));
    viewer = read_json_rows(fullfile(batch.sessionDir,'hrrp_frames.jsonl'));
    logged = cellfun(@(r) frame_id(r,"cpi"),viewer);
    [hit,pos] = ismember(batch.sourceCpis,logged);
    for j = reshape(find(hit),1,[])
        row = viewer{pos(j)};
        wire(j) = frame_id(row,["frame_id","frame"]);
        rvIds(j) = frame_id(row,"rv_frame_id");
    end
end
% 即使已有帧号，也要从文件名保留接收时间的全部纳秒位。
rxNs = -ones(numel(wire),1,'int64');
for j = 1:numel(wire)
    name = char(batch.binFiles(j));
    ids = regexpi(name, ...
        '^cpi_([0-9a-f]{8})_frame_([0-9a-f]{8})_(\d+)\.bin$','tokens','once');
    if ~isempty(ids)
        if hex2dec(ids{1})~=batch.sourceCpis(j), continue; end
        if isnan(wire(j)), wire(j) = hex2dec(ids{2}); end
        rxNs(j) = parse_unix_ns(ids{3});
    elseif isfinite(wire(j))
        % 已有 viewer 或显式帧号时，兼容只保留 CPI 和时间戳的文件名。
        stamp = regexpi(name,'^cpi_[0-9a-f]+_(\d+)\.bin$','tokens','once');
        if ~isempty(stamp), rxNs(j) = parse_unix_ns(stamp{1}); end
    end
end
[manifest,txNs] = read_json_rows(fullfile(batch.sessionDir,'frame_manifest.jsonl'));
dest = cellfun(@(r) frame_id(r,"hrrp_frame_id"),manifest);
if isempty(batch.hrrpFrameIds) && any(isfinite(wire)) && ~isempty(dest) && ~any(ismember(wire,dest))
    delta = manifest_wire_offset(wire,binKeys,rxNs,manifest,dest,txNs);
    if delta~=0
        wire = wire+delta;
        batch.wireIdOffset = delta;
        batch.wireIdAlignmentSource = "manifest_q5_offset";
    end
end
if selection=="cyclic" && any(isnan(wire))
    % 旧版纯 CPI 文件名优先按同号匹配。两套独立计数仅在等长且完全分离时按序配对。
    missing = isnan(wire);
    if all(missing) && numel(loggedIds)==numel(wire) && ...
            ~any(ismember(batch.sourceCpis,[dest(:);loggedIds(:)]))
        wire = loggedIds(:).';
    else
        known = ismember(batch.sourceCpis,[dest(:);loggedIds(:)]);
        wire(missing & known) = batch.sourceCpis(missing & known);
    end
end
[hit,pos] = ismember(wire,dest);
if any(hit)
    batch = diagnose_fifo_lag(batch,rxNs(hit),txNs(pos(hit)));
end
if selection=="last" && ~hit
    fallback = find(cellfun(@valid_lo,manifest),1,'last');
    if ~isempty(fallback)
        pos = fallback;
        hit = true;
        batch.loFallback = true;
        if isnan(wire), wire = dest(pos); end
    end
end
loRows = cell(size(wire));
for j = reshape(find(hit),1,[])
    loRows{j} = manifest{pos(j)};
    id = frame_id(loRows{j},"rv_frame_id");
    if isfinite(id), rvIds(j) = id; end
end
batch.hrrpFrameIds = wire;
batch.rvFrameIds = rvIds;
end

function delta = manifest_wire_offset(wire,binKeys,rxNs,manifest,dest,txNs)
%MANIFEST_WIRE_OFFSET 用锁存的全槽 Q5 描述符估计外层帧号到目的帧号的偏移。
% 功能说明：和 MD_ZT 一致，收发时间齐全时只接受 [0,500) ms 的时延。
%   每个 BIN 对同一偏移最多投一票，多帧至少两票，平票不推断。
% 输入参数：wire、binKeys 为 1×K 外层帧号和 Q5 字符串，manifest、dest
%   为 N×1 清单 cell 和目的帧号。rxNs、txNs 分别为 K×1、N×1 int64
%   收发时间戳 (ns，-1 表示缺失)。
% 输出参数：delta 为标量 double 帧数，无唯一占优且合法的偏移时为 0。
delta = 0;
keys = strings(size(dest));
for k = 1:numel(manifest)
    q = field_or(manifest{k},'targets_q5',[]);
    if isfinite(dest(k)) && isnumeric(q) && ismatrix(q) && ~isempty(q) && ...
            (size(q,2)==2 || numel(q)==2) && all(isfinite(q) & q==fix(q),'all')
        keys(k) = sprintf('%d,%d;',q.');
    end
end
votes = cell(numel(wire),1);
for j = reshape(find(isfinite(wire)),1,[])
    rows = find(keys==binKeys(j));
    if rxNs(j)>=0
        tx = txNs(rows);
        rows = rows(tx<0 | (rxNs(j)>=tx & rxNs(j)-tx<500000000));
    end
    votes{j} = unique(dest(rows))-wire(j);
end
offsets = vertcat(votes{:});
if isempty(offsets), return; end
[best,count,leaders] = mode(offsets);
aligned = wire(isfinite(wire))+best;
if isscalar(leaders{1}) && (count>=2 || isscalar(wire)) && all(aligned>=0 & aligned<2^32)
    delta = best;
end
end

function batch = diagnose_fifo_lag(batch,rxNs,txNs)
%DIAGNOSE_FIFO_LAG 记录命中帧的稳态发送至落盘时延并告警。
% 功能说明：按 CPI 顺序保留有效时间对，超过 10 对时舍弃启动阶段前 5 对。
% 输入参数：batch 为单批溯源结构，rxNs、txNs 为等长 int64 列向量 (ns)，
%   -1 表示缺失时间戳。
% 输出参数：batch 为含中位时延 steadyTxToBinMs (ms) 和逻辑告警标志的结构。
valid = txNs>=0 & rxNs>=txNs;
delayNs = rxNs(valid)-txNs(valid);
if isempty(delayNs), return; end
if numel(delayNs)>10, delayNs = delayNs(6:end); end
batch.steadyTxToBinMs = median(double(delayNs))/1e6;
batch.fifoLagWarning = batch.steadyTxToBinMs>70;
if batch.fifoLagWarning
    warning('bench:FifoLag', ...
        ['批次 %s 的 HRRP 发送至 BIN 落盘稳态中位时延 %.3f ms 超过 70 ms（正常约 52 ms）。' ...
         '疑似 .2 参数 FIFO 至少滞后 1 帧，请核查中继积压及帧号对应关系。评估继续。'], ...
        batch.sessionDir,batch.steadyTxToBinMs);
end
end

function ns = parse_unix_ns(digits)
%PARSE_UNIX_NS 读取十进制 Unix 纳秒时间戳。
% 功能说明：直接解析为 int64，避免 double 舍入影响差值及 70 ms 阈值判断。
% 输入参数：digits 为非空十进制数字字符向量。
% 输出参数：ns 为 int64 标量 (ns)。
value = textscan(digits,'%d64',1);
ns = value{1};
end

function [rows,txNs] = read_json_rows(path)
%READ_JSON_ROWS 读取可选的逐帧 JSONL 日志。
% 功能说明：跳过空行和未写完的日志记录，按需从原文解析发送时间戳。
% 输入参数：path 为标量文件路径。
% 输出参数：rows 为 N×1 标量结构 cell，txNs 为逐行 int64 时间戳 (ns)，缺失为 -1。
rows = cell(0,1);
txNs = zeros(0,1,'int64');
if ~isfile(path), return; end
lines = strip(readlines(path,'Encoding','UTF-8'));
rows = cell(size(lines));
if nargout>1, txNs = -ones(size(lines),'int64'); end
for k = 1:numel(lines)
    if lines(k)=="", continue; end
    try
        row = jsondecode(lines(k));
    catch err
        warning('bench:FrameLog','忽略 %s 第 %d 行，%s',path,k,err.message);
        continue
    end
    if isstruct(row) && isscalar(row), rows{k} = row; end
    if nargout>1
        stamp = regexp(char(lines(k)),'"hrrp_tx_unix_ns"\s*:\s*"?(\d+)"?\s*[,}]','tokens','once');
        if ~isempty(stamp), txNs(k) = parse_unix_ns(stamp{1}); end
    end
end
keep = ~cellfun(@isempty,rows);
rows = rows(keep);
if nargout>1, txNs = txNs(keep); end
end

function id = frame_id(row,names)
%FRAME_ID 获取可选的无符号帧号。
% 功能说明：依次尝试兼容字段名，忽略无效编号。
% 输入参数：row 为日志标量结构，names 为 1×N string。
% 输出参数：id 为 uint32 范围内的标量 double 或 NaN。
id = NaN;
for name = names
    if ~isfield(row,name), continue; end
    x = row.(name);
    if isnumeric(x) && isscalar(x) && x>=0 && x<2^32 && x==fix(x)
        id = double(x);
        return
    end
end
end

function ok = valid_lo(row)
%VALID_LO 检查清单记录是否可用作末帧本振回退。
% 功能说明：排除发送错误、无后续历元及只含状态的记录。
% 输入参数：row 为标量清单结构。
% 输出参数：ok 为标量 logical。
ok = false;
if lo_failed(row), return; end
if isfield(row,'lo_init_ticks_10') || isfield(row,'lo_step_ticks_10')
    for key = ["lo_init_ticks_10","lo_step_ticks_10"]
        if ~isfield(row,key), return; end
        ticks = row.(key);
        if ~isnumeric(ticks) || ~isvector(ticks) || numel(ticks)<10 || ...
                ~all(isfinite(ticks) & ticks==fix(ticks)), return; end
    end
    ok = all(row.lo_init_ticks_10>=0);
    return
end
for key = ["lo_ticks_10","lo_delays_us","lo_quantized_delays_us","loStartSecPerPulse"]
    if isfield(row,key) && ~isempty(row.(key))
        ok = true;
        return
    end
end
end

function failed = lo_failed(row)
%LO_FAILED 判断目的帧是否有显式本振或下发错误。
% 功能说明：兼容状态名、错误文本、数值及逻辑标志，不要求具有步进表。
% 输入参数：row 为清单标量结构或 []。
% 输出参数：failed 为标量 logical。
failed = isfield(row,'status') && any(strcmpi(row.status,{'lo_error','send_error','no_next_epoch'}));
for key = ["lo_error","loError"]
    if isfield(row,key) && ~isempty(row.(key)) && any(row.(key)~=0,'all')
        failed = true;
    end
end
end

function csv = read_rv_csv(folder)
%READ_RV_CSV 读取本批的实测距速列。
% 功能说明：只依赖 relay 的帧号、距离与速度，保留每帧全部目标的原始顺序。
% 输入参数：folder 为标量会话目录 string。
% 输出参数：csv 为含 frame_id、range_m (m)、vel_mps (m/s) 的表，缺测时为空表。
path = fullfile(folder,'rv_frames.csv');
csv = table();
if ~isfile(path), return; end
csv = readtable(path,'Delimiter',',','VariableNamingRule','preserve');
if isempty(csv), return; end
assert(all(ismember({'frame_id','range_m','vel_mps'},csv.Properties.VariableNames)), ...
    'bench:RvCsv','%s 缺少 frame_id、range_m 或 vel_mps。',path);
validateattributes(csv.frame_id,{'numeric'},{'integer','>=',0,'<',2^32});
validateattributes(csv.range_m,{'numeric'},{'real','finite','nonnegative'});
validateattributes(csv.vel_mps,{'numeric'},{'real','finite'});
end

function value = field_or(source,name,fallback)
%FIELD_OR 读取评估器的可选字段。
% 功能说明：兼容旧版输出，字段或表列缺失、为空时返回指定默认值。
% 输入参数：source 为标量结构或表，name 为字段名，fallback 为任意默认值。
% 输出参数：value 为字段原值或默认值。
present = (isstruct(source) && isscalar(source) && isfield(source,name)) || ...
    (istable(source) && any(strcmp(name,source.Properties.VariableNames)));
if present && ~isempty(source.(name))
    value = source.(name);
else
    value = fallback;
end
end

function [rows,archive,details] = collect_targets(tracks,summary,dopplerHz)
%COLLECT_TARGETS 汇总逐帧诊断、离线复现数据和逐目标检验。
% 功能说明：保留未命中帧，按航迹号关联摘要。仅返回摘要的评估器也生成表头。
%   仅追加至少一个目标提供的 RCMC 移位来源和最大绝对移位量 (bin)。
% 输入参数：tracks、summary 为航迹及摘要结构数组，dopplerHz 为频率向量 (Hz) 或 []。
% 输出参数：rows 为逐帧表，archive 为裁剪后的航迹结构数组，details 与摘要一一对应。
names = {'targetIndex','cpi','epochSec','rangeM','velocityMps','basePeakBin','hrrpSnrDb', ...
    'tipGateStartBin','tipGateEndBin','tipRangeBin','tipPeakHz','tipRelDb','fittedAccelMps2','status'};
details = struct('targetIndex',{summary.targetIndex},'selectedMode',{summary.selectedMode}, ...
    'ladder',struct(),'candidateFits',[]);
parts = cell(numel(tracks),1);
records = cell(size(tracks));
metadata = arrayfun(@(t) field_or(t,'frameMetadata',table()),tracks(:),'UniformOutput',false);
hasShiftSource = any(cellfun(@(m) ~isempty(field_or(m,'rcmcShiftSource',[])),metadata));
hasMaxShift = any(cellfun(@(m) ~isempty(field_or(m,'rcmcMaxAbsShiftBins',[])),metadata));
for k = 1:numel(tracks)
    t = tracks(k);
    meta = metadata{k};
    images = field_or(t,'isarImages',{});
    if isnumeric(images), images = num2cell(images,[1 2]); end
    assert(iscell(images),'bench:MdImages','isarImages 应为逐帧图像或数值矩阵。');
    metaCpi = field_or(meta,'cpi',[]);
    cpi = field_or(t,'cpi',metaCpi);
    epochs = field_or(t,'tFrames',[]);
    n = max([numel(epochs),numel(cpi),numel(images)]);
    frames = (1:n).';
    a.targetIndex = field_or(t,'targetIndex',NaN);
    a.tFrames = frame_column(epochs,frames);
    a.cpi = frame_column(cpi,frames);
    a.rangeM = frame_column(field_or(t,'rangeM',[]),frames);
    a.velocityMps = frame_column(field_or(t,'velocityMps',[]),frames);
    a.tracksHz = frame_column(field_or(t,'tracksHz',[]),frames);
    % 元数据可能缺行，按 CPI 匹配，避免把后续帧的主峰用于当前帧裁剪。
    metaRows = frames;
    if ~isempty(metaCpi), [~,metaRows] = ismember(a.cpi,double(metaCpi)); end
    if isfield(t,'tipRangeBin') && ~isempty(t.tipRangeBin)
        a.tipRangeBin = frame_column(t.tipRangeBin,frames);
    else
        a.tipRangeBin = frame_column(field_or(meta,'tipRangeBin',[]),metaRows);
    end
    a.basePeakBin = frame_column(field_or(meta,'basePeakBin',[]),metaRows);
    a.hrrpSnrDb = frame_column(field_or(meta,'hrrpSnrDb',[]),metaRows);
    a.tipRelDb = frame_column(field_or(meta,'tipRelDb',[]),metaRows);
    a.frameMetadata = meta;
    a.fitRecord = field_or(t,'fitRecord',table());
    a.identification = field_or(t,'identification',[]);
    a.dopplerHz = dopplerHz;
    [a.isarCrops,a.cropBinRanges] = crop_images(images,a.basePeakBin);
    records{k} = a;

    j = find([summary.targetIndex]==a.targetIndex,1);
    if ~isempty(j)
        details(j).ladder = field_or(a.identification,'ladder',struct());
        details(j).candidateFits = candidate_fits(field_or(a.identification,'fits',{}));
    end
    gates = field_or(meta,'tipGateSearchBins',[]);
    if size(gates,2)~=2, gates = zeros(0,2); end
    parts{k} = table(repmat(a.targetIndex,n,1),a.cpi,a.tFrames,a.rangeM,a.velocityMps, ...
        a.basePeakBin,a.hrrpSnrDb,frame_column(gates(:,1),metaRows),frame_column(gates(:,2),metaRows), ...
        a.tipRangeBin,a.tracksHz,a.tipRelDb,repmat(field_or(t,'aHat',NaN),n,1), ...
        repmat(string(field_or(t,'status',"NaN")),n,1),'VariableNames',names);
    if hasShiftSource
        parts{k}.rcmcShiftSource = frame_column(string(field_or(meta,'rcmcShiftSource',[])),metaRows);
    end
    if hasMaxShift
        parts{k}.rcmcMaxAbsShiftBins = frame_column(field_or(meta,'rcmcMaxAbsShiftBins',[]),metaRows);
    end
end
if isempty(parts)
    archive = struct([]);
    rows = table('Size',[0,numel(names)],'VariableTypes',[repmat("double",1,13),"string"], ...
        'VariableNames',names);
else
    archive = [records{:}];
    rows = vertcat(parts{:});
end
end

function column = frame_column(values,indices)
%FRAME_COLUMN 按指定行号读取逐帧数值或文本。
% 功能说明：缺失帧填 NaN 或空字符串，保留实测的帧序及无效值。
% 输入参数：values 为可空数值或 string 向量，indices 为 N×1 源行号，0 表示未匹配。
% 输出参数：column 为 N×1 double 或 string，沿用原单位。
if isstring(values)
    column = strings(size(indices));
else
    column = nan(size(indices));
end
valid = indices>0 & indices<=numel(values);
if any(valid), column(valid) = values(indices(valid)); end
end

function candidates = candidate_fits(fits)
%CANDIDATE_FITS 提取各候选模型的参数和拟合指标。
% 功能说明：保留 H0 至 H3 的顺序，残差等大字段仅保存在 MAT 原始识别结果中。
% 输入参数：fits 为最多四项的拟合结构 cell，可为空。
% 输出参数：candidates 为结构数组，含模型名、残差平方和、RMS (Hz)、BIC 和参数向量。
candidates = [];
if ~iscell(fits) || isempty(fits), return; end
candidates = repmat(struct('model',"",'rss',NaN,'rmsHz',NaN,'bic',NaN,'theta',[]),1,numel(fits));
for k = 1:numel(fits)
    f = fits{k};
    candidates(k).model = field_or(f,'model',"H"+(k-1));
    candidates(k).rss = field_or(f,'rss',NaN);
    candidates(k).rmsHz = field_or(f,'rmsHz',NaN);
    candidates(k).bic = field_or(f,'bic',NaN);
    candidates(k).theta = field_or(f,'theta',[]);
end
end

function [crops,ranges] = crop_images(images,basePeakBin)
%CROP_IMAGES 截取工作区所需的主峰附近距离列。
% 功能说明：保留全部多普勒行，左右各取至多 120 bin。旧数据缺主峰时仅用
%   图像最强列定位裁剪窗，不改写实测诊断值。
% 输入参数：images 为逐帧二维幅度图 cell，basePeakBin 为 N×1 一基主峰列号。
% 输出参数：crops 为 N×1 cell，内含 single 矩阵，ranges 为 N×2 double 原图闭区间。
n = numel(basePeakBin);
crops = cell(n,1);
ranges = nan(n,2);
for k = 1:numel(images)
    img = images{k};
    if isempty(img), continue; end
    center = basePeakBin(k);
    if ~isfinite(center) || center<1 || center>size(img,2)
        [~,center] = max(max(abs(img),[],1));
    end
    limits = [max(1,round(center)-120),min(size(img,2),round(center)+120)];
    crops{k} = single(img(:,limits(1):limits(2)));
    ranges(k,:) = limits;
end
end

function written = plot_isar_gallery(a,path)
%PLOT_ISAR_GALLERY 等间隔展示同一目标的实测距离多普勒图。
% 功能说明：从有效图像中选至多六帧，按原图列号标记 HRRP 主峰和锥尖。
% 输入参数：a 为单目标归档结构，path 为 PNG 路径标量 string。
% 输出参数：written 为 logical 标量，无可绘帧时返回 false。
usable = cellfun(@(x) ~isempty(x) && all(isfinite(x),'all') && any(x~=0,'all'),a.isarCrops);
valid = find(usable & isfinite(a.tipRangeBin) & isfinite(a.tracksHz));
if isempty(valid), valid = find(usable); end
written = ~isempty(valid);
if ~written, return; end
assert(~isfile(path),'bench:Output','画廊文件已存在。');
count = min(6,numel(valid));
selected = valid(round(linspace(1,numel(valid),count)));
cols = min(count,3);
rows = ceil(count/cols);
fig = figure('Visible','off','Color','w','Position',[50 50 460*cols 345*rows]);
guard = onCleanup(@() delete(fig));
layout = tiledlayout(fig,rows,cols,'TileSpacing','compact','Padding','compact');
for i = 1:count
    k = selected(i);
    img = a.isarCrops{k};
    bins = a.cropBinRanges(k,1):a.cropBinRanges(k,2);
    center = a.basePeakBin(k);
    if ~isfinite(center) || center<bins(1) || center>bins(end)
        [~,col] = max(max(abs(img),[],1));
        center = bins(col);
    end
    take = abs(bins-center)<=100;
    fd = a.dopplerHz;
    if numel(fd)~=size(img,1)
        % 旧版未记录频轴时，按实板 1 ms PRI 和已移频的行序恢复。
        nf = size(img,1);
        fd = ((0:nf-1)-floor(nf/2))*1000/nf;
    end
    label = sprintf('CPI %d   t=%.4f s\nSNR=%.1f dB   tip_fd=%.1f Hz', ...
        a.cpi(k),a.tFrames(k),a.hrrpSnrDb(k),a.tracksHz(k));
    ax = nexttile(layout);
    plotting.draw_isar_img(img(:,take),bins(take),fd,'Axes',ax,'ApplyFftshiftDim1',false, ...
        'CLimDb',[-35 0],'Titles',label,'XLabel','Range (bin)','YLabel','Doppler (Hz)', ...
        'ShowColorbar',false);
    axis(ax,'manual');
    hold(ax,'on');
    if isfinite(a.basePeakBin(k)), xline(ax,a.basePeakBin(k),'w--','LineWidth',1.2); end
    if isfinite(a.tipRangeBin(k)) && isfinite(a.tracksHz(k))
        plot(ax,a.tipRangeBin(k),a.tracksHz(k),'wo','MarkerSize',9,'LineWidth',1.6);
    end
end
cb = colorbar(ax);
cb.Layout.Tile = 'east';
cb.Label.String = 'Amplitude (dB)';
exportgraphics(fig,path,'Resolution',150);
end

function plot_tip_tracks(tracks,path)
%PLOT_TIP_TRACKS 在评估器未返回图窗时按目标补绘锥尖轨迹。
% 功能说明：每个目标一个坐标轴，导出后释放隐藏图窗。
% 输入参数：tracks 为 perTarget 结构数组，path 为 PNG 路径标量 string。
% 输出参数：无，保存轨迹图。
assert(~isfile(path),'bench:Output','图像文件已存在。');
fig = figure('Visible','off');
guard = onCleanup(@() delete(fig));
layout = tiledlayout(fig,'flow');
for k = 1:numel(tracks)
    ax = nexttile(layout);
    plot(ax,tracks(k).tFrames,tracks(k).tracksHz,'o-');
    grid(ax,'on');
    title(ax,"目标 "+tracks(k).targetIndex);
    xlabel(ax,'ISAR 首脉冲历元 (s)');
    ylabel(ax,'锥尖峰值 (Hz)');
end
exportgraphics(fig,path,'Resolution',150);
end

function close_hidden(figs)
%CLOSE_HIDDEN 释放评估器返回的隐藏图窗。
% 功能说明：仅删除仍有效的隐藏图窗，保留调用者的其他窗口。
% 输入参数：figs 为 N×1 图窗句柄。
% 输出参数：无。
for k = 1:numel(figs)
    if isgraphics(figs(k),'figure') && strcmp(get(figs(k),'Visible'),'off')
        delete(figs(k));
    end
end
end
