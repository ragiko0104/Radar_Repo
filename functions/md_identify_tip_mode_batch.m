function result = md_identify_tip_mode_batch(inputSource, options)
%MD_IDENTIFY_TIP_MODE_BATCH 从内存轨迹或实验目录批量识别锥尖微动模式。
%
% 功能说明：
%   只将 CPI 时刻与峰值传给盲拟合器，再与工况真值逐行评分。噪声试验沿用原来的三个代表场景。
% 输入参数：
%   inputSource - 可选，标量 struct（cases 或 truth 工况表及 tracks 表），或结果目录。
%                 tracks 含 caseId、receiveMidpointSec (s)、extractedTipPeakHz (Hz)。
%                 identificationCfg 提供轨迹的识别参数，显式 options.Cfg 优先。
%                 单条无标签轨迹也可传含 slowTimeSec、extractedTipPeakHz 的表。
%                 已有识别结果也可直接传入，复用其 table/fits，仅更新 noiseStudy。
%   options - 可选，标量 struct，含 ResultDirectory、Scenes、Cfg、SwingPromotionF；
%             NoiseStudy 默认 false，NoiseTrials 默认 8。亦可只传 options。
%             对仅有总场的输入，DopplerBinHz 可指定峰值频率栅格间隔 (Hz)，
%             默认从提取结果的 dopplerHz 坐标读取。
% 输出参数：
%   result - 标量 struct，含识别表 table、逐场景 fits、阈值、准确率、参数误差（Hz、°）和 noiseStudy 表。
%            单条无标签表直接返回与 isar_identify_tip_mode 相同格式的判决。

if nargin < 1, inputSource = []; end
if nargin < 2 || isempty(options)
    options = struct();
    if isstruct(inputSource) && ~isfield(inputSource, 'tracks') && ~isfield(inputSource, 'fits')
        options = inputSource;
        inputSource = [];
    end
end
validateattributes(options, {'struct'}, {'scalar'});
if isstruct(inputSource) && isfield(inputSource,'identificationCfg') && ~isfield(options,'Cfg')
    options.Cfg = inputSource.identificationCfg;
end
if isstruct(inputSource) && isfield(inputSource, 'fits')
    result = inputSource;
    result.task = "tip_identify";
    cfg = isar_tip_motion_cfg(opt(options, 'Cfg', opt(result, 'configuration', struct())));
else
    cfg = isar_tip_motion_cfg(opt(options, 'Cfg', struct()));
    cfg.swingPromotionF = opt(options, 'SwingPromotionF', opt(cfg, 'swingPromotionF', cfg.parsimonyF));
    if istable(inputSource)
        result = identify_track(inputSource.slowTimeSec,inputSource.extractedTipPeakHz, ...
            cfg,opt(options,'DopplerBinHz',[]));
        return
    end
    if isempty(inputSource)
        root = fileparts(fileparts(mfilename('fullpath')));
        inputSource = opt(options, 'ResultDirectory', fullfile(root, 'results', 'isar_tip_motion_retest_20261020'));
    end
    [tableOut, fits] = identify_tracks(inputSource, options, cfg);
    result = struct('task', "tip_identify", 'configuration', cfg, 'parsimonyF', cfg.parsimonyF, ...
        'swingPromotionF', cfg.swingPromotionF, 'swingThresholdDeg', cfg.swingDecisionDeg, ...
        'table', tableOut, 'fits', {fits}, 'nScene', height(tableOut));
    result.modeAccuracy = mean(tableOut.modeCorrect);
    result.fpRmsErrorHz = sqrt(mean(tableOut.errFpHz .^ 2));
    result.alphaRmsErrorDeg = sqrt(mean(tableOut.errAlphaDeg .^ 2));
    result.alphaMaxAbsErrorDeg = max(abs(tableOut.errAlphaDeg));
    result.swingAmpRmsErrorDeg = sqrt(mean(tableOut.errSwingAmpDeg .^ 2));
end
result.noiseStudy = table();
if opt(options, 'NoiseStudy', false)
    trials = opt(options, 'NoiseTrials', 8);
    validateattributes(trials, {'numeric'}, {'integer','scalar','positive','finite'});
    result.noiseStudy = local_noise_study(result.table, result.fits, cfg, trials);
end
end

