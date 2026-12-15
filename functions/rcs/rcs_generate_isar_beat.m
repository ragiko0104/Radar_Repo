function [beatSignal, beatMeta] = rcs_generate_isar_beat(target, isarScene, targetIdx, targetAmpRow, beatOptions)
%RCS_GENERATE_ISAR_BEAT 逐脉冲生成散射表回波并在局部本振窗内去斜、抽取。
%
% 功能说明：
%   射频缓冲只存活于单发调用内。复包络混频沿用公共库幅度约定，
%   局部滤波后按全局采样栅格抽取，在整条示波器记录上保留正频及去直流。
%
% 输入参数：
%   target - 1×1 struct，含姿态运动与 metadata.rcs 的目标。
%   isarScene - 1×1 struct，isarpath_build_scene 返回的波形、时钟和本振窗。
%   targetIdx - 标量，目标在本振数组中的一基索引。
%   targetAmpRow - Na 元有限幅度向量，默认全 1。
%   beatOptions - 可选 1×1 struct，覆盖场景的 dechirpOptions。
%
% 输出参数：
%   beatSignal - Na×NScope complex double，示波器采样率下的逐目标拍频。
%   beatMeta - 1×1 struct，逐发视角 (°)、斜距 (m)、径向速度 (m/s)、
%     射频采样率 (Hz)、脉内运动模式和含附加时延的逐发本振起点 (s)。

cfg = isarScene.cfg;
rcs = target.metadata.rcs;
if nargin < 4 || isempty(targetAmpRow), targetAmpRow = ones(1,cfg.Na); end
validateattributes(targetAmpRow, {'numeric'}, {'vector','finite','numel',cfg.Na});
validateattributes(targetIdx, {'numeric'}, {'integer','scalar','>=',1,'<=',isarScene.nTargets});
opts = isarScene.dechirpOptions;
if nargin >= 5 && ~isempty(beatOptions)
    validateattributes(beatOptions, {'struct'}, {'scalar'});
    names = fieldnames(beatOptions);
    for k = 1:numel(names), opts.(names{k}) = beatOptions.(names{k}); end
end
opts.Mode = string(validatestring(opts.Mode, {'ANALYTIC_IF','REAL_RF'}));
fsRf = rcs.rfSampleRateHz;
d = round(fsRf / isarScene.fsScopeHz);
assert(d >= 1 && d*isarScene.fsScopeHz == fsRf, 'RV_ISAR_Path:InvalidRcsDecimation', ...
    '射频采样率必须是示波器采样率的整数倍。');
assert(max(abs([cfg.fL,cfg.fH])) < fsRf/2, 'RV_ISAR_Path:RcsTxAboveNyquist', ...
    'ISAR 发射扫频必须位于射频奈奎斯特带内。');
model = rcs.intraPulseModel;
if strcmpi(cfg.echoMode, 'stopAndGo'), model = "FROZEN"; end
rfOptions = struct('IntraPulseModel',model, 'ReturnSparsePulses',true, ...
    'CheckPriBounds',false, 'TimeScaleOptions',rcs.timeScaleOptions);
fsRef = isarScene.fsHighHz;
usePulseLo = isfield(isarScene,'sharedParameters') && isfield(isarScene.sharedParameters,'loTrackingMode') && ...
    isarScene.sharedParameters.loTrackingMode ~= "FIXED_FIRST_PULSE";
loWave = cfg;
if isfield(cfg,'lo') && ~isempty(cfg.lo)
    waveform = isarpath_resolve_waveform(cfg);
    if waveform.isPartialBand
        usePulseLo = true;
        loWave = waveform.lo;
    end
end
if usePulseLo
    loSec = [isarScene.priors.loStartSecPerPulse] + isarScene.tauRefSec;
    assert(isequal(size(loSec),[cfg.Na,isarScene.nTargets]) && ...
        all(loSec >= 0 & loSec + loWave.Tr <= cfg.T,'all'), ...
        'radar:lfm_local_reference_beat:referenceOutsideRecord','逐发本振窗超出脉冲记录。');
