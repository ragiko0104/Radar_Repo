function [gainMat, kinInfo] = rcs_eval_aspect_gain(target, radarState, evalTimeSec)
%RCS_EVAL_ASPECT_GAIN 计算斜距、径向速度、体轴视角及对应极化的复增益。
%
% 功能说明：
%   用刚体中心状态将体轴投影到目标指向雷达的方向，在角度轴上查询复增益。
%   scattererAligned 在距离像中分离锥尖，仅对该分支消除并恢复几何相位。
%   频点少于 8 个、频率未等间隔递增或几何信息无效时回退到 complexLinear。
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
elseif cfg.aspectInterpMethod == "scattererAligned" && can_align_scatterers(ds)
    gainMat = scatterer_aligned_gain(ds, tableGain, query);
else
    method = 'linear';
    if cfg.aspectInterpMethod == "nearest", method = 'nearest'; end
    gainMat = interp1(ds.phiDeg, tableGain.', query, method).';
end
kinInfo = struct('phiDeg', phiDeg, 'rangeM', rangeM, 'velocityMps', velocityMps);
end

function supported = can_align_scatterers(ds)
%CAN_ALIGN_SCATTERERS 检查距离像分离所需的频率轴和锥体尺寸。
% 功能说明：允许短表、非均匀频率表和缺少有效尺寸的目标沿用复数线性插值。
% 输入参数：ds - 1×1 struct，含 frequencyHz (Hz) 和可选 geometry (m)。
% 输出参数：supported - logical 标量，是否可进行锥尖几何相位对齐。
supported = false;
if numel(ds.frequencyHz) < 8 || ~isfield(ds, 'geometry') || ~isscalar(ds.geometry) || ...
        ~all(isfield(ds.geometry, {'lengthM','baseRadiusM'}))
    return
end
spacingHz = diff(ds.frequencyHz(:));
lengthM = ds.geometry.lengthM;
radiusM = ds.geometry.baseRadiusM;
supported = spacingHz(1) > 0 && all(spacingHz == spacingHz(1)) && ...
    isnumeric(lengthM) && isscalar(lengthM) && isreal(lengthM) && isfinite(lengthM) && lengthM > 0 && ...
    isnumeric(radiusM) && isscalar(radiusM) && isreal(radiusM) && isfinite(radiusM) && radiusM >= 0;
end

function gainMat = scatterer_aligned_gain(ds, tableGain, query)
%SCATTERER_ALIGNED_GAIN 分离锥尖和剩余散射，沿视角插值后相干合成。
%
% 功能说明：
%   用紧支集升余弦窗分离距离像，缓存对齐后的锥尖频响和未移相的剩余频响。
%
% 输入参数：
%   ds - 1×1 struct，含频率 (Hz)、视角 (°) 和以底面圆心为原点的几何参数 (m)。
%   tableGain - Nf×Na complex double，当前极化的原始复增益。
%   query - Nt 元 double 向量，已限幅的查询视角 (°)。
%
% 输出参数：
%   gainMat - Nf×Nt complex double，查询视角对应的复增益。

persistent cache
phi = ds.phiDeg(:);
f = ds.frequencyHz(:);
query = query(:);
lengthM = ds.geometry.lengthM;
radiusM = ds.geometry.baseRadiusM;
cMps = 3e8;
phaseRadPerM = 4*pi * (f / cMps);
% HIL 逐脉冲复用同一张表，但调用方也可直接修改任一极化的增益。
if isempty(cache) || ~isequal(cache.phi, phi) || ~isequal(cache.f, f) || ...
        ~isequal(cache.lengthM, lengthM) || ~isequal(cache.radiusM, radiusM) || ...
        ~isequal(cache.tableGain, tableGain)
    nFreq = numel(f);
    dfHz = f(2) - f(1);
    rUnambM = cMps / (2 * dfHz);
    rAxisM = (-floor(nFreq/2):ceil(nFreq/2)-1).' * (rUnambM / nFreq);
    h = fftshift(ifft(tableGain, [], 1), 1);
    rTipM = -lengthM * cosd(phi).';
    rBaseM = -radiusM * sind(phi).';
    % 两中心顺序反转或重合时整列保留在剩余分支，避免除以零。
    split = rTipM < rBaseM;
    wTip = zeros(size(h));
    if any(split)
        gapM = rBaseM(split) - rTipM(split);
        leftM = rTipM(split) + 0.25 * gapM;
        rightM = rTipM(split) + 0.75 * gapM;
        u = (rAxisM - leftM) ./ (rightM - leftM);
        wTip(:,split) = 0.5 * (1 + cos(pi * min(1, max(0, u))));
    end

    g1Aligned = fft(ifftshift(h .* wTip, 1), [], 1) .* exp(1i * phaseRadPerM * rTipM);
    g2 = fft(ifftshift(h .* (1 - wTip), 1), [], 1);
    % 按 interp1 所需的角度×频率布局缓存，避免逐脉冲转置整表。
    cache = struct('phi', phi, 'f', f, 'lengthM', lengthM, 'radiusM', radiusM, ...
        'tableGain', tableGain, 'g1Aligned', g1Aligned.', 'g2', g2.');
end

queryTipM = -lengthM * cosd(query).';
gainMat = interp1(phi, cache.g1Aligned, query, 'linear').' .* exp(-1i * phaseRadPerM * queryTipM) ...
    + interp1(phi, cache.g2, query, 'linear').';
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
