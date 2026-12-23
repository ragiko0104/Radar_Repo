function tests = test_moving_lo_fixed_window
%TEST_MOVING_LO_FIXED_WINDOW 验证逐脉冲本振、G5 频域截窗和慢时间复相位。
%
% 功能说明：以点目标回波、谱峰和最终图像独立核验连续及硬件量化模式。
% 输入参数：无；从仓库根目录用 runtests 运行。
% 输出参数：tests - matlab.unittest.FunctionTest 测试数组。
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
root = fileparts(fileparts(mfilename('fullpath')));
testCase.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
end

function test_zero_velocity(testCase)
cfg = point_scene(0);
old = rv_isar_run(cfg);
cfg.isar.postprocess.loTrackingMode = "MOVING_CONTINUOUS";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
current = rv_isar_run(cfg);
oldPost = old.isar.post;
post = current.isar.post;
h = oldPost.hrrfModelCrop{1};
relativeHrrp = norm(post.hrrfModelCrop{1}-h,'fro')/norm(h,'fro');
image = fft(post.phaseCompensatedHrrf{1},cfg.isar.Na*8,1);
ref = fft(oldPost.phaseCompensatedHrrf{1},cfg.isar.Na*8,1);
relativeImage = norm(image-ref,'fro')/norm(ref,'fro');
fprintf('ZERO relative complex HRRP %.6g, ISAR %.6g\n',relativeHrrp,relativeImage);
verifyLessThan(testCase,max(relativeHrrp,relativeImage),3e-4);
verifyEqual(testCase,current.isar.scene.priors.loStartSec,old.isar.scene.priors.loStartSec);
end

function test_zero_velocity_off_grid(testCase)
cfg = point_scene(0);
cfg.targets.R0 = 10050;
cfg.isar.Na = 2;
old = rv_isar_run(cfg);
cfg.isar.postprocess.loTrackingMode = "MOVING_CONTINUOUS";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cur = rv_isar_run(cfg);
newHz = spectrum_peaks(cur.isar.beat.total,cur.isar.beatInfo.loStartSecPerPulse,cur.isar.scene);
oldHz = spectrum_peaks(old.isar.beat.total,old.isar.beatInfo.loStartSecPerPulse,old.isar.scene);
deltaHz = cur.isar.cfg.kr*(old.isar.beatInfo.loStartSecPerPulse-cur.isar.beatInfo.loStartSecPerPulse);
verifyEqual(testCase,newHz-oldHz,deltaHz,'AbsTol',2);
nativeCorr = corrcoef(old.isar.post.image{1}(:),cur.isar.post.image{1}(:));
fprintf('ZERO R0=10050 m: old %.2f Hz, continuous %.2f Hz, difference %.2f Hz, raw corr %.7f\n', ...
    oldHz(1),newHz(1),deltaHz(1),nativeCorr(1,2));
end

