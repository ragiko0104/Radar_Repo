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
%         microMotion 为可选标量结构体，覆盖模式、频率 (Hz)、角度 (度)
%         或 omegaBody_B (rad/s)，未指定的字段继承全局值。
%
% 输出参数：
%   simCfg - 1×1 struct，自定义列表覆盖 N×1 的 R0 (m)、v_Mach 和 a_g。
%            仅有微动覆盖时写入 isar.perTargetMicroMotion (N×1 cell)。
%   targetSummary - 1×1 struct，含 targetCount 和按场景顺序排列的 N×1
%                   targets 结构数组，id 为真值标签，缺省从 0 顺序编号。
%                   有微动覆盖时每项均含 microMotion，缺省为 struct()。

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

overrides = {};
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
    overrides = repmat({struct()},n,1);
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
        % MATLAB 结构数组只给部分元素赋值时，其余元素自动填入 []。
        if isfield(row,'microMotion') && ~(isnumeric(row.microMotion) && isempty(row.microMotion))
            overrides{k} = normalize_micro_motion(row.microMotion,simCfg.isar,k);
        end
    end
    validateattributes(ids,{'double'},{'integer','nonnegative','<',flintmax});
    assert(numel(unique(ids)) == n,'bench:DuplicateIds','目标 id 不能重复。');
    simCfg.targets.R0 = ranges;
    simCfg.targets.v_Mach = mach;
    simCfg.targets.a_g = gravity;
    simCfg.targets.targetIndices = [];
    if isfield(simCfg,'isar') && isfield(simCfg.isar,'perTargetMicroMotion')
        simCfg.isar = rmfield(simCfg.isar,'perTargetMicroMotion');
    end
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
if any(cellfun(@(item) ~isempty(fieldnames(item)),overrides))
    % 统一外层字段，避免 JSON 往返后异构 targets 被解码为 cell。
    simCfg.isar.perTargetMicroMotion = overrides;
    [targets.microMotion] = overrides{:};
end
targetSummary = struct('targetCount',n,'targets',targets);
end

function motion = normalize_micro_motion(motion,base,k)
%NORMALIZE_MICRO_MOTION 校验单个目标的微动覆盖。
% 功能说明：只保存显式字段，摆角上下限按合并后的值检查。
% 输入参数：motion 为待校验值，base 为全局 ISAR 配置，k 为一基序号。
% 输出参数：motion 为标量结构体，频率单位 Hz，角度单位度，角速度单位 rad/s。
id = 'bench:TargetMicroMotion';
assert(isstruct(motion) && isscalar(motion),id,'目标 %d 的 microMotion 必须为标量结构体。',k);
for name = string(fieldnames(motion)).'
    value = motion.(name);
    switch name
        case "bodyRotationMode"
            modes = ["spin","coneSpin","swingSpin","coneSwingSpin","constantBodyRate"];
            assert(((ischar(value) && isrow(value)) || (isstring(value) && isscalar(value))) && ...
                ismember(string(value),modes),id,'目标 %d 的 bodyRotationMode 须为 %s。',k,strjoin(modes,', '));
            motion.(name) = char(value);
        case "omegaBody_B"
            assert(isnumeric(value) && isreal(value) && isvector(value) && numel(value)==3 && ...
                all(isfinite(value)),id,'目标 %d 的 omegaBody_B 须为 3 元有限实向量 (rad/s)。',k);
            motion.(name) = double(value(:).');
        case {"spinFrequencyHz","precessionFrequencyHz","swingFrequencyHz", ...
                "precessionHalfAngleDeg","swingAngleMinDeg","swingAngleMaxDeg"}
            assert(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value), ...
                id,'目标 %d 的 %s 须为有限实数标量。',k,name);
            value = double(value);
            if endsWith(name,"Hz")
                assert(value>=0,id,'目标 %d 的 %s 须非负。',k,name);
            elseif name=="precessionHalfAngleDeg"
                assert(value>=0 && value<90,id,'目标 %d 的 %s 须在 [0,90) 度内。',k,name);
            else
                assert(abs(value)<90,id,'目标 %d 的 %s 须在 (-90,90) 度内。',k,name);
                base.(name) = value;
            end
            motion.(name) = value;
        otherwise
            error(id,'目标 %d 的 microMotion 含未知字段 %s。',k,name);
    end
end
if isfield(motion,'swingAngleMinDeg') || isfield(motion,'swingAngleMaxDeg')
    assert(base.swingAngleMinDeg<=base.swingAngleMaxDeg,id, ...
        '目标 %d 的 swingAngleMinDeg 不得大于 swingAngleMaxDeg。',k);
end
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
