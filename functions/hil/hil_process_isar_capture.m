function isarRes = hil_process_isar_capture(captureOrPrep, scene, priorMotion, hilCfg, options)
%HIL_PROCESS_ISAR_CAPTURE 从单路 UXR 叠加拍频按目标先验开窗并成像。
%
% 功能说明：
%   multi_lo 使用场景逐目标本振。shared_lo 先将同一硬件本振换算为带符号
%   的逐目标拍频，再由原 ISAR 后端完成时域截窗、随动频域截取、对齐和成像。
%
% 输入参数：
%   captureOrPrep - UXR 实电压采集结构或 isar 链的预处理结果。
%   scene         - rv_isar_build_scene 返回的标量场景。
%   priorMotion   - 标量结构，rangeM、velocityMps 为逐目标列向量，[] 使用场景真值。
%   hilCfg        - HIL 配置，rx 中共享本振时刻单位 s，拍频偏置单位 Hz。
%   options       - 可选标量结构，useTimeOrigin 默认 false。
%
% 输出参数：
%   isarRes - 与 isarpath_run 兼容的标量结构，beat.total 为 Na×NBeat 复电压 (V)，
%             post 含逐目标中间量和二维图像。hilLoInfo 按目标记录生效本振时刻及
%             带符号拍频。CH1 只测得总拍频，RF 回波及独立目标拍频字段留空。

if nargin < 5 || isempty(options), options = struct(); end
options.chain = "isar";
prep = hil_preprocess_dso_capture(captureOrPrep,scene,hilCfg,options);
mode = string(hilCfg.rx.loMode);
mustBeTextScalar(mode);
mustBeMember(mode, ["multi_lo","shared_lo"]);
if mode == "shared_lo"
    % 在构建场景前替换名义频偏，记录窗边界检查也针对实际使用的共享本振。
    rangeM = scene.truth.R0(:);
    if ~isempty(priorMotion), rangeM = priorMotion.rangeM(:); end
    cfg = scene.cfgISAR;
    roundTripSec = 2*rangeM/cfg.propagationSpeed;
    sharedStart = hilCfg.rx.sharedLoStartSec;
    if isempty(sharedStart)
        bias = hilCfg.rx.sharedBeatOffsetHz;
        if isempty(bias), bias = cfg.frequencyBiasHz(1); end
        validateattributes(bias, {'numeric'}, {'scalar','real','finite'});
        sharedStart = roundTripSec(1) - bias/cfg.kr;
    end
    validateattributes(sharedStart, {'numeric'}, {'scalar','real','finite'});
    scene.cfgISAR.frequencyBiasHz = cfg.kr * (roundTripSec-sharedStart);
    scene.cfgISAR.frequencyBiasPatternHz = scene.cfgISAR.frequencyBiasHz.';
    scene.cfgISAR.timeBiasSec = roundTripSec-sharedStart;
end
bias = scene.cfgISAR.frequencyBiasHz(:);
nyquistHz = scene.cfgISAR.fs_scope/2;
outside = find(abs(bias) >= nyquistHz,1);
if ~isempty(outside)
    error('hil:BeatOutsideNyquist', ...
        '%s 模式目标 %d 的有效拍频 %.9g Hz 超出可采带宽 |f| < %.9g Hz。', ...
        mode,outside,bias(outside),nyquistHz);
end
s = isarpath_build_scene(scene,priorMotion);
if mode == "shared_lo"
    s.referenceStartTimeSec(:) = sharedStart;
    [s.priors.loStartSec] = deal(sharedStart);
end
loInfo = struct('loMode',mode,'effectiveLoStartSec',s.referenceStartTimeSec, ...
    'effectiveBeatOffsetHz',s.freqBiasHz);
p = s.sharedParameters;
n = s.nTargets;
na = s.cfg.Na;
post = struct();
cellFields = ["hrrfBeforeDispersion","hrrfModelCrop","hrrfAligned","rcmcCorrelationScore", ...
    "phaseCompensatedHrrf","phaseCorrection","phaseReferenceDiagnostics","image"];
for name = cellFields
    post.(name) = cell(n,1);
end
post.rangeAxisM = repmat({s.commonRangeAxisM},n,1);
post.crossAxisM = s.crossAxisM;
post.segmentStartSamples = zeros(n,na);
post.cropCenterBins = zeros(n,na);
post.rangeMigrationBins = zeros(n,na);
post.phaseReferenceMode = strings(n,1);
post.valid = false(n,1);
post.parameters = p;
post.parameters.inputSource = "total";
post.parameters.rcmcReferencePulseOneBased = 1;
post.microMotion = s.microMotion;
post.crossRangeGeometry = s.crossRangeGeometry;
if ~isempty(fieldnames(s.motionDiagnostics)), post.motionDiagnostics = s.motionDiagnostics; end

for k = 1:n
    prior = s.priors(k);
    [comp,raw,starts] = isarpath_window_and_dispersion(prep.frameMatrix,s.cfg,prior,s.pulseTimeSec,p);
    [model,centres,before] = isarpath_form_hrrp(comp,s.cfg,prior,s.pulseTimeSec,p,raw);
    [aligned,shifts,scores] = isarpath_align_profiles(model,p);
    [phased,correction,info] = isarpath_phase_compensate(aligned,p,s.cfg,prior,s.pulseTimeSec,shifts);
    [post.image{k},post.valid(k)] = isarpath_azimuth_fft(phased,p);
    post.segmentStartSamples(k,:) = starts(:).';
    post.cropCenterBins(k,:) = centres(:).';
    post.hrrfBeforeDispersion{k} = before;
    post.hrrfModelCrop{k} = model;
    post.rangeMigrationBins(k,:) = shifts(:).';
    post.rcmcCorrelationScore{k} = scores;
    post.hrrfAligned{k} = aligned;
    post.phaseCompensatedHrrf{k} = phased;
    post.phaseCorrection{k} = correction;
    post.phaseReferenceMode(k) = info.mode;
    post.phaseReferenceDiagnostics{k} = info;
end
beat = struct('total',prep.frameMatrix,'perTarget',struct('signal',{}), ...
    'sampleRateHz',prep.fsHz,'fastTimeSec',(0:s.NScope-1)/prep.fsHz);
echo = struct('total',[],'perTarget',struct([]),'groups',struct([]), ...
    'groupKeys',strings(0,1),'groupNames',strings(0,1));
isarRes = struct('scene',s,'cfg',s.cfg,'sharedParameters',p,'targetsISAR',s.targetsISAR, ...
    'motion',s.microMotion,'crossRangeGeometry',s.crossRangeGeometry,'scattererState',{s.scattererState}, ...
    'echo',echo,'echoInfo',struct(),'beat',beat,'beatInfo',struct('inputSource',"UXR"), ...
    'post',post,'hilPreprocess',prep,'hilLoInfo',loInfo);
end
