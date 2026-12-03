function result = md_identify_spin_batch(inputSource, options)
%MD_IDENTIFY_SPIN_BATCH 批量识别四散射点轨迹的自旋。
%
% 功能说明：
%   先对锥尖做盲模式选择，再联合拟合四条轨迹。合成观测在独立的可恢复随机数现场生成。
% 输入参数：
%   inputSource - 可选，标量 struct（cases、tracks 表）、轨迹 CSV 路径、合成工况表或 []。
%   options - 可选，标量 struct。Cases 为合成工况表或实测 caseId 子集，TrackFile 为 CSV。
%             NoiseHz 为合成噪声标准差 (Hz，默认 0.10)，NoiseSeed 默认 20261021。
%             单独传 options 等同于传入 [] 和 options。
% 输出参数：
%   result - 标量 struct，含逐场景 table、扫描曲线 scans、轨迹 tracks、体坐标 bodyPoints (m)。

if nargin < 1, inputSource = []; end
if nargin < 2 || isempty(options)
    options = struct();
    if isstruct(inputSource) && ~isfield(inputSource, 'tracks')
        options = inputSource;
        inputSource = [];
    end
end
validateattributes(options, {'struct'}, {'scalar'});
if istable(inputSource)
    options.Cases = inputSource;
    inputSource = [];
elseif isempty(inputSource)
    inputSource = opt(options, 'TrackFile', []);
end
cfg = isar_tip_motion_cfg();
P = isar_cone_body_points();
noiseHz = opt(options, 'NoiseHz', 0.10);
validateattributes(noiseHz, {'numeric'}, {'scalar','real','finite','nonnegative'});
useReal = ~isempty(inputSource);
if useReal
    if isstruct(inputSource)
        cases = inputSource.cases;
        realTracks = inputSource.tracks;
    else
        trackFile = char(inputSource);
        realTracks = readtable(trackFile, 'TextType', 'string');
        cases = readtable(fullfile(fileparts(trackFile), 'multi_point_cases.csv'), 'TextType', 'string');
    end
    if isfield(options, 'Cases') && ~isempty(options.Cases)
        wanted = options.Cases;
        if istable(wanted), wanted = wanted.caseId; end
        cases = cases(ismember(string(cases.caseId), string(wanted)), :);
    end
    cfg.peakFftPoints = 64 * 32;
else
    cases = opt(options, 'Cases', default_cases());
    previousRng = rng;
    restoreRng = onCleanup(@() rng(previousRng));
    rng(opt(options, 'NoiseSeed', 20261021), 'twister');