function [tableOut, fits] = identify_tracks(source, options, cfg)
fromMemory = isstruct(source);
binHz = [];
if fromMemory
    if isfield(source, 'cases')
        truth = source.cases;  % extractor.truth is dense geometry rather than scene metadata
    else
        truth = source.truth;
    end
    groupTracks = source.tracks;
    if isfield(source,'hasIsolatedChannels') && ~source.hasIsolatedChannels
        binHz = opt(options,'DopplerBinHz',[]);
        if isempty(binHz) && isfield(source,'sceneResults') && ~isempty(source.sceneResults)
            fd = source.sceneResults{1}.dopplerHz;
            if numel(fd) >= 2, binHz = fd(2)-fd(1); end
        end
    end
else
    truthFile = fullfile(source, 'all_scene_similarity.csv');
    if ~isfile(truthFile)
        error('RadarProject:TipMode:MissingResults', ...
            'Missing %s. Run run_isar_tip_motion_retest first.', truthFile);
    end
    truth = readtable(truthFile, 'TextType', 'string');
end
if isfield(options, 'Scenes') && ~isempty(options.Scenes)
    wanted = string(options.Scenes);
    truth = truth(ismember(string(truth.caseId), wanted), :);
end
assert(istable(truth) && ~isempty(truth), 'MD_ZT:NoScenes', '需要至少一个匹配的微动识别工况。');
sortKeys = intersect({'family','caseId'}, truth.Properties.VariableNames, 'stable');
truth = sortrows(truth, sortKeys);
lastGroup = "";
nScene = height(truth);

rows = cell(nScene, 1);
fits = cell(nScene, 1);
bank = isar_tip_motion_bank();
for s = 1:nScene
    cid = string(truth.caseId(s));
    if ~fromMemory
        group = "group" + extractBetween(cid, "R", "_");
        if group(1) ~= lastGroup
            lastGroup = group(1);
            groupTracks = readtable(fullfile(source, lastGroup, 'tip_extracted_tracks.csv'), 'TextType', 'string');
        end
    end
    tracks = groupTracks(string(groupTracks.caseId) == cid, :);
    if isempty(tracks)
        error('RadarProject:TipMode:MissingTrack', 'No track rows for %s.', cid);
    end
    tracks = sortrows(tracks, 'receiveMidpointSec');
    t = tracks.receiveMidpointSec;
    y = tracks.extractedTipPeakHz;

    id = identify_track(t, y, cfg, binHz);
    models = id.fits;
    best = id.selected;
    th = best.theta;
    swingDetected = id.swing;
    decidedMode = id.mode;
    truthHasSwing = truth.swingAmplitudeDeg(s) > 0 && truth.swingFrequencyHz(s) > 0;
    truthHasPrecession = truth.precessionHalfAngleDeg(s) > 0 && truth.precessionFrequencyHz(s) > 0;
    truthIndex = 1 + truthHasPrecession + 2 * truthHasSwing;

    row = struct();
    row.caseId = cid;
    row.truthMode = string(missing);
    if ismember('mode', truth.Properties.VariableNames), row.truthMode = string(truth.mode(s)); end
    row.truthTipMode = string(bank(truthIndex).description);
    row.truthFpHz = truth.precessionFrequencyHz(s);
    row.truthAlphaDeg = truth.precessionHalfAngleDeg(s);
    row.truthSwingAmpDeg = truth.swingAmplitudeDeg(s);
    row.truthSwingFreqHz = truth.swingFrequencyHz(s);
    row.selectedModel = string(best.model);
    row.decidedMode = decidedMode;
    bics = cellfun(@(z) z.bic, models);
    others = bics;
    others(strcmp({bank.name}, best.model)) = [];
    row.bicMarginToRunnerUp = min(others) - best.bic;
    row.estFpHz = th(1);
    row.seFpHz = best.sd(1);
    row.estAlphaDeg = th(2);
    row.seAlphaDeg = best.sd(2);
    row.estSwingAmpDeg = th(3);
    row.seSwingAmpDeg = best.sd(3);
    row.estSwingFreqHz = th(4);
    row.seSwingFreqHz = best.sd(4);
    row.swingComponentHz = best.swingComponentHz;
    row.swingSnr = best.swingComponentHz / max(best.rmsHz, eps);
    row.residualRmsHz = best.rmsHz;
    row.bicH0 = models{1}.bic;
    row.bicH1 = models{2}.bic;
    row.bicH2 = models{3}.bic;
    row.bicH3 = models{4}.bic;
    row.swingDetected = swingDetected;
    row.modeCorrect = decidedMode == row.truthTipMode;
    row.errFpHz = th(1) - truth.precessionFrequencyHz(s);
    row.errFpPct = 100 * row.errFpHz / max(truth.precessionFrequencyHz(s), eps);
    row.errAlphaDeg = th(2) - truth.precessionHalfAngleDeg(s);
    row.errAlphaPct = 100 * row.errAlphaDeg / max(truth.precessionHalfAngleDeg(s), eps);
    row.errSwingAmpDeg = th(3) - truth.swingAmplitudeDeg(s);
    if truth.swingFrequencyHz(s) > 0
        row.errSwingFreqHz = th(4) - truth.swingFrequencyHz(s);
    else
        row.errSwingFreqHz = NaN;
    end
    rows{s} = row;
    fits{s} = struct('caseId', cid, 't', t, 'y', y, 'models', {models}, ...
        'best', best, 'truth', truth(s, :));
    if ~isempty(binHz), fits{s}.ladder = id.ladder; end