function test_signed_velocity_and_ticks(testCase)
cfg = point_scene([3468;-3468]);
cfg.isar.Na = 16;
cfg.isar.echoMode = "stopAndGo"; % 隔离本振漂移，排除物理脉内多普勒。
cfg.isar.postprocess.dispersionCompensationEnabled = false;
cfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.isar.postprocess.rcmcSearchRadiusBins = 80;
% 首发也参与绝对量化，两个槽的首发分别偏离整 tick 0.9 ns 和 -1.1 ns。
cfg.targets.R0 = cfg.targets.R0 + cfg.constants.c/2*[0.9;-1.1]*1e-9;
for mode = ["MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
    cfg.isar.postprocess.loTrackingMode = mode;
    result = rv_isar_run(cfg);
    s = result.isar.scene;
    p = s.sharedParameters;
    expectedCenters = [3388;7484];
    verifyEqual(testCase,result.isar.post.cropCenterBins,repmat(expectedCenters,1,s.cfg.Na));
    for k = 1:s.nTargets
        prior = s.priors(k);
        nominal = prior.loStartSec + 2*prior.velocityMps*s.slowTimeRelativeSec/s.cfg.propagationSpeed;
        verifyEqual(testCase,prior.loStartSecNominalPerPulse,nominal,'AbsTol',2e-19);
        if mode == "MOVING_CONTINUOUS"
            actual = nominal;
            verifyEmpty(testCase,prior.loTicksPerPulse);
        else
            ticks = round(nominal*400e6);
            actual = ticks/400e6;
            verifyTrue(testCase,any(mod(ticks,2) == 1));
            verifyEqual(testCase,prior.loTicksPerPulse,ticks);
        end
        verifyEqual(testCase,result.isar.beatInfo.loStartSecPerPulse(:,k),actual,'AbsTol',2e-19);
        beat = result.isar.beat.perTarget(k).signal;
        measured = spectrum_peaks(beat,actual,s);
        residual = s.cfg.kr*(nominal-actual);
        errorHz = measured-prior.beatOffsetHz;
        shifts = result.isar.post.rangeMigrationBins(k,:).';
        expectedShift = (residual-residual(1))/p.frequencyBinSpacingHz;
        fprintf('%s V=%g, G5=%d, peak bias [%+.2f,%+.2f] Hz, model error %.2f Hz, G6 [%d,%d]\n', ...
            mode,prior.velocityMps,expectedCenters(k),min(errorHz),max(errorHz), ...
            max(abs(errorHz-residual)),min(shifts),max(shifts));
        verifyLessThan(testCase,max(abs(errorHz-residual)),120);
        verifyLessThanOrEqual(testCase,max(abs(errorHz)),75e3);
        verifyLessThanOrEqual(testCase,max(abs(shifts-expectedShift)),0.8);
        verifyLessThanOrEqual(testCase,max(abs(shifts)),25);
    end
end
end

function test_image_and_phase(testCase)
cfg = point_scene(3468);
cfg.isar.Na = 16;
cfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
cfg.isar.postprocess.rcmcSearchRadiusBins = 80;
cfg.targets.a_g = -8;
cfg.isar.priorAccelerationMps2 = -80;
old = rv_isar_run(cfg);
for mode = ["MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
    cfg.isar.postprocess.loTrackingMode = mode;
    cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
    current = rv_isar_run(cfg);
    registered = on_legacy_range_grid(current.isar,old.isar);
    for phaseMode = ["VARIANCE_UNIT","MODEL_CA"]
        [image,phaseError] = focused_image(current.isar,phaseMode);
        refImage = focused_image(old.isar,phaseMode);
        corrMatrix = corrcoef(refImage(:),image(:));
        rho = corrMatrix(1,2);
        commonGridImage = focused_image(registered,phaseMode);
        commonGrid = corrcoef(refImage(:),commonGridImage(:));
        fprintf('%s %s raw corr %.8f, common-grid corr %.8f, max point phase %.7g rad\n', ...
            mode,phaseMode,rho,commonGrid(1,2),phaseError);
        verifyGreaterThanOrEqual(testCase,commonGrid(1,2),0.999);
        % 旧链的 1 GHz 本振起点取整和 G5 截窗中心逐发取整会引入亚 bin 栅格偏移，降低原网格逐像素相关度。
        verifyGreaterThanOrEqual(testCase,rho,0.96);
        if phaseMode == "MODEL_CA", verifyLessThan(testCase,phaseError,0.005); end
    end
end
end

function registered = on_legacy_range_grid(registered,old)
% 在 G4 时域段直接计算旧距离坐标上的 DFT，避免对截窄的 G5 谱插值。
% 坐标差仅取决于已知的 LO、G5 与 G6，没有从图像估计配准参数。
s = registered.scene;
p = s.sharedParameters;
shifts = registered.post.rangeMigrationBins.';
oldGate = old.post.cropCenterBins + old.post.rangeMigrationBins;
newGate = registered.post.cropCenterBins + registered.post.rangeMigrationBins;
deltaLo = registered.beatInfo.loStartSecPerPulse - old.beatInfo.loStartSecPerPulse;
offsets = (oldGate-newGate).' - s.cfg.kr*deltaLo/p.frequencyBinSpacingHz;
segment = isarpath_window_and_dispersion(registered.beat.total,s.cfg,s.priors,s.pulseTimeSec,p);
segment = segment.*exp(-2j*pi*offsets.*(0:size(segment,2)-1)/p.rangeFftPoints);
h = isarpath_form_hrrp(segment,s.cfg,s.priors,s.pulseTimeSec,p);
registered.post.hrrfAligned{1} = isarpath_align_profiles(h,p,shifts);
registered.post.rangeMigrationBins = (shifts + offsets).';
end

function test_receiver_and_stream(testCase)
cfg = point_scene(-3468);
cfg.isar.Na = 4;
cfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.isar.frequencyBiasHz = -20e6;
s = isarpath_build_scene(rv_isar_build_scene(cfg));
echo = isarpath_generate_echo(s);
t = s.pulseTimeSec;
p = s.sharedParameters;
prior = s.priors;
[~,refs,audit] = isarpath_synthesize_profiles([],s.radarState,s.cfg,prior,t,p);
verifyEqual(testCase,audit.loStartSecPerPulse,prior.loStartSecPerPulse);
for mode = ["ANALYTIC_IF","REAL_RF"]
    [beat,info] = isarpath_dechirp(echo,s,struct('Mode',mode));
    verifyEqual(testCase,info.loStartSecPerPulse,prior.loStartSecPerPulse);
    raw = isarpath_extract_segment(beat.total,s.cfg,prior,t,p);
    [h,~,centers] = isarpath_range_profiles(raw,s.cfg,prior,t,p);
    verifyEqual(testCase,centers,repmat(3168,numel(t),1));
    if mode == "ANALYTIC_IF"
        verifyLessThan(testCase,norm(refs(:,:,1)-h,'fro')/norm(h,'fro'),1e-8);
        analytic = h;
    else
        % REAL_RF 还含实混频的和频项，在 1 GHz 仿真网格上会发生混叠。
        overlap = abs(sum(h(:).*conj(analytic(:))))/(norm(h,'fro')*norm(analytic,'fro'));
        verifyGreaterThan(testCase,overlap,0.98);
    end
end
[~,~,~,hInfo] = isarpath_form_hrrp(raw,s.cfg,prior,t,p);
verifyEqual(testCase,hInfo.cropCenterBins,centers);
p.phaseCompensationMode = "MODEL_CV";
[aligned,shifts] = isarpath_align_profiles(analytic,p);
supplied = centers + (1:numel(t)).';
[~,c] = isarpath_phase_compensate(aligned,p,s.cfg,prior,t,shifts,supplied);
ref = isarpath_prior_phase(s.cfg,prior,t,p,shifts,"MODEL_CV",supplied);
verifyEqual(testCase,c,ref.phaseCorrection);
fallback = isarpath_prior_phase(s.cfg,prior,t,p,shifts,"MODEL_CV");
verifyGreaterThan(testCase,norm(c-fallback.phaseCorrection),0.1);
end

function test_end_to_end_and_bounds(testCase)
cfg = rv_isar_default_config();
cfg.targets.targetIndices = [1,2];
cfg.isar.Na = 4;
cfg.isar.T = 260e-6;
cfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.isar.postprocess.rcmcSearchRadiusBins = 80;
cfg.switches.runMode = "both";
result = rv_isar_run(cfg);
verifyTrue(testCase,result.ranRV && all(result.isar.post.valid));
verifyEqual(testCase,result.priorSource,"rvMeasurement");
verifyEqual(testCase,result.isar.post.cropCenterBins,repmat([3388;7484],1,4));
scene = rv_isar_build_scene(cfg);
bad = struct('rangeM',scene.truth.R0,'velocityMps',[-1e7;1e7]);
verifyError(testCase,@()isarpath_build_scene(scene,bad),'RadarProject:ISARReferenceOutsideRecord');
cfg.isar.postprocess.loQuantizationHz = 320e6;
custom = isarpath_build_scene(rv_isar_build_scene(cfg));
for k = 1:custom.nTargets
    prior = custom.priors(k);
    verifyEqual(testCase,prior.loStartSecPerPulse,round(prior.loStartSecNominalPerPulse*320e6)/320e6);
end
end

function test_mixer_samples(testCase)
% 逐样点对照实乘法和复乘积的实部，覆盖奇数 tick、附加时延及交叠本振。
fs = 1e9;
t = (0:127)/fs;
cfg = struct('Na',3,'T',128/fs,'Tr',60/fs,'fL',70e6,'fH',130e6,'kr',1e15);
starts = [12.5,25;15,22.5;17.5,20]*1e-9;
opts = struct('RemoveTimeOverlapCrosstalk',true,'RemoveMirrorFrequency',false, ...
    'RemoveSamplingAlias',false,'RemoveDc',false,'Mode',"REAL_RF");
s = struct('cfg',cfg,'sharedParameters',struct('loTrackingMode',"MOVING_QUANTIZED_400MHZ"), ...
    'fastTimeSec',t,'fsHighHz',fs,'fsScopeHz',fs,'tauRefSec',0.35e-9,'nTargets',2, ...
    'referenceStartTimeSec',starts(1,:).','dechirpOptions',opts);
for k = 1:2
    s.priors(k).loStartSecPerPulse = starts(:,k);
    x = (1:3).'.*exp(2j*pi*(0.13*k + 16e6*k*t));
    echo.perTarget(k).total = x;
    elapsed = t-starts(:,k)-s.tauRefSec;
    ref(:,:,k) = (elapsed>=0 & elapsed<cfg.Tr).* ...
        exp(2j*pi*(cfg.fL*elapsed+0.5*cfg.kr*elapsed.^2)); %#ok<AGROW>
end
for mode = ["REAL_RF","ANALYTIC_IF"]
    for isolate = [true,false]
        opts.Mode = mode;
        opts.RemoveTimeOverlapCrosstalk = isolate;
        beat = isarpath_dechirp(echo,s,opts);
        expectedTotal = zeros(3,numel(t));
        for k = 1:2
            if isolate, r = ref(:,:,k); else, r = sum(ref,3); end
            x = echo.perTarget(k).total;
            if mode == "REAL_RF"
                expected = real(x).*real(r)/2;
            else
                expected = real(x.*conj(r))/4;
            end
            expectedTotal = expectedTotal + expected;
            verifyEqual(testCase,beat.perTarget(k).signal,expected,'AbsTol',3e-14);
        end
        verifyEqual(testCase,beat.total,expectedTotal,'AbsTol',5e-14);
    end
end
end

function test_signed_prior_phase(testCase)
cfg = point_scene(-3468);
cfg.isar.frequencyBiasHz = -20e6;
cfg.isar.echoMode = "stopAndGo";
cfg.isar.Na = 8;
cfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.isar.postprocess.phaseCompensationMode = "MODEL_CV";
cfg.isar.postprocess.dispersionCompensationEnabled = false;
cfg.isar.postprocess.rcmcSearchRadiusBins = 80;
opts.isarOptions.sceneOptions = struct('tauTxSec',0.25e-9,'tauRefSec',0.75e-9);
result = rv_isar_run(cfg,opts);
[~,phaseError] = focused_image(result.isar,"MODEL_CV");
verifyLessThan(testCase,phaseError,0.005);
end

function test_processing_velocity_defaults(testCase)
%TEST_PROCESSING_VELOCITY_DEFAULTS 验证处理速度缺省、为空或等于目标速度时结果完全相同。
%
% 功能说明：对两种运动学模型逐项精确比较完整参考结构，覆盖 G5 随动重建。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase，当前测试实例。
% 输出参数：无。
cfg = point_scene(3468);
cfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
cfg.isar.priorAccelerationMps2 = -80;
s = isarpath_build_scene(rv_isar_build_scene(cfg));
t = s.pulseTimeSec;
p = s.sharedParameters;
shifts = (0:numel(t)-1).';
for mode = ["MODEL_CV","MODEL_CA"]
    prior = s.priors;
    original = isarpath_prior_phase(s.cfg,prior,t,p,shifts,mode);
    prior.processingVelocityMps = [];
    verifyEqual(testCase,isarpath_prior_phase(s.cfg,prior,t,p,shifts,mode),original);
    prior.processingVelocityMps = single(prior.velocityMps);
    verifyEqual(testCase,isarpath_prior_phase(s.cfg,prior,t,p,shifts,mode),original);
end
end

function test_processing_velocity_windows(testCase)
%TEST_PROCESSING_VELOCITY_WINDOWS 验证 G3 和随动 G5 使用锁存速度。
%
% 功能说明：锁存速度为零时，色散补偿应等价于关闭，G5 重建应与实际截窗一致。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase，当前测试实例。
% 输出参数：无。
cfg = point_scene(3468);
for partial = [false,true]
    if partial, cfg.isar.lo = struct('fL',cfg.isar.fL,'Tr',80e-6); end
    s = isarpath_build_scene(rv_isar_build_scene(cfg));
    t = s.pulseTimeSec;
    p = s.sharedParameters;
    prior = s.priors;
    prior.processingVelocityMps = 0;
    actual = isarpath_prior_phase(s.cfg,prior,t,p,0,"MODEL_CV");

    hardware = s.priors;
    hardware.velocityMps = 0;
    [~,centers] = isarpath_form_hrrp([],s.cfg,hardware,t,p);
    p.dispersionCompensationEnabled = false;
    expected = isarpath_prior_phase(s.cfg,s.priors,t,p,0,"MODEL_CV",centers);
    verifyEqual(testCase,actual,expected);
end
end

function test_processing_velocity_mode_a(testCase)
%TEST_PROCESSING_VELOCITY_MODE_A 验证 Mode A 单点回波的 MODEL_CA 残余多普勒。
%
% 功能说明：用偏低 60 m/s 的锁存速度分别生成连续和量化本振并执行 G2/G3，在同一距离门
%           比较解耦前后的慢时间谱峰，物理轨迹始终使用真实速度。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase，当前测试实例。
% 输出参数：无。
trueVelocityMps = 3000;
latchedVelocityMps = trueVelocityMps - 60;
cfg = point_scene(trueVelocityMps);
cfg.isar.Na = 32;
cfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.isar.postprocess.dispersionCompensationEnabled = true;
cfg.isar.postprocess.rcmcSearchRadiusBins = 192;
cfg.isar.postprocess.phaseCompensationMode = "MODEL_CA";
hardware = struct('rangeM',cfg.targets.R0,'velocityMps',latchedVelocityMps);
for mode = ["MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
    cfg.isar.postprocess.loTrackingMode = mode;
    s = isarpath_build_scene(rv_isar_build_scene(cfg),hardware);
    t = s.pulseTimeSec;
    p = s.sharedParameters;
    beat = isarpath_dechirp(isarpath_generate_echo(s),s);
    segment = isarpath_window_and_dispersion(beat.total,s.cfg,s.priors,t,p);
    [h,centers] = isarpath_form_hrrp(segment,s.cfg,s.priors,t,p);
    [aligned,shifts] = isarpath_align_profiles(h,p);
    [~,gate] = max(abs(aligned(1,:)));

    prior = s.priors;
    prior.velocityMps = trueVelocityMps;
    coupled = isarpath_phase_compensate(aligned(:,gate),p,s.cfg,prior,t,shifts,centers);
    prior.processingVelocityMps = latchedVelocityMps;
    decoupled = isarpath_phase_compensate(aligned(:,gate),p,s.cfg,prior,t,shifts,centers);

    % 仅对该距离门补零，谱峰栅格约 0.008 Hz，足以分辨 0.05 Hz 的残差。
    p.slowTimeZeroPaddingFactor = 4096;
    spectrum = isarpath_azimuth_fft([coupled,decoupled],p);
    [~,peak] = max(spectrum,[],1);
    nfft = size(spectrum,1);
    peakHz = (peak-1-nfft/2)/(nfft*s.cfg.Ta);
    fprintf('Mode A MODEL_CA %s coupled %+.4f Hz, decoupled %+.4f Hz\n',mode,peakHz);
    if mode == "MOVING_CONTINUOUS"
        verifyLessThan(testCase,abs(peakHz(2)),0.10);
    else
        expectedHz = 2*prior.beatOffsetHz*(latchedVelocityMps-trueVelocityMps)/s.cfg.propagationSpeed;
        verifyEqual(testCase,peakHz(1),expectedHz,'AbsTol',0.5);
        % 400 MHz 本振量化和整数 RCMC 会留下亚 bin 距离残差。
        verifyLessThan(testCase,abs(peakHz(2)),0.25);
    end
end
end

function test_rcs_stream_and_delay(testCase)
cfg = rcs_demo_lowspeed_config();
cfg.isar.Na = 3;
cfg.targets.v_Mach(1) = 1.5;
cfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
cfg.scatterer.overrides.dataset = struct('frequencyHz',(12e9:50e6:18e9).', ...
    'phiDeg',[33,57], 'gain',ones(121,2));
s = isarpath_build_scene(rv_isar_build_scene(cfg),[],struct('tauTxSec',0.25e-9,'tauRefSec',0.75e-9));
echo = isarpath_generate_echo(s);
[beat,info] = isarpath_dechirp(echo,s);
verifyTrue(testCase,all(diff(s.priors.loTicksPerPulse)>0));
verifyEqual(testCase,info.loStartSecPerPulse,s.priors.loTicksPerPulse/400e6 + s.tauRefSec);
t = s.pulseTimeSec;
p = s.sharedParameters;
segment = isarpath_extract_segment(beat.total,s.cfg,s.priors,t,p);
expected = isarpath_range_profiles(segment,s.cfg,s.priors,t,p);
wave = s.cfg;
wave.generatePriorWaveform = false;
[stream,~,audit] = isarpath_synthesize_profiles(s.targetsISAR,s.radarState,wave,s.priors,t,p);
verifyEqual(testCase,stream(:,:,1),expected);
verifyEqual(testCase,audit.rcsMeta.loStartSecPerPulse,info.loStartSecPerPulse);
verifyGreaterThan(testCase,norm(expected,'fro'),0);
end

function cfg = point_scene(velocityMps)
cfg = rv_isar_default_config();
count = numel(velocityMps);
bias = [20e6;45e6];
starts = [60e-6;100e-6];
cfg.targets.R0 = (starts(1:count)+bias(1:count)/6e13)*cfg.constants.c/2;
cfg.targets.v_Mach = velocityMps(:)/cfg.constants.Mach;
cfg.targets.a_g = zeros(count,1);
cfg.targets.motionLosAngleDeg = 0;
cfg.scatterer.modelTypes = "point";
cfg.isar.frequencyBiasHz = bias(1:count);
cfg.isar.T = 240e-6;
cfg.isar.Na = 8;
cfg.isar.priorAccelerationMps2 = 0;
end

function freqHz = spectrum_peaks(rows,starts,s)
% 在本振与回波的内部公共孔径找 FFT 主峰，用邻样本相位差细化峰频。
fs = s.fsScopeHz;
nfft = s.sharedParameters.rangeFftPoints;
freqHz = zeros(size(starts));
for j = 1:numel(starts)
    samples = round((starts(j)+[0.2,0.8]*s.cfg.Tr)*fs)+1;
    x = rows(j,samples(1):samples(2));
    [~,bin] = max(abs(fft(x,nfft)));
    coarseHz = (bin-1)*fs/nfft;
    baseband = x.*exp(-2j*pi*coarseHz*(0:numel(x)-1)/fs);
    freqHz(j) = coarseHz + angle(sum(baseband(2:end).*conj(baseband(1:end-1))))*fs/(2*pi);
end
end

function [image,phaseError] = focused_image(result,mode)
p = result.sharedParameters;
p.phaseCompensationMode = mode;
post = result.post;
h = isarpath_phase_compensate(post.hrrfAligned{1},p,result.cfg,result.scene.priors, ...
    result.scene.pulseTimeSec,post.rangeMigrationBins(1,:).',post.cropCenterBins(1,:).');
image = isarpath_azimuth_fft(h,p);
[~,col] = max(abs(h(1,:)));
phaseError = max(abs(angle(h(:,col)*conj(h(1,col)))));
end
