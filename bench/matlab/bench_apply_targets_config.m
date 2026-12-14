function [simCfg, targetSummary] = bench_apply_targets_config(simCfg, cfg)
%BENCH_APPLY_TARGETS_CONFIG 将台架目标真值转换为工程场景配置。
%
% 功能说明：
%   读取 targets 数组或顶层数组。径向分量优先，按默认静止雷达和
%   45 度运动方向反算场景参数。子集沿用工程的一基索引切片机制。
%
% 输入参数：
%   simCfg - 1×1 struct，rv_isar_default_config 返回的场景配置。
%   cfg - 可选 1×1 struct，默认保留全部目标。targetsJson 为 UTF-8 JSON 路径，
%         customTargets 为 N 元结构数组，targetIndices 为默认目标一基向量，
%         三者任选其一。N 为 1..10。各项含 R0_m (m)、v_radial_mps (m/s)
%         或 v_Mach，可选 a_radial_mps2 (m/s²) 或 a_g（默认零）及整数 id。
%
% 输出参数：
%   simCfg - 1×1 struct，自定义列表覆盖 N×1 的 R0 (m)、v_Mach 和 a_g。
%   targetSummary - 1×1 struct，含 targetCount 和按场景顺序排列的 N×1
%                   targets 结构数组，id 为真值标签，缺省从 0 顺序编号。

if nargin < 2 || isempty(cfg), cfg = struct(); end
validateattributes(simCfg,{'struct'},{'scalar'});
validateattributes(cfg,{'struct'},{'scalar'});
hasFile = isfield(cfg,'targetsJson') && ~isempty(cfg.targetsJson);
if hasFile
    mustBeTextScalar(cfg.targetsJson);
    hasFile = strlength(string(cfg.targetsJson)) > 0;
end
% 空数值 [] 表示未配置，显式传入零项结构数组则按非法目标数处理。
hasList = isfield(cfg,'customTargets') && (isstruct(cfg.customTargets) || ~isempty(cfg.customTargets));
hasIndices = isfield(cfg,'targetIndices') && ~isempty(cfg.targetIndices);
assert(hasFile + hasList + hasIndices <= 1,'bench:TargetSource', ...
    'targetsJson、customTargets 和 targetIndices 不能同时指定。');
vScale = simCfg.constants.Mach * cosd(45);
aScale = simCfg.constants.g * cosd(45);
validateattributes(vScale,{'numeric'},{'real','finite','scalar','positive'});
validateattributes(aScale,{'numeric'},{'real','finite','scalar','positive'});

if hasFile || hasList
    if hasFile
        text = fileread(cfg.targetsJson,'Encoding','UTF-8');
        if ~isempty(text) && text(1) == char(65279), text = text(2:end); end
        rows = jsondecode(text);
        if isstruct(rows) && isscalar(rows) && isfield(rows,'targets')
            rows = rows.targets;
        end
    else
        rows = cfg.customTargets;
    end
    n = numel(rows);
    assert(n >= 1 && n <= 10 && isvector(rows),'bench:TargetCount','目标数必须为 1..10。');
    % jsondecode 将字段不同的目标解为 cell，例如同一列表中混用两种单位。
    if isstruct(rows), rows = num2cell(rows); end
    assert(iscell(rows),'bench:Targets','目标须为结构数组。');
    ids = (0:n-1).';
    ranges = zeros(n,1);
    mach = zeros(n,1);
    gravity = zeros(n,1);
    for k = 1:n
        row = rows{k};
        validateattributes(row,{'struct'},{'scalar'});
        if isfield(row,'id') && ~isempty(row.id), ids(k) = scalar_field(row,'id'); end
        ranges(k) = scalar_field(row,'R0_m');
        if isfield(row,'v_radial_mps') && ~isempty(row.v_radial_mps)
            mach(k) = scalar_field(row,'v_radial_mps') / vScale;
        else
            mach(k) = scalar_field(row,'v_Mach');
        end
        if isfield(row,'a_radial_mps2') && ~isempty(row.a_radial_mps2)
            gravity(k) = scalar_field(row,'a_radial_mps2') / aScale;
        elseif isfield(row,'a_g') && ~isempty(row.a_g)
            gravity(k) = scalar_field(row,'a_g');
        end
    end
    validateattributes(ids,{'double'},{'integer','nonnegative','<',flintmax});
    assert(numel(unique(ids)) == n,'bench:DuplicateIds','目标 id 不能重复。');
    simCfg.targets.R0 = ranges;
    simCfg.targets.v_Mach = mach;
    simCfg.targets.a_g = gravity;
    simCfg.targets.targetIndices = [];
else
    idx = simCfg.targets.targetIndices;
    if hasIndices, idx = cfg.targetIndices; end
    if isempty(idx), idx = (1:numel(simCfg.targets.R0)).'; end
    n = numel(idx);
    assert(n >= 1 && n <= 10,'bench:TargetCount','目标数必须为 1..10。');
    validateattributes(idx,{'numeric'},{'real','vector','integer','>=',1,'<=',min(10,numel(simCfg.targets.R0))});
    idx = double(idx(:));
    assert(numel(unique(idx)) == numel(idx),'bench:TargetIndices','目标索引重复。');
    if hasIndices, simCfg.targets.targetIndices = idx; end
    ids = idx-1;
    ranges = simCfg.targets.R0(idx);
    mach = simCfg.targets.v_Mach(idx);
    gravity = simCfg.targets.a_g(idx);
end
assert(all(isfinite(ranges) & ranges >= 0),'bench:TargetRange','初距必须为非负有限值。');
validateattributes(mach*vScale,{'numeric'},{'real','finite','numel',n});
validateattributes(gravity*aScale,{'numeric'},{'real','finite','numel',n});
targets = struct('id',num2cell(ids),'R0_m',num2cell(ranges(:)), ...
    'v_radial_mps',num2cell(mach(:)*vScale),'a_radial_mps2',num2cell(gravity(:)*aScale), ...
    'v_Mach',num2cell(mach(:)),'a_g',num2cell(gravity(:)));
targetSummary = struct('targetCount',n,'targets',targets);
end

function value = scalar_field(row,name)
%SCALAR_FIELD 读取目标的有限实数参数。
% 功能说明：在数值赋值前校验字段存在性、类型及维度。
% 输入参数：row 为 1×1 目标结构体，name 为字段名字符向量。
% 输出参数：value 为 1×1 double，单位与输入字段一致。
assert(isfield(row,name),'bench:TargetField','目标缺少 %s。',name);
validateattributes(row.(name),{'numeric'},{'scalar','real','finite'},mfilename,name);
value = double(row.(name));
end
