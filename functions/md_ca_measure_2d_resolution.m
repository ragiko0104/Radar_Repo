function [result, scene] = md_ca_measure_2d_resolution(mdCfgOrScene, options)
%MD_CA_MEASURE_2D_RESOLUTION 测量中间帧锥尖二维点响应的半功率宽度。
%
% 功能说明：
%   各工况共用同一份测量记录。逐帧用常速先验放置回波窗，用拟合加速度
%   构建 CA 相位参考；在中间帧取穿过二维峰值的两个幅度剖面。
% 输入参数：
%   mdCfgOrScene - 可选，1×1 配置或场景 struct，默认 resolution_2d 预设。
%   options      - 可选，1×1 struct，按配置层字段递归覆盖，默认无覆盖。
% 输出参数：
%   result       - 1×1 struct，含各工况结果表、理论限值与切片数组 cuts；
%                  rangeFwhm、dr 以 m 计，dopFwhm、fd 以 Hz 计。
%   scene        - 1×1 struct，用于本次计算的场景。

if nargin < 1 || isempty(mdCfgOrScene), mdCfgOrScene = "resolution_2d"; end
if nargin < 2, options = struct(); end
scene = md_zt_build_scene(mdCfgOrScene, options);
assert(scene.task == "resolution_2d", 'MD_ZT:TaskMismatch', '需要 resolution_2d 场景。');
cfg = scene.cfg;
t = scene.tFrames;
kMid = round(numel(t) / 2);
body = cfg.target;
recordOpts = scene.recordOpts;
recordOpts.Seed = cfg.measurement.seedBase;
rec = isar_cone_measurement_record(t, ...
    body.range0M + body.velocityMps * t + 0.5 * body.accelerationMps2 * t.^2, ...
    body.velocityMps + body.accelerationMps2 * t, recordOpts);
aHat = isar_ca_record_acceleration(rec);
fd = scene.fd;
for s = 1:numel(scene.scenes)
    q = scene.scenes(s);
    applied = scene.applied(s);
    ideal = strcmp(q.tag, 'ideal');
    if ideal
        assert(all([applied.spinFrequencyHz, applied.precessionFrequencyHz, ...
            applied.precessionHalfAngleDeg, applied.swingFrequencyHz, ...
            applied.swingAngleMinDeg, applied.swingAngleMaxDeg] == 0), ...
            'The ideal control must have translation only.');
    end
    for k = 1:numel(t)
        phasePrior = isar_cone_processing_prior(rec, k, aHat, cfg.ca.beatOffsetHz, scene.waveform);
        echoPrior = phasePrior;
        echoPrior.accelerationMps2 = 0;
        [H, alignedH, ~, ref, ~, pk] = md_ca_synthesize_frame(scene.targets(s), ...
            scene.sensor, scene.waveform, echoPrior, phasePrior, scene.tLocal + t(k), scene.frameOpts);
        if ideal
            point = H(:, :, 2);
            assert(any(point(:) ~= 0) && ...
                norm(H(:, :, 1) - point, 'fro') <= 1e-10 * norm(point, 'fro'), ...
                'The ideal control must have exactly one reflecting channel.');
        end
        if k == kMid
            [~, correction] = isarpath_phase_compensate(alignedH(:, :, 1), pk, ref);
            midImg = radar.ISAR_imaging(alignedH(:, :, 2) .* correction, scene.nPad, char(pk.windowType));
            dr = pk.rangeBinSpacingM;
        end
    end
    amplitude = abs(midImg);
    [~, peak] = max(amplitude(:));
    [r0, c0] = ind2sub(size(amplitude), peak);
    rangeCut = amplitude(r0, :);
    dopCut = amplitude(:, c0);
    rangeFwhm = cut_width(rangeCut, ((1:numel(rangeCut)) - c0) * dr, c0);
    dopFwhm = cut_width(dopCut, fd, r0);
    cuts(s) = struct('sceneTag', string(q.tag), 'midImg', midImg, ...
        'rangeCut', rangeCut, 'dopCut', dopCut, 'r0', r0, 'c0', c0, ...
        'dr', dr, 'fd', fd, 'rangeFwhm', rangeFwhm, 'dopFwhm', dopFwhm); %#ok<AGROW>
    rows(s) = struct('scene', q.tag, 'rangeFwhmCm', rangeFwhm * 100, ...
        'dopFwhmHz', dopFwhm, 'rangeRatio', rangeFwhm / scene.rangeLimitM, ...
        'dopRatio', dopFwhm / scene.dopLimitHz, 'peakFd', fd(r0), 'drCm', dr * 100, ...
        'recordSeed', rec.seed, 'spinHz', applied.spinFrequencyHz, ...
        'precessionHz', applied.precessionFrequencyHz, 'halfAngleDeg', applied.precessionHalfAngleDeg, ...
        'swingHz', applied.swingFrequencyHz, 'swingDeg', q.A); %#ok<AGROW>
end
result = struct('task', scene.task, 'rows', rows, 'table', struct2table(rows), ...
    'cuts', cuts, 'rangeLimitM', scene.rangeLimitM, 'dopLimitHz', scene.dopLimitHz, 'cfg', cfg);
end

function width = cut_width(cut, axisValues, peak)
% 旧实验要求两侧均有实测交点；公共算子在缺一侧时会以轴端点截断。
below = cut < cut(peak) / sqrt(2);
width = NaN;
if any(below(1:peak)) && any(below(peak:end))
    width = signal.resolution_find_3db_width_linear(cut, axisValues, peak);
end
end
