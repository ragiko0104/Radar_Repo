function out = isar_fit_spin_from_tail_points(tTrack, Y, bodyPoints, pBase, cfg, nuisance, fsCap)
%ISAR_FIT_SPIN_FROM_TAIL_POINTS 拟合四条慢时间轨迹的自旋频率并检验无自旋假设。
%
% 功能说明：
%   粗扫频率和初相，再联合精修频率、相位与半锥角；各点独立消去偏置和漂移。
% 输入参数：
%   tTrack - N×1 double，CPI 接收中点 (s)。Y - N×K double，各点峰值 (Hz)。
%   bodyPoints - K×3 double，散射点体坐标 (m)。
%   pBase - 1×8 double，[fs fp alpha A fw psiP psiW psiS]，频率 Hz、角度 °、相位 rad。
%   cfg - 标量 struct，isar_tip_motion_cfg 配置。
%   nuisance - 1×2 或 K×2 double，偏置 (Hz) 和漂移 (Hz/s)。fsCap - 搜索上限 (Hz)。
% 输出参数：
%   out - 标量 struct，含估计值、粗扫曲线、两种假设的 RSS、残差自由度和 F 判决。

validateattributes(tTrack, {'double'}, {'column','finite','nonempty'});
validateattributes(bodyPoints, {'double'}, {'2d','ncols',3,'finite','nonempty'});
validateattributes(Y, {'double'}, {'size',[numel(tTrack) size(bodyPoints,1)],'finite','real'});
validateattributes(pBase, {'double'}, {'vector','numel',8,'finite'});
validateattributes(fsCap, {'numeric'}, {'scalar','finite','real','nonnegative'});
assert(numel(Y) > 4 + 2 * size(Y,2), 'MD_ZT:SpinSamples', '拟合需要正的残差自由度。');
fsUpper = fsCap;
fsGrid = (0:0.05:fsUpper)';
psiGrid = (0:pi / 6:2 * pi - pi / 6)';
rssGrid = zeros(numel(fsGrid), 1);
bestRss = inf;
bestV = [0, 0, pBase(3), pBase(6)];
for i = 1:numel(fsGrid)
    rowBest = inf;
    for j = 1:numel(psiGrid)
        p = pBase;
        p(1) = fsGrid(i);
        p(8) = psiGrid(j);
        YH = isar_predict_cone_peaks(tTrack, bodyPoints, p, cfg, nuisance);
        r = Y - YH;
        r = r - mean(r, 1);   % insensitive to per-point Doppler offsets
        v = sum(r(:) .^ 2);
        if v < rowBest
            rowBest = v;
        end
        if v < bestRss
            bestRss = v;
            bestV = [fsGrid(i), psiGrid(j), pBase(3), pBase(6)];
        end
    end
    rssGrid(i) = sqrt(rowBest / numel(Y));
end
% joint refinement from the best grid point and from the tip-only solution
lb = [0, -pi, max(pBase(3) - 3, 0), -pi];
ub = [fsUpper, pi, pBase(3) + 3, pi];
obj = @(v) rss_at(v, tTrack, Y, bodyPoints, pBase, cfg, fsCap);
opt2 = optimset('MaxFunEvals', 1400, 'MaxIter', 1400, 'TolFun', 1e-12, ...
    'TolX', 1e-10, 'Display', 'off');
starts = [bestV; pBase(1), pBase(8), pBase(3), pBase(6)];
fAll = zeros(size(starts, 1), 1);
vAll = zeros(size(starts));
for s = 1:size(starts, 1)
    v = fminsearch(obj, starts(s, :), opt2);
    v = min(max(v, lb), ub);
    vAll(s, :) = v;
    fAll(s) = obj(v);
end
[~, ib] = min(fAll);
v = vAll(ib, :);
rssSpin = fAll(ib);
% nested no-spin hypothesis: fs pinned to zero, everything else refitted
obj0 = @(w) rss_at([0, w(1), w(2), w(3)], tTrack, Y, bodyPoints, pBase, cfg, fsCap);
w0 = fminsearch(obj0, [v(2), v(3), v(4)], opt2);
w0 = min(max(w0, lb(2:4)), ub(2:4));
rssNoSpin = obj0(w0);
n = numel(Y);
% Four nonlinear parameters and two profiled coefficients per track.
residualDf = n - (4 + 2 * size(Y, 2));
Fstat = (rssNoSpin - rssSpin) / max(rssSpin / residualDf, realmin);
out = struct('fs', v(1), 'psiS', v(2), 'alpha', v(3), 'psiP', v(4), 'fsCap', fsCap, ...
    'rssGrid', rssGrid, 'fsGrid', fsGrid, 'rssSpin', rssSpin, ...
    'rssNoSpin', rssNoSpin, 'F', Fstat, 'residualDf', residualDf, ...
    'detected', Fstat > cfg.parsimonyF && v(1) > 0.2 ...
        && sqrt(rssSpin / n) < cfg.spinFitRmsMaxHz);
end

function f = rss_at(v, tTrack, Y, bodyPoints, pBase, cfg, fsCap)
% Profiled objective: the per-point Doppler offset and drift are nuisance
% terms, fitted by least squares after unwrapping each point to the branch
% nearest the model prediction. The residual RVP/range-coupling bias scales
% with a scatterer's own range offset, so the three base points do not share
% the tip's bias: the real tracks differ from the tip by 8-13 Hz.
p = pBase;
p(1) = min(max(v(1), 0), fsCap);
p(8) = min(max(v(2), -pi), pi);
p(3) = min(max(v(3), 0), 25);
p(6) = min(max(v(4), -pi), pi);
M = isar_predict_cone_peaks(tTrack, bodyPoints, p, cfg, [0 0]);
A2 = [ones(numel(tTrack), 1), tTrack - mean(tTrack)];
total = 0;
for k = 1:size(M, 2)
    d = Y(:, k) - M(:, k);
    d = isar_fold_doppler(d, cfg.prfHz);
    ab = A2 \ d;
    r = d - A2 * ab;
    total = total + r' * r;
end
f = total;
end