end
tableOut = struct2table([rows{:}]);
end

function id = identify_track(t, y, cfg, binHz)
id = isar_identify_tip_mode(t, y, cfg);
if isempty(binHz), return; end
validateattributes(binHz,{'numeric'},{'scalar','real','positive','finite'});
% 单一总场中，仅在两速率不可分辨且拟合摆幅小于 1.5° 时考虑回退到 H1。
% H1 残差容限取半个多普勒 bin 与 1 Hz 的较大值，避免补零使容限过小。
precession = id.fits{2};
theta = id.selected.theta;
id.ladder.rateResolutionHz = 1 / (max(t)-min(t));
id.ladder.dopplerBinHz = binHz;
id.ladder.unresolvedSwing = id.model == "H3" && ...
    abs(theta(1)-theta(4)) < id.ladder.rateResolutionHz && ...
    precession.rmsHz <= max(binHz/2, 1.0) && theta(3) < 1.5;
if id.ladder.unresolvedSwing
    id.selected = precession;
    id.model = string(precession.model);
    id.mode = string(precession.description);
    id.swing = false;
    id.precession = true;
end
end

function Tn = local_noise_study(T, fits, cfg, trials)
scenes = ["R2_s2_p3p5_a7_w0", "R3_s2_p3p5_a5_w3", "R3_s2_p3p5_a7_w5"];
sigmas = [0.5, 1, 2, 5];
rows = cell(0, 1);
previousRng = rng;
restoreRng = onCleanup(@() rng(previousRng));
rng(20261021);
for s = 1:numel(scenes)
    idx = find(string(T.caseId) == scenes(s), 1);
    if isempty(idx)
        continue;
    end
    f = fits{idx};
    modelName = f.best.model;
    theta0 = f.best.theta;
    for sg = sigmas
        aEst = nan(trials, 1);
        ampEst = nan(trials, 1);
        fpEst = nan(trials, 1);
        fwEst = nan(trials, 1);
        for k = 1:trials
            yN = f.y + sg * randn(numel(f.y), 1);
            o = isar_fit_tip_motion_mode(f.t, yN, modelName, ...
                struct('cfg', cfg, 'seed', theta0));
            aEst(k) = o.theta(2);
            ampEst(k) = o.theta(3);
            fpEst(k) = o.theta(1);
            fwEst(k) = o.theta(4);
        end
        rows{end + 1, 1} = struct('caseId', scenes(s), 'model', string(modelName), ...
            'noiseRmsHz', sg, 'trials', trials, ...
            'alphaBiasDeg', mean(aEst) - T.truthAlphaDeg(idx), ...
            'alphaStdDeg', std(aEst), ...
            'ampBiasDeg', mean(ampEst) - T.truthSwingAmpDeg(idx), ...
            'ampStdDeg', std(ampEst), 'fpStdHz', std(fpEst), ...
            'fwStdHz', std(fwEst)); %#ok<AGROW>
    end
end
if isempty(rows)
    Tn = table();
    return;
end
Tn = struct2table([rows{:}]);
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