else
    fixed = (round(isarScene.referenceStartTimeSec*fsRef) + round(isarScene.tauRefSec*fsRef)) ./ fsRef;
    assert(all(fixed >= 0 & round(fixed*fsRef)+round(cfg.Tr*fsRef) <= isarScene.NHigh), ...
        'radar:lfm_local_reference_beat:referenceOutsideRecord', '完整本振窗超出脉冲记录。');
    loSec = repmat(fixed(:).',cfg.Na,1);
end
if opts.RemoveTimeOverlapCrosstalk, loSec = loSec(:,targetIdx); end
beatSignal = complex(zeros(cfg.Na, isarScene.NScope));
beatMeta = struct('phiDegPerPulse',zeros(cfg.Na,1), 'rangeMPerPulse',zeros(cfg.Na,1), ...
    'velocityMpsPerPulse',zeros(cfg.Na,1), 'rfSampleRateHz',fsRf, 'intraPulseModel',model);
beatMeta.loStartSecPerPulse = loSec;
for p = 1:cfg.Na
    [gain, motion] = rcs_eval_aspect_gain(target, isarScene.radarState, isarScene.pulseTimeSec(p));
    motion.cMps = cfg.propagationSpeed;
    beatMeta.phiDegPerPulse(p) = motion.phiDeg;
    beatMeta.rangeMPerPulse(p) = motion.rangeM;
    beatMeta.velocityMpsPerPulse(p) = motion.velocityMps;
    row = pulse_beat(rcs.dataset.frequencyHz, gain, motion, rfOptions, isarScene, ...
        loSec(p,:), fsRf, d, opts, usePulseLo, loWave);
    beatSignal(p,:) = (targetAmpRow(p) / isarScene.nTargets) .* row;
end
end

function row = pulse_beat(freq, gain, motion, rfOptions, scene, loSec, fs, d, opts, usePulseLo, loWave)
cfg = scene.cfg;
request = struct('fsHz',fs, 'pulseWidthSec',cfg.Tr, 'f0Hz',cfg.fL, 'f1Hz',cfg.fH);
txSample = scene.tauTxSec*fs;
txFirst = ceil(txSample);
offset = (txFirst-txSample)/fs;
if offset ~= 0
    t = (0:ceil((cfg.Tr-offset)*fs)-1).' ./ fs + offset;
    request.txPulse = cos(2*pi .* (cfg.fL.*t + 0.5.*cfg.kr.*t.^2));
end
[echo, info] = radar.echo_generate_rcs_lfm(freq, gain, motion, request, rfOptions);
rf = echo.pulses{1};
first = txFirst + info.firstSample - 1;
last = first + numel(rf) - 1;
if opts.Mode == "ANALYTIC_IF"
    % 留出零延拓区并选取利于 FFT 的长度，解析信号只需覆盖实际射频脉冲。
    nfft = ceil((numel(rf)+1024)/65536)*65536;
    rf = hilbert(rf, nfft);
end
row = zeros(1,scene.NScope);
for j = 1:numel(loSec)
    lo = loSec(j)*fs;
    a = max([first, ceil(lo), 0]);
    b = min([last, ceil(lo+loWave.Tr*fs)-1, scene.NScope*d-1]);
    if a > b, continue; end
    t = ((a:b)-lo) ./ fs;
    ref = exp(2j*pi .* (loWave.fL.*t + 0.5.*cfg.kr.*t.^2));
    x = double(rf(a-first+1:b-first+1)).';
    if ~any(x), continue; end
    if opts.Mode == "ANALYTIC_IF"
        xScale = sqrt(mean(abs(x).^2));
        refScale = sqrt(mean(abs(ref).^2));
    else
        xScale = sqrt(2*mean(real(x).^2));
        refScale = sqrt(2*mean(real(ref).^2));
    end
    mixed = radar.build_local_reference_dechirp(x, real(x), ref, opts.Mode, xScale, refScale);
    % 在输出栅格的整数倍处补滤波护卫。只滤交集附近的样点，保留两侧尾迹。
    base = (floor(a/d)-128)*d;
    nLocal = 128*d*ceil((b-base+1+128*d)/(128*d));
    local = zeros(1,nLocal);
    local(a-base+1:b-base+1) = mixed;
    if opts.RemoveSamplingAlias
        local = signal.sig_ideal_filter_sim_opt(local, fs, opts.LowpassCenterHz, ...
            opts.LowpassBandwidthHz, opts.FilterSuppressionDb);
    end
    if usePulseLo && opts.RemoveMirrorFrequency
        local = signal.keep_positive_frequency(local);
    end
    low = resample(local,1,d);
    bins = max(0,base/d):min(scene.NScope-1,base/d+numel(low)-1);
    row(bins+1) = row(bins+1) + low(bins-base/d+1);
end
if ~usePulseLo && opts.RemoveMirrorFrequency, row = signal.keep_positive_frequency(row); end
if opts.RemoveDc, row = row - mean(row); end
end
