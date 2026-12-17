function result = bench_eval_md_zt(cfg)
%BENCH_EVAL_MD_ZT 调用 MD_ZT 实测评估并保存每个目标的微动识别摘要。
%
% 功能说明：
%   单目录直接传入评估器。多个独立批次先按批内 CPI 选帧，匹配本振和
%   距速测量，再按物理历元联合评估。保存摘要、逐帧锥尖轨迹及可选图窗。
%
% 输入参数：
%   cfg - JSON 文件路径或标量 struct。单会话 sessionDir 为已有目录。
%         多会话 sessionDirs 为目录 string 数组或 cellstr，按输入次序合并。
%         batchFrameSelection 默认 'last'（每批最大完整 CPI），'all' 取全部。
%         首选 frameEpochsSec，否则按 epochStepSec 或 cyclicEpochStepSec
%         正步长从零生成历元 (s)。输出根目录依次取 sessionDir、outputDir
%         或首批同级的新目录。associationGateM 可选非负标量 (默认 500 m)。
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
%            jsonPath、pngPaths，有轨迹时含 tipCsvPath，可含 cyclicInfo。
%            多会话另含 mergedSessions、batchFrameSelection、mergedFrameCount
%            和逐批 sourceBatches，含原始编号、历元、LO / RV 回退标记及
%            实测 RV 行数。加速度单位 m/s²，距离拟合 RMS 单位 m。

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
    mustBeMember(selection,["last","all"]);
else
    mustBeTextScalar(cfg.sessionDir);
    assert(isfolder(cfg.sessionDir),'bench:Session','会话目录不存在。');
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
    assert(~isempty(epochs) || ~isempty(step),'bench:Epochs', ...
        '多会话评估请显式提供 frameEpochsSec 或 epochStepSec。');
    [source,batches] = merge_sessions(dirs,selection,epochs,step,opts);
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
end
if isfield(opts,'targetsJson'), result.targets = truth.targets; end
if isfield(evaluation,'cyclicInfo') && ~isempty(evaluation.cyclicInfo)
    info = evaluation.cyclicInfo;
    result.cyclicInfo = info;
    fprintf('Cyclic unwrap: applied=%d firstFrame=%d lastFrame=%d K=%d selectedCycle=%s\n', ...
        info.applied,info.firstFrameId,info.lastFrameId,info.cycleLength,mat2str(info.selectedCycleIndex));
end
assert(~isfile(result.csvPath) && ~isfile(result.jsonPath),'bench:Output','评估文件已存在。');
writetable(rows,result.csvPath,'Encoding','UTF-8');
hasTracks = isfield(evaluation,'perTarget') && ~isempty(evaluation.perTarget);
if hasTracks
    result.tipCsvPath = fullfile(folder,"tip_trajectories_"+suffix+".csv");
    assert(~isfile(result.tipCsvPath),'bench:Output','轨迹文件已存在。');
    writetable(tip_table(evaluation.perTarget),result.tipCsvPath,'Encoding','UTF-8');
end
result.pngPaths = strings(0,1);
if ~cfg.noPlots
    for k = 1:numel(figs)
        result.pngPaths(k,1) = stem+"_fig"+k+".png";
        assert(~isfile(result.pngPaths(k)),'bench:Output','图像文件已存在。');
        exportgraphics(figs(k),result.pngPaths(k),'Resolution',150);
    end
    if isempty(figs) && hasTracks
        result.pngPaths = stem+"_tip_tracks.png";
        plot_tip_tracks(evaluation.perTarget,result.pngPaths);
    end
end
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

function [session,batches] = merge_sessions(dirs,selection,epochs,step,opts)
%MERGE_SESSIONS 将独立采集的板端距离像按物理时钟拼接。
% 功能说明：先按文件头筛选完整帧并校验总数，仅解包选中的 I/Q。各批独立
%   匹配原始帧号，重编号后将每帧的 RV 观测放在 ISAR 首脉冲前一个 RV 段。
% 输入参数：dirs 为 B×1 string，selection 为 "last" 或 "all"，epochs 为
%   1×K 历元 (s) 或 []，step 为步长 (s) 或 []，opts 为评估选项标量结构。
% 输出参数：session 为 MD_ZT 内存会话，batches 为 B×1 逐批溯源结构数组。
selected = cell(size(dirs));
batches = repmat(struct('sessionDir',"",'binFiles',[],'sourceCpis',[],'mergedCpis',[], ...
    'epochSec',[],'hrrpFrameIds',[],'rvFrameIds',[],'loFallback',false, ...
    'rvFallback',false,'rvMeasurementCount',[]),size(dirs));
count = 0;
for b = 1:numel(dirs)
    files = dir(fullfile(dirs(b),'cpi_*.bin'));
    files = files(~[files.isdir]);
    [cpis,order] = sort(arrayfun(@read_bin,files));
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
    [loRows,batch] = match_manifest(batch,selection);
    csv = read_rv_csv(batch.sessionDir);
    batch.rvMeasurementCount = zeros(size(indices));
    for j = 1:numel(indices)
        k = indices(j);
        [cpi,frame] = read_bin(selected{b}(j));
        assert(cpi==batch.sourceCpis(j),'bench:Frames','选帧后 BIN 已发生变化。');
        frame.cpi = k-1;
        frame.epochSec = epochs(k);
        if ~isempty(loRows{j})
            row = loRows{j};
            names = string(fieldnames(row));
            fields = startsWith(names,"lo_") | ismember(names,["loStartSecPerPulse","loError","status"]);
            for name = names(fields).'
                frame.(name) = row.(name);
            end
        end
        frames{k} = frame;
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

