function [gainMat, kinInfo] = rcs_eval_aspect_gain(target, radarState, evalTimeSec)
%RCS_EVAL_ASPECT_GAIN 计算斜距、径向速度、体轴视角及对应极化的复增益。
%
% 功能说明：
%   用刚体中心状态将体轴投影到目标指向雷达的方向，在角度轴上查询复增益。
%   clamp 仅限幅查表角度，诊断始终保留实际几何角度。
%
% 输入参数：
%   target - 1×1 struct，rcs_build_target 构造的目标，可含 ISAR 微动。
%   radarState - 1×1 struct，position_I (m)、velocity_I (m/s) 支持常量或时间句柄。
%   evalTimeSec - Nt 元有限实数向量，绝对时间 (s)。
%
% 输出参数：
%   gainMat - Nfreq×Nt complex double，各时刻所选极化的复散射系数。
%   kinInfo - 1×1 struct，rangeM (m)、velocityMps (m/s)、phiDeg (°) 均为 Nt×1。

validateattributes(evalTimeSec, {'numeric'}, {'vector','real','finite','nonempty'});
t = double(evalTimeSec(:));
cfg = target.metadata.rcs;
ds = cfg.dataset;
% 多时刻的公共库中心快路径只返回平动量；逐时刻取姿态也适用于微动回调。
phiDeg = zeros(size(t));
rangeM = zeros(size(t));
velocityMps = zeros(size(t));
pos = radar_vectors(radarState.position_I, t);
vel = radar_vectors(radarState.velocity_I, t);
for k = 1:numel(t)
    state = target.centerStateFcn(target, radarState, t(k));
    r = state.position_I - pos(k,:);
    rangeM(k) = norm(r);
    assert(rangeM(k) > 0, 'RV_ISAR_Path:UndefinedRcsLos', '雷达与目标重合，视角未定义。');
    los = r ./ rangeM(k);
    velocityMps(k) = dot(state.velocity_I - vel(k,:), los);
    axisI = state.C_IB * cfg.coneAxisBody(:);
    phiDeg(k) = acosd(max(-1, min(1, -los * axisI)));
end
lo = ds.phiDeg(1);
hi = ds.phiDeg(end);
tol = 16 * eps(max([180, abs(lo), abs(hi)]));
if cfg.outOfRangePolicy == "error" && any(phiDeg < lo-tol | phiDeg > hi+tol)
    error('RV_ISAR_Path:RcsAspectOutOfRange', '实际视角 [%g, %g]° 超出表范围 [%g, %g]°。', ...
        min(phiDeg), max(phiDeg), lo, hi);
end
query = max(lo, min(hi, phiDeg));
tableGain = ds.gainTheta;
if cfg.polarization == "phi", tableGain = ds.gainPhi; end
if lo == hi
    gainMat = repmat(tableGain, 1, numel(t));
else
    method = 'linear';
    if cfg.aspectInterpMethod == "nearest", method = 'nearest'; end
    gainMat = interp1(ds.phiDeg, tableGain.', query, method).';
end
kinInfo = struct('phiDeg', phiDeg, 'rangeM', rangeM, 'velocityMps', velocityMps);
end

function value = radar_vectors(raw, t)
if isa(raw, 'function_handle'), raw = raw(t); end
validateattributes(raw, {'numeric'}, {'real','finite','nonempty'});
if isvector(raw) && numel(raw) == 3
    value = repmat(reshape(double(raw), 1, 3), numel(t), 1);
else
    validateattributes(raw, {'numeric'}, {'size',[numel(t),3]});
    value = double(raw);
end
end
