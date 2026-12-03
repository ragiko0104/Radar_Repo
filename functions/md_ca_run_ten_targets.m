function [result, scene] = md_ca_run_ten_targets(mdCfgOrScene, options)
%MD_CA_RUN_TEN_TARGETS 比较黄金目标全场回波在三种相位补偿下的多普勒宽度。
%
% 功能说明：
%   逐目标拟合测距记录，每帧审计实际使用的本振偏置。三个方案共享同一份
%   已对齐全场距离像；汇总各帧宽度的中位数，保留中间帧 CA 图像。
% 输入参数：
%   mdCfgOrScene - 可选，1×1 配置或场景 struct，默认 ten_targets 预设。
%   options      - 可选，1×1 struct，配置字段覆盖，默认无覆盖。
% 输出参数：
%   result       - 1×1 struct，含逐目标结果表、(帧数×目标数) 行 LO 审计表、
%                  逐目标图像 cell、nf×1 多普勒轴 (Hz) 和径向运动量 (SI)。
%   scene        - 1×1 struct，含本次使用的 golden 参数。

if nargin < 1 || isempty(mdCfgOrScene), mdCfgOrScene = "ten_targets"; end
if nargin < 2, options = struct(); end
scene = md_zt_build_scene(mdCfgOrScene, options);
assert(scene.task == "ten_targets", 'MD_ZT:TaskMismatch', '需要 ten_targets 场景。');
cfg = scene.cfg;
g = scene.golden;
t = scene.tFrames;
schemes = upper(string(cfg.ca.phaseCompensationModes));
isCa = schemes == "MODEL_CA";
frameOpts = scene.frameOpts;
frameOpts.computePhaseRef = false;
nTarget = numel(g.targetId);
images = cell(nTarget, 1);
loRows = cell(numel(t), nTarget);
for it = 1:nTarget
    r0 = g.rangeM(it);
    v0 = g.velocityMps(it);
    aTrue = g.accelerationMps2(it);
    bias = g.beatOffsetHz(it);
    recordOpts = scene.recordOpts;
    recordOpts.Seed = cfg.measurement.seedBase + it;
    rec = isar_cone_measurement_record(t, r0 + v0 * t + 0.5 * aTrue * t.^2, ...
        v0 + aTrue * t, recordOpts);
    aHat = isar_ca_record_acceleration(rec);
    fwhm = nan(numel(t), numel(schemes));
    peakHz = nan(size(t));
    for k = 1:numel(t)
        phasePrior = isar_cone_processing_prior(rec, k, aHat, bias, scene.waveform);
        echoPrior = phasePrior;
        echoPrior.accelerationMps2 = 0;
        loRows{k, it} = isar_ca_lo_audit(g.targetId(it), k, bias, echoPrior);
        tPulses = t(k) + scene.tLocal;
        [~, H, shifts, ~, ck, pk] = md_ca_synthesize_frame(scene.targets(it), ...
            scene.sensor, scene.waveform, echoPrior, phasePrior, tPulses, frameOpts);
        for j = 1:numel(schemes)
            pk.phaseCompensationMode = schemes(j);
            % 共享补偿器只在 MODEL_CA 时读取先验中的拟合加速度。
            total = isarpath_phase_compensate(H(:, :, 1), pk, ck, phasePrior, tPulses, shifts);
            img = radar.ISAR_imaging(total, scene.nPad, char(pk.windowType));
            [fwhm(k, j), peak] = tip_width(img, scene.fd);
            if isCa(j)
                peakHz(k) = peak;
                if k == round(numel(t) / 2), images{it} = img; end
            end
        end
    end
    first = loRows{1, it};
    stats(it) = struct('target', first.targetId, 'rangeM', r0, 'vRadial', v0, ...
        'aTrue', aTrue, 'aHat', aHat, 'aErr', aHat - aTrue, ...
        'fwhmCa', median(fwhm(:, isCa), 'omitnan'), ...
        'fwhmCv', median(fwhm(:, schemes == "MODEL_CV"), 'omitnan'), ...
        'fwhmProm', median(fwhm(:, schemes == "VARIANCE_UNIT"), 'omitnan'), ...
        'peakHz', median(peakHz, 'omitnan'), 'goldenBiasHz', first.goldenBiasHz, ...
        'usedBiasHz', first.usedBiasHz, 'loStartSec', first.loStartSec, ...
        'auditFrameIndex', first.frameIndex, 'auditEpochSec', first.epochSec, ...
        'auditRangeM', first.rangeM, 'recordSeed', rec.seed); %#ok<AGROW>
end
result = struct('task', scene.task, 'stats', stats, 'table', struct2table(stats), ...
    'loAudit', struct2table(vertcat(loRows{:})), 'images', {images}, 'fd', scene.fd, ...
    'ranges', g.rangeM, 'accR', g.accelerationMps2, 'velR', g.velocityMps, ...
    'durationSec', cfg.ca.durationSec, 'recordMode', cfg.measurement.recordMode, ...
    'sigmaR', cfg.measurement.rangeSigmaM, 'sigmaV', cfg.measurement.velocitySigmaMps, ...
    'goldenConfigPath', string(g.sourcePath), 'cfg', cfg);
end

function [widthHz, peakHz] = tip_width(img, fd)
amplitude = abs(img);
[~, peak] = max(amplitude(:));
[row, col] = ind2sub(size(amplitude), peak);
peakHz = fd(row);
% 多普勒轴周期延拓，使跨 Nyquist 边界的主瓣在两个交点之间连续。
mid = floor(numel(fd) / 2) + 1;
cut = circshift(amplitude(:, col), mid - row);
below = cut < cut(mid) / sqrt(2);
widthHz = NaN;
if any(below(1:mid)) && any(below(mid:end))
    widthHz = signal.resolution_find_3db_width_linear(cut, fd, mid);
end
end
