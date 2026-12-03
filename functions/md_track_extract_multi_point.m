function result = md_track_extract_multi_point(options)
%MD_TRACK_EXTRACT_MULTI_POINT 提取四个独立散射点通道的慢时间峰值。
%
% 功能说明：
%   在每个 CPI 按各独立通道距离像能量最大值选门，对门内谱功率做对数抛物线插值。
% 输入参数：
%   options - 可选，标量 struct，Cases 为工况表，DurationSec 默认 5 s，FrameIndices 为帧编号。
%             NativeWorkers 默认 1，Verbose 默认 false。
% 输出参数：
%   result - 标量 struct，含 cases、逐 CPI 的 tracks（时刻 s、峰值 Hz、距离 m）、
%            波形与处理配置、半门宽 (bin) 及 P1…P4 通道顺序。

if nargin < 1 || isempty(options), options = struct(); end
validateattributes(options, {'struct'}, {'scalar'});
if isfield(options, 'Cases') && ~isempty(options.Cases)
    cases = options.Cases;
else
    fp = [1;1;3;3];
    alpha = [1;3;1;3];
    caseId = "G1_s1_p" + fp + "_a" + alpha;
    cases = table(caseId, ones(4,1), repmat("coneSpin",4,1), ones(4,1), fp, alpha, ...
        zeros(4,1), zeros(4,1), 'VariableNames', {'caseId','family','mode','spinFrequencyHz', ...
        'precessionFrequencyHz','precessionHalfAngleDeg','swingAmplitudeDeg','swingFrequencyHz'});
end
assert(istable(cases) && height(cases) > 0, 'MD_ZT:NoScenes', '需要非空的工况表。');
columns = {'caseId','mode','spinFrequencyHz','precessionFrequencyHz','precessionHalfAngleDeg', ...
    'swingFrequencyHz','swingAmplitudeDeg'};
scenes = table2struct(renamevars(cases(:,columns), columns, {'tag','mode','fs','fp','alpha','fw','A'}));
overrides = struct('target', struct('velocityMps',3400,'accelerationMps2',100), ...
    'waveform', struct('nativeWorkers', opt(options,'NativeWorkers',1)), 'ca', struct('scenes',scenes));
scene = md_zt_build_scene("ca_chain", overrides);
cfg = scene.waveform;
sensor = scene.sensor;
duration = opt(options,'DurationSec',5);
frames = opt(options,'FrameIndices',1:round(duration/.1));
validateattributes(duration, {'numeric'}, {'scalar','real','finite','positive'});
validateattributes(frames, {'numeric'}, {'vector','integer','positive','finite','nonempty'});
verbose = opt(options,'Verbose',false);
p = isarpath_settings(cfg);
p.rangeAlignmentMode = "FRACTIONAL";
p.phaseCompensationMode = "MODEL_CA";
nf = 64 * cfg.Na;
fd = (-nf / 2:nf / 2 - 1)' / (cfg.Ta * nf);
rx = (-512:511) * p.rangeBinSpacingM ...
    + p.cropCenterOffsetBinsEffective * p.rangeBinSpacingM;
gateHalfWidthBins = 3;
% Library channel order: 1 coherent sum of four, 2 isolated tip, 3:5 tails.
channels = [2, 3, 4, 5];

timer = tic;
tracks = table();
for ci = 1:height(cases)
    q = cases(ci, :);
    target = scene.targets(ci);
    local = table();
    for fi = 1:numel(frames)
        frame = frames(fi);
        epoch = (frame - 1) * .1;
        t = epoch + (0:cfg.Na - 1)' * cfg.Ta;
        prior = struct('epochSec', epoch, ...
            'rangeM', 10050 + 3400 * epoch + 50 * epoch^2, ...
            'velocityMps', 3400 + 100 * epoch, 'accelerationMps2', 100, ...
            'beatOffsetHz', 20e6);
        prior.loStartSec = 2 * prior.rangeM / 3e8 - 20e6 / cfg.kr;
        cfg.T = ceil((prior.loStartSec + cfg.Tr + 16e-6) * cfg.fs / 32000) ...
            * 32000 / cfg.fs;
        [H, ~, audit] = isarpath_synthesize_profiles(target, sensor, cfg, prior, t, p);
        assert(audit.maximumRawBeatHz < 100e6 && audit.coherentSumError < 1e-11);
        [~, shifts] = isarpath_align_profiles(H(:, :, 1), p);
        H = isarpath_align_profiles(H, p, shifts);
        ref = isarpath_prior_phase(cfg, prior, t, p, shifts, "MODEL_CA");
        H = H .* ref.phaseCorrection;
        peakHz = zeros(1, 4);
        gateM = zeros(1, 4);
        mainInGate = zeros(1, 4);
        for k = 1:4
            profile = sum(abs(H(:, :, channels(k))) .^ 2, 1);
            [~, centreBin] = max(profile);
            gate = centreBin + (-gateHalfWidthBins:gateHalfWidthBins);
            gate = gate(gate >= 1 & gate <= size(H, 2));
            spectrum = fftshift(fft(H(:, gate, channels(k)), nf, 1), 1) / cfg.Na;
            peakHz(k) = peak_frequency(sum(abs(spectrum) .^ 2, 2), fd);
            gateM(k) = rx(centreBin);
            mainInGate(k) = any(gate == centreBin);
        end
        receiveMid = mean(t) + 2 * prior.rangeM / 3e8 + cfg.Tr / 2;
        local = [local; table(q.caseId, frame, epoch, receiveMid, ...
            peakHz(1), peakHz(2), peakHz(3), peakHz(4), ...
            gateM(1), gateM(2), gateM(3), gateM(4), ...
            all(mainInGate), audit.maximumRawBeatHz, audit.coherentSumError, ...
            'VariableNames', {'caseId', 'frameIndex', 'epochSec', ...
            'receiveMidpointSec', 'peakP1Hz', 'peakP2Hz', 'peakP3Hz', 'peakP4Hz', ...
            'gateP1M', 'gateP2M', 'gateP3M', 'gateP4M', 'allPointsGated', ...
            'maximumRawBeatHz', 'coherentSumError'})]; %#ok<AGROW>
        if verbose
            fprintf('%s | %d/%d | P1 %8.3f P2 %8.3f P3 %8.3f P4 %8.3f Hz | %.1f s\n', ...
                q.caseId, fi, numel(frames), peakHz, toc(timer));
        end
    end
    tracks = [tracks; local]; %#ok<AGROW>
end
result = struct('task',"multi_point_tracks",'cases',cases,'tracks',tracks, ...
    'configuration',cfg,'processing',p,'gateHalfWidthBins',gateHalfWidthBins,'channelOrder',channels);
end

function hz = peak_frequency(power, f)
[~, i] = max(power);
offset = 0;
if i > 1 && i < numel(power)
    y = log(max(power(i + (-1:1)), realmin));
    if y(1) - 2*y(2) + y(3) < 0
        % Reverse both axes so Peak_fit sums the curvature in the legacy order.
        offset = signal.Peak_fit([1 0 -1], y(3:-1:1));
    end
end
hz = f(i) + offset * (f(2) - f(1));
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
