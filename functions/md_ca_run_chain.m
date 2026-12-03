function [result, scene] = md_ca_run_chain(mdCfgOrScene, options)
%MD_CA_RUN_CHAIN 从全场距离门提取多普勒轨迹并盲识别微动模式。
%
% 功能说明：
%   由独立测距记录拟合加速度。门中心和峰值插值均取自全场通道，
%   锥尖与相干总场的能量比仅作为诊断输出。
% 输入参数：
%   mdCfgOrScene - 可选，1×1 配置或场景 struct，默认 ca_chain 预设。
%   options      - 可选，1×1 struct，配置字段覆盖，默认无覆盖。
% 输出参数：
%   result       - 1×1 struct，含汇总表、工况、各场景识别结果、逐帧轨迹
%                  tracks (帧×工况，Hz) 和诊断比 tipRatios (同维度，无量纲)。
%   scene        - 1×1 struct，本次计算使用的场景。

if nargin < 1 || isempty(mdCfgOrScene), mdCfgOrScene = "ca_chain"; end
if nargin < 2, options = struct(); end
scene = md_zt_build_scene(mdCfgOrScene, options);
assert(scene.task == "ca_chain", 'MD_ZT:TaskMismatch', '需要 ca_chain 场景。');
cfg = scene.cfg;
t = scene.tFrames;
assert(numel(t) >= 9, 'RadarProject:TipMode:InsufficientSamples', ...
    'The four-model ladder needs at least 9 samples; received %d.', numel(t));
measurement = cfg.measurement;
body = cfg.target;
scenes = scene.scenes;
fd = scene.fd;
half = cfg.ca.gateHalfWidthBins;
tracks = zeros(numel(t), numel(scenes));
tipRatios = nan(size(tracks));
hasIsolatedTipChannel = true;
for s = 1:numel(scenes)
    q = scenes(s);
    target = scene.targets(s);
    isRcs = isfield(target,'metadata') && isfield(target.metadata,'rcs') && ...
        isfield(target.metadata.rcs,'enabled') && target.metadata.rcs.enabled;
    hasIsolatedTipChannel = hasIsolatedTipChannel && ~isRcs;
    rMicro = 0;
    if measurement.rangeModel == "tip"
        if isRcs
            leverM = cfg.identification.tipLeverM;
            rcs = target.metadata.rcs;
            if isfield(rcs,'dataset') && isfield(rcs.dataset,'geometry') && ...
                    all(isfield(rcs.dataset.geometry, {'lengthM','noseRadiusM'}))
                geometry = rcs.dataset.geometry;
                leverM = geometry.lengthM - geometry.noseRadiusM;
            end
            tip = [0, -leverM, 0];
        else
            tip = target.payload.positionTemplate_B(1, :);
        end
        rMicro = isar_cone_point_kinematics(t, tip, ...
            [0, q.fp, q.alpha, q.A, max(q.fw, 1e-6), 0, 0, 0], cfg.identification);
    end
    Rtrue = body.range0M + body.velocityMps * t + 0.5 * body.accelerationMps2 * t.^2 + rMicro;
    Vtrue = body.velocityMps + body.accelerationMps2 * t;
    recordOpts = scene.recordOpts;
    recordOpts.Seed = measurement.seedBase + s;
    rec = isar_cone_measurement_record(t, Rtrue, Vtrue, recordOpts);
    aHat = isar_ca_record_acceleration(rec);
    yTrack = zeros(size(t));
    tipRatio = nan(size(t));
    for k = 1:numel(t)
        prior = isar_cone_processing_prior(rec, k, aHat, cfg.ca.beatOffsetHz, scene.waveform);
        [~, H, ~, ref, ~, pk] = md_ca_synthesize_frame(target, scene.sensor, ...
            scene.waveform, prior, prior, t(k) + scene.tLocal, scene.frameOpts);
        total = isarpath_phase_compensate(H(:, :, 1), pk, ref);
        [~, b] = max(sum(abs(total).^2, 1));
        gate = max(1, b - half):min(size(total, 2), b + half);
        spectrum = fftshift(fft(total(:, gate), scene.nf, 1), 1) / scene.waveform.Na;
        power = sum(abs(spectrum).^2, 2);
        [~, i0] = max(power);
        yTrack(k) = fd(i0);
        if i0 > 1 && i0 < scene.nf
            % 降序取点，使 Peak_fit 的曲率求和顺序与旧入口相同。
            bins = i0 + [1 0 -1];
            logPower = log(max(power(bins), realmin));
            if logPower(3) - 2 * logPower(2) + logPower(1) < 0
                yTrack(k) = signal.Peak_fit(fd(bins), logPower);
            end
        end
        tipRatio(k) = isar_tip_to_coherent_ratio(H, gate);
    end
    if isRcs
        peaks = table(t,yTrack,'VariableNames',{'slowTimeSec','extractedTipPeakHz'});
        id = md_identify_tip_mode_batch(peaks,struct('Cfg',cfg.identification,'DopplerBinHz',fd(2)-fd(1)));
    else
        id = isar_identify_tip_mode(t, yTrack, cfg.identification);
    end
    theta = id.selected.theta;
    tracks(:, s) = yTrack;
    tipRatios(:, s) = tipRatio;
    identifications(s) = id; %#ok<AGROW>
    rows(s) = struct('scene', q.tag, 'aHat', aHat, 'mode', id.mode, ...
        'fp', theta(1), 'alpha', theta(2), 'A', theta(3), 'fw', theta(4), ...
        'rmsHz', id.selected.rmsHz, 'tipToCoherentRatio', median(tipRatio, 'omitnan'), ...
        'fpTrue', q.fp, 'recordSeed', rec.seed); %#ok<AGROW>
end
result = struct('task', scene.task, 'rows', rows, 'table', struct2table(rows), ...
    'scenes', scenes, 'tracks', tracks, 'identifications', identifications, ...
    'tipRatios', tipRatios, 'hasIsolatedTipChannel', hasIsolatedTipChannel, ...
    'durationSec', cfg.ca.durationSec, ...
    'rangeModel', measurement.rangeModel, 'recordMode', measurement.recordMode, ...
    'beatOffsetHz', cfg.ca.beatOffsetHz, 'sigmaR', measurement.rangeSigmaM, ...
    'sigmaV', measurement.velocitySigmaMps, 'cfg', cfg);
end
