function result = bench_eval_md_zt(cfg)
%BENCH_EVAL_MD_ZT 调用 MD_ZT 实测评估并保存每个目标的微动识别摘要。
%
% 功能说明：
%   透传判读选项，保留 summaryTable 的拟合和识别字段，标注有效历元数
%   是否达到 9。每次评估使用独立的时间戳和随机后缀。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。sessionDir 为已有会话目录，
%         targetIds 默认为 'auto'（按实测槽号选择），也可指定零基向量。
%         targetsJson 为可选真值路径，仅用于归档。cyclicMode 默认 'off'，
%         可选 'auto' 或 'force'。cyclicEpochStepSec 为正步长 (s)，默认 []；
%         cyclicStrategy 默认 'best_cycle'，可选 'merge_cycles'；
%         expectedCycleLength 为预期周期帧数，默认 []。tipGateSearchBoundsM 为
%         递增二元向量（默认 [-0.85 -0.36] m），[] 表示全幅搜索。
%         tipGateRangeOffsetM 默认 0 m。loOffsetUs（或 LoOffsetUs）为可选本振
%         偏移 (µs)，默认 []，由评估器读取 frame_manifest.jsonl。
%         rcmcSearchRadiusBins 为可选板端半径 (bin)。hrrpFrameIds
%         和 frameEpochsSec 为按 CPI 升序的可选线缆帧号和 ISAR 历元 (s)。
%         noPlots 默认 false，evalFcn 默认为 @md_zt_eval_measured_session。
%
% 输出参数：
%   result - 标量 struct，含 options、逐目标 summary 结构数组及 csvPath、
%            jsonPath，可含 cyclicInfo。加速度单位 m/s²，距离拟合 RMS 单位 m。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeTextScalar(cfg.sessionDir);
assert(isfolder(cfg.sessionDir),'bench:Session','会话目录不存在。');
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
if isfield(cfg,'rcmcSearchRadiusBins') && ~isempty(cfg.rcmcSearchRadiusBins)
    validateattributes(cfg.rcmcSearchRadiusBins,{'numeric'},{'scalar','integer','>=',0,'<=',1024});
    opts.rcmcSearchRadiusBins = cfg.rcmcSearchRadiusBins;
end
if isfield(cfg,'hrrpFrameIds') && ~isempty(cfg.hrrpFrameIds)
    opts.hrrpFrameIds = checked_ids(cfg.hrrpFrameIds);
end
if isfield(cfg,'frameEpochsSec') && ~isempty(cfg.frameEpochsSec)
    validateattributes(cfg.frameEpochsSec,{'numeric'},{'vector','finite','real','increasing'});
    opts.frameEpochsSec = double(cfg.frameEpochsSec(:).');
    assert(~isfield(opts,'hrrpFrameIds') || numel(opts.hrrpFrameIds)==numel(opts.frameEpochsSec), ...
        'bench:FrameCount','历元和帧号数量不一致。');
end

if isfield(cfg,'targetsJson') && ~isempty(cfg.targetsJson) && strlength(string(cfg.targetsJson)) > 0
    [~,truth] = bench_apply_targets_config(rv_isar_default_config(),cfg);
    opts.targetsJson = cfg.targetsJson;
end
evaluation = cfg.evalFcn(cfg.sessionDir,opts);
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
folder = fullfile(string(cfg.sessionDir),"eval_md");
if ~isfolder(folder), mkdir(folder); end
[~,key] = fileparts(tempname(folder));
stem = fullfile(folder,"eval_md_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))+"_"+key);
result = struct('options',opts,'summary',table2struct(rows),'csvPath',stem+".csv",'jsonPath',stem+".json");
if isfield(opts,'targetsJson'), result.targets = truth.targets; end
if isfield(evaluation,'cyclicInfo') && ~isempty(evaluation.cyclicInfo)
    info = evaluation.cyclicInfo;
    result.cyclicInfo = info;
    fprintf('Cyclic unwrap: applied=%d firstFrame=%d lastFrame=%d K=%d selectedCycle=%s\n', ...
        info.applied,info.firstFrameId,info.lastFrameId,info.cycleLength,mat2str(info.selectedCycleIndex));
end
assert(~isfile(result.csvPath) && ~isfile(result.jsonPath),'bench:Output','评估文件已存在。');
writetable(rows,result.csvPath,'Encoding','UTF-8');
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid>=0,'bench:Output','%s',msg);
guard = onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(result));
fprintf('EVAL_MD_DONE %s\n',result.jsonPath);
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
