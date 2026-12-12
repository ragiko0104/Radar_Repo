function result = bench_eval_md_zt(cfg)
%BENCH_EVAL_MD_ZT 调用 MD_ZT 实测评估并保存每个目标的微动识别摘要。
%
% 功能说明：
%   透传判读选项，保留 summaryTable 的拟合和识别字段，标注有效历元数
%   是否达到 9。每次评估使用独立的时间戳和随机后缀。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。sessionDir 为已有会话目录，
%         targetIds 为零基目标向量（默认 0:9），tipGateSearchBoundsM 为
%         递增二元向量（默认 [-0.85 -0.36] m），tipGateRangeOffsetM 默认
%         0 m，rcmcSearchRadiusBins 为可选板端半径 (bin)。hrrpFrameIds
%         和 frameEpochsSec 为按 CPI 升序的可选线缆帧号和 ISAR 历元 (s)。
%         noPlots 默认 false，evalFcn 默认为 @md_zt_eval_measured_session。
%
% 输出参数：
%   result - 标量 struct，含 options、逐目标 summary 结构数组及 csvPath、
%            jsonPath。加速度单位 m/s²，距离拟合 RMS 单位 m。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeTextScalar(cfg.sessionDir);
assert(isfolder(cfg.sessionDir),'bench:Session','会话目录不存在。');
if ~isfield(cfg,'targetIds'), cfg.targetIds = 0:9; end
if ~isfield(cfg,'tipGateSearchBoundsM'), cfg.tipGateSearchBoundsM = [-0.85 -0.36]; end
if ~isfield(cfg,'tipGateRangeOffsetM'), cfg.tipGateRangeOffsetM = 0; end
if ~isfield(cfg,'noPlots'), cfg.noPlots = false; end
if ~isfield(cfg,'evalFcn'), cfg.evalFcn = @md_zt_eval_measured_session; end
validateattributes(cfg.evalFcn,{'function_handle'},{'scalar'});
validateattributes(cfg.noPlots,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.tipGateSearchBoundsM,{'numeric'},{'vector','real','finite','numel',2,'increasing'});
validateattributes(cfg.tipGateRangeOffsetM,{'numeric'},{'scalar','real','finite'});
opts = struct('targetIds',checked_ids(cfg.targetIds), ...
    'tipGateSearchBoundsM',double(cfg.tipGateSearchBoundsM(:).'), ...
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