function [cpi,frame] = read_bin(file)
%READ_BIN 检查完整 HRRP 文件，按需解包板端距离像。
% 功能说明：单输出只读小端头、描述符和补零，按文件大小检查载荷；
%   双输出再读取交织 int32 I/Q 和带符号 Q5 速度。
% 输入参数：file 为 dir 返回的标量文件结构。
% 输出参数：cpi 为 double 帧号（不完整时 NaN），frame 为含 32×1024×N
%   complex double、零基槽号、距离 (m) 和速度 (m/s) 的标量结构。
cpi = NaN;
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
if nargout<2, return; end
words = fread(fid,[2 bytes/8],'int32');
assert(numel(words)==bytes/4 && isempty(fread(fid,1,'*uint8')), ...
    'bench:BinSize','HRRP 载荷长度异常 %s。',path);
iq = permute(reshape(complex(words(1,:),words(2,:)),1024,32,n),[2 1 3]);
frame = struct('iq',iq,'targetId',double(d(1,:)),'rangeM',double(d(2,:))/32, ...
    'velocityMps',double(typecast(d(3,:),'int32'))/32);
end

function [loRows,batch] = match_manifest(batch,selection)
%MATCH_MANIFEST 由原始 CPI 关联本批 viewer、relay 和 RV 记录。
% 功能说明：优先按线缆号精确匹配。只在 last 缺少匹配时回退到末条有效
%   本振记录，避免把同一张步进表套用到 all 的多个 CPI。
% 输入参数：batch 为单批溯源结构，selection 为选帧模式标量 string。
% 输出参数：loRows 为 1×K 清单 cell，batch 补充原始线缆和 RV 帧号，缺失为 NaN。
wire = batch.hrrpFrameIds;
rvIds = nan(size(batch.sourceCpis));
if isempty(wire)
    wire = nan(size(rvIds));
    viewer = read_json_rows(fullfile(batch.sessionDir,'hrrp_frames.jsonl'));
    logged = cellfun(@(r) frame_id(r,"cpi"),viewer);
    [hit,pos] = ismember(batch.sourceCpis,logged);
    for j = reshape(find(hit),1,[])
        row = viewer{pos(j)};
        wire(j) = frame_id(row,["frame_id","frame"]);
        rvIds(j) = frame_id(row,"rv_frame_id");
    end
    % UDP 接收器没有 viewer 日志时，标准文件名仍可给出外层帧号。
    for j = reshape(find(isnan(wire)),1,[])
        ids = regexpi(char(batch.binFiles(j)), ...
            '^cpi_([0-9a-f]{8})_frame_([0-9a-f]{8})_\d+\.bin$','tokens','once');
        if ~isempty(ids) && hex2dec(ids{1})==batch.sourceCpis(j)
            wire(j) = hex2dec(ids{2});
        end
    end
end
manifest = read_json_rows(fullfile(batch.sessionDir,'frame_manifest.jsonl'));
dest = cellfun(@(r) frame_id(r,"hrrp_frame_id"),manifest);
[hit,pos] = ismember(wire,dest);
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

function rows = read_json_rows(path)
%READ_JSON_ROWS 读取可选的逐帧 JSONL 日志。
% 功能说明：跳过空行和未写完的日志记录，保留原顺序及异构字段。
% 输入参数：path 为标量文件路径。
% 输出参数：rows 为 N×1 标量结构 cell。
rows = cell(0,1);
if ~isfile(path), return; end
lines = strip(readlines(path,'Encoding','UTF-8'));
rows = cell(size(lines));
for k = 1:numel(lines)
    if lines(k)=="", continue; end
    try
        row = jsondecode(lines(k));
    catch err
        warning('bench:FrameLog','忽略 %s 第 %d 行，%s',path,k,err.message);
        continue
    end
    if isstruct(row) && isscalar(row), rows{k} = row; end
end
rows = rows(~cellfun(@isempty,rows));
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
if isfield(row,'status') && any(strcmpi(row.status,{'lo_error','send_error','no_next_epoch'})), return; end
for key = ["lo_error","loError"]
    if isfield(row,key) && ~isempty(row.(key)) && any(row.(key)~=0,'all'), return; end
end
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

function rows = tip_table(tracks)
%TIP_TABLE 将 MD_ZT 航迹展开为逐目标逐帧长表。
% 功能说明：每个目标独立展开，保留未提取出峰值的帧及目标级拟合状态。
% 输入参数：tracks 为非空 perTarget 结构数组。
% 输出参数：rows 为轨迹表，单位依次含 s、m、m/s、Hz、bin 和 m/s²。
parts = cell(numel(tracks),1);
for k = 1:numel(tracks)
    t = tracks(k);
    n = numel(t.tFrames);
    parts{k} = table(repmat(t.targetIndex,n,1),t.cpi(:),t.tFrames(:),t.rangeM(:), ...
        t.velocityMps(:),t.tracksHz(:),t.tipRangeBin(:),repmat(t.aHat,n,1), ...
        repmat(string(t.status),n,1),'VariableNames',{'targetIndex','cpi','epochSec', ...
        'rangeM','velocityMps','tipPeakHz','tipRangeBin','fittedAccelMps2','status'});
end
rows = vertcat(parts{:});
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