end
nCase = height(cases);
assert(istable(cases) && nCase > 0, 'MD_ZT:NoScenes', '需要至少一个自旋识别工况。');
rows = cell(nCase, 1);
scans = cell(nCase, 1);
tracks = cell(nCase, 1);
for c = 1:nCase
    q = cases(c, :);
    pTrue = [q.spinFrequencyHz, q.precessionFrequencyHz, q.precessionHalfAngleDeg, ...
        q.swingAmplitudeDeg, q.swingFrequencyHz, 0, 0, 0];
    if useReal
        sel = realTracks(string(realTracks.caseId) == string(q.caseId), :);
        sel = sortrows(sel, 'receiveMidpointSec');
        tTrack = sel.receiveMidpointSec;
        Y = [sel.peakP1Hz, sel.peakP2Hz, sel.peakP3Hz, sel.peakP4Hz];
    else
        tTrack = 0.0156 + (0:49)' * cfg.sampleStepSec;
        nuisance = [5.15, 0.14];
        [Y, ~] = isar_simulate_cone_peaks(tTrack, P, pTrue, cfg, noiseHz, nuisance);
    end

    % ---- stage 1: tip only
    tipFit = isar_fit_tip_parsimonious(tTrack, Y(:, 1), cfg, struct('ranking', 'short'));
    th = tipFit.theta;
    pBase = [0, th(1), th(2), th(3), th(4), th(5), th(6), 0];
    c0 = th(7);
    c1 = th(8);

    % ---- stage 2: [fs, psiS, alpha, psiP] against all four tracks
    % Search cap from the leading base-tone approximation. Other motion
    % terms can still cross Nyquist inside this interval.
    baseGainHzPerHz = 2 / cfg.lambdaM * 0.3 / sqrt(2) * 2 * pi;
    fsCap = cfg.prfHz / (2 * baseGainHzPerHz) - th(1);
    fsCap = max(min(fsCap, 5.0), 0);
    spin = isar_fit_spin_from_tail_points(tTrack, Y, P, pBase, cfg, [c0, c1], fsCap);
    fsEst = spin.fs;
    pEst = pBase;
    pEst(1) = spin.fs;
    pEst(8) = spin.psiS;
    pEst(3) = spin.alpha;
    pEst(6) = spin.psiP;
    YHat = isar_predict_cone_peaks(tTrack, P, pEst, cfg, [c0, c1]);
    % rssSpin is the profiled objective, i.e. already with per-point bias
    % removed, which is the honest residual for the real tracks.
    residRms = sqrt(spin.rssSpin / numel(Y));

    % aliasing diagnostics on the unfolded base-point Doppler
    PInst = isar_multi_point_doppler(tTrack, P, pTrue, cfg, false);
    maxBaseHz = max(abs(PInst(:, 2:4)), [], 'all');
    foldCount = maxBaseHz / (cfg.prfHz / 2);

    rows{c} = struct('caseId', q.caseId, ...
        'truthSpinHz', q.spinFrequencyHz, 'estSpinHz', fsEst, ...
        'errSpinHz', fsEst - q.spinFrequencyHz, ...
        'truthFpHz', q.precessionFrequencyHz, 'estFpHz', th(1), ...
        'errFpHz', th(1) - q.precessionFrequencyHz, ...
        'truthAlphaDeg', q.precessionHalfAngleDeg, 'estAlphaDeg', th(2), ...
        'errAlphaDeg', th(2) - q.precessionHalfAngleDeg, ...
        'jointAlphaDeg', spin.alpha, ...
        'truthSwingAmpDeg', q.swingAmplitudeDeg, 'estSwingAmpDeg', th(3), ...
        'tipRmsHz', tipFit.rmsHz, 'jointRmsHz', residRms, ...
        'rssNoSpin', spin.rssNoSpin, 'rssSpin', spin.rssSpin, ...
        'Fstat', spin.F, 'spinResidualDf', spin.residualDf, ...
        'spinDetected', spin.detected, 'fsCapHz', fsCap, ...
        'maxBaseDopplerHz', maxBaseHz, 'foldCount', foldCount, ...
        'aliased', foldCount > 1);
    scans{c} = struct('fs', spin.fsGrid, 'rss', spin.rssGrid, ...
        'truth', q.spinFrequencyHz);
    tracks{c} = struct('t', tTrack, 'y', Y, 'pred', YHat, 'caseId', q.caseId, ...
        'pTrue', pTrue, 'pEst', pEst);
end

T = struct2table([rows{:}]);
result = struct('task', "spin_identify", 'configuration', cfg, 'noiseHz', noiseHz, 'table', T, ...
    'scans', {scans}, 'tracks', {tracks}, 'bodyPoints', P);
end

function cases = default_cases()
% Priority case first: 1 Hz spin with 1 Hz precession stays inside the
% unambiguous Doppler interval. The rest increase the spin/precession rate
% until the base scatterers fold, then keep going.
id = ["S1_fs1_fp1_a3"; "S2_fs1_fp1_a1"; "S3_fs1_fp3_a3"; ...
    "S4_fs3_fp3_a3"; "S5_fs3p5_fp3p5_a7w5"; "S6_fs0_fp3_a3"];
fs = [1; 1; 1; 3; 3.5; 0];
fp = [1; 1; 3; 3; 3.5; 3];
alpha = [3; 1; 3; 3; 7; 3];
amp = [0; 0; 0; 0; 5; 0];
fw = [0; 0; 0; 0; 1; 0];
cases = table(id, fs, fp, alpha, amp, fw, 'VariableNames', ...
    {'caseId', 'spinFrequencyHz', 'precessionFrequencyHz', ...
    'precessionHalfAngleDeg', 'swingAmplitudeDeg', 'swingFrequencyHz'});
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
