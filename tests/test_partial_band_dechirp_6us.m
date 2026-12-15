function tests = test_partial_band_dechirp_6us
%TEST_PARTIAL_BAND_DECHIRP_6US 验证 6 µs 回波与 4.5 µs 同斜率本振的成像链路。
%
% 功能说明：用单点检查时频坐标与复相位，用四点检查分辨率、配准和聚焦。
% 输入参数：无，在项目根目录调用 runtests。
% 输出参数：tests - matlab.unittest.FunctionTest 数组。
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
testCase.addTeardown(@path,path);
run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end

function test_resolve_waveform(testCase)
cfg = point_config(0);
w = isarpath_resolve_waveform(cfg.isar);
verifyTrue(testCase,w.isPartialBand);
verifyEqual(testCase,[w.echo.B,w.echo.fc,w.lo.fH,w.deltaFHz],[8,14,18,2]*1e9,'AbsTol',1e-5);
verifyEqual(testCase,w.echo.lambda,3e8/14e9);
verifyEqual(testCase,w.lo.kr,w.echo.kr,'RelTol',1e-14);
verifyEqual(testCase,[w.overlapStartOffsetSec,w.overlapDurationSec],[1.5,4.5]*1e-6,'AbsTol',1e-19);
verifyEqual(testCase,[w.effectiveCenterHz,w.effectiveBandwidthHz],[15,6]*1e9,'AbsTol',1e-5);

% 频带部分伸出时只按交集定标。
cfg.isar.lo = struct('fL',13e9,'fH',19e9,'Tr',4.5e-6);
w = isarpath_resolve_waveform(cfg.isar);
verifyEqual(testCase,[w.effectiveCenterHz,w.effectiveBandwidthHz],[15.5,5]*1e9,'AbsTol',1e-5);
verifyEqual(testCase,w.overlapDurationSec,3.75e-6,'AbsTol',1e-19);

cfg.isar.lo = [];
w = isarpath_resolve_waveform(cfg.isar);
verifyFalse(testCase,w.isPartialBand);
verifyEqual(testCase,w.lo,w.echo);
verifyEqual(testCase,w.effectiveCenterHz,w.echo.fc);
verifyEqual(testCase,isarpath_resolve_waveform(rmfield(cfg.isar,'lo')),w);
cfg.isar.lo = struct('fL',cfg.isar.fL,'Tr',cfg.isar.Tr);
verifyEqual(testCase,isarpath_resolve_waveform(cfg.isar),w);
end

function test_invalid_waveform(testCase)
cfg = point_config(0);
isar = cfg.isar;
isar.lo.fH = 18e9 + 3; % 斜率相对误差 5e-10。
w = isarpath_resolve_waveform(isar);
verifyTrue(testCase,w.isPartialBand);
isar.lo.fH = 18e9 + 12;
verifyError(testCase,@()isarpath_resolve_waveform(isar),'RV_ISAR_Path:ISARLOSlopeMismatch');
isar = cfg.isar;
isar.lo.fL = 18e9;
verifyError(testCase,@()isarpath_resolve_waveform(isar),'RV_ISAR_Path:ISARLONoOverlap');
for tr = [0,6.01e-6,NaN]
    cfg.isar.lo.Tr = tr;
    verifyError(testCase,@()rv_isar_build_scene(cfg),'RV_ISAR_Path:InvalidISARLO');
end
end

function test_lo_record_and_window_limits(testCase)
cfg = point_config(10);
cfg.isar.T = 73.1e-6; % 4.5 µs 本振能完整放入，误用 6 µs 将越界。
for mode = ["FIXED_FIRST_PULSE","MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
    cfg.isar.postprocess.loTrackingMode = mode;
    scene = rv_isar_build_scene(cfg);
    s = isarpath_build_scene(scene);
    verifyEqual(testCase,s.priors.loStartSec,68.4625e-6,'AbsTol',2e-19);
    verifyError(testCase,@()isarpath_build_scene(scene,[],struct('tauRefSec',1e-6)), ...
        'RadarProject:ISARReferenceOutsideRecord');
    p = s.sharedParameters;
    p.timeMarginSamples = p.timeWindowSamples + 10;
    verifyError(testCase,@()isarpath_extract_segment(zeros(s.cfg.Na,s.NScope), ...
        s.cfg,s.priors,s.pulseTimeSec,p),'RV_ISAR_Path:NoPartialBandOverlap');
end
end

function test_point_fft_and_crop(testCase)
cfg = point_config(0);
for biasHz = [50e6,20e6]
    cfg.isar.frequencyBiasHz = biasHz;
    for mode = ["FIXED_FIRST_PULSE","MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
        cfg.isar.postprocess.loTrackingMode = mode;
        s = isarpath_build_scene(rv_isar_build_scene(cfg));
        t = s.pulseTimeSec;
        expectedStart = 2*10050/3e8 + (2e9-biasHz)/(8e9/6e-6);
        verifyEqual(testCase,s.priors.loStartSecPerPulse,expectedStart+zeros(size(t)),'AbsTol',2e-19);
        verifyEqual(testCase,s.radarState.carrierFrequencyHz,15e9,'AbsTol',1e-5);
        g = s.crossRangeGeometry;
        verifyEqual(testCase,g.nominalResolutionM,(3e8/15e9)/(2*g.effectiveRateRadps*numel(t)*1e-3), ...
            'RelTol',1e-12);
        beat = isarpath_dechirp(isarpath_generate_echo(s),s);
        [segment,raw,starts] = isarpath_window_and_dispersion(beat.total,s.cfg,s.priors,t,s.sharedParameters);
        verifyEqual(testCase,starts,ceil(s.priors.loStartSecPerPulse*200e6)+1);
        verifySize(testCase,segment,[numel(t),900]);
        for nfft = [2048,4096]
            wave = s.cfg;
            wave.postprocess.rangeFftPoints = nfft;
            if mode ~= "FIXED_FIRST_PULSE"
                wave.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
            end
            p = isarpath_settings(wave);
            spectrum = fft(segment,nfft,2)/900;
            [~,peaks] = max(abs(spectrum),[],2);
            expectedBin = 1 + round(biasHz*nfft/200e6);
            verifyLessThanOrEqual(testCase,max(abs(peaks-expectedBin)),1);
            [h,~,centres] = isarpath_range_profiles(raw,wave,s.priors,t,p);
            verifyEqual(testCase,centres,expectedBin+zeros(size(t)));
            verifySize(testCase,h,[numel(t),1024]);
            [~,localPeaks] = max(abs(h),[],2);
            verifyLessThanOrEqual(testCase,max(abs(localPeaks-513)),1);
            if biasHz == 50e6
                % 一基 FFT 峰分别为 513 和 1025，检验左端也由真实谱点构成。
                first = expectedBin - 512;
                verifyEqual(testCase,h,spectrum(:,first:first+1023),'AbsTol',1e-13);
            else
                % +20 MHz 的左端落在直流以下，延续公共库的补零约定。
                missing = 513-expectedBin;
                verifyFalse(testCase,any(h(:,1:missing),'all'));
                verifyEqual(testCase,h(:,missing+1:end),spectrum(:,1:1024-missing),'AbsTol',1e-13);
            end
        end
    end
end
end

function test_signed_dispersion(testCase)
% 正负折叠方向、非整采样附加时延和窗首位置共同决定 G3 相位。
cfg = point_config(10);
cfg.isar.postprocess.loTrackingMode = "MOVING_CONTINUOUS";
cfg.isar.postprocess.timeMarginSamples = 2;
for biasHz = [20e6,-20e6]
    cfg.isar.frequencyBiasHz = biasHz;
    s = isarpath_build_scene(rv_isar_build_scene(cfg),[],struct('tauTxSec',1.5e-9));
    p = s.sharedParameters;
    t = s.pulseTimeSec;
    [segment,~,starts] = isarpath_window_and_dispersion(ones(numel(t),s.NScope), ...
        s.cfg,s.priors,t,p);
    expectedStarts = ceil((s.priors.loStartSecPerPulse+s.tauRefSec)*s.fsScopeHz)+1-2;
    verifyEqual(testCase,starts,expectedStarts);
    winSec = (expectedStarts-1)/s.fsScopeHz;
    arrival = s.tauTxSec+2*(10050+10*(t+winSec))/3e8;
    fWindowHz = 10e9+s.cfg.kr*(winSec-arrival);
    u = (0:p.timeWindowSamples-1)/s.fsScopeHz;
    expected = exp(-2j*pi*sign(biasHz)*20/3e8*(s.cfg.kr*u.^2+fWindowHz.*u));
    verifyEqual(testCase,segment,expected,'AbsTol',1e-12);
    [h1,centres] = isarpath_form_hrrp(segment,s.cfg,s.priors,t,p);
    [h2,~,centres2] = isarpath_range_profiles(ones(size(segment)),s.cfg,s.priors,t,p);
    verifyEqual(testCase,h1,h2);
    verifyEqual(testCase,centres,centres2);
end
end

function test_phase_and_stream(testCase)
cfg = point_config(10);
cfg.isar.Na = 32;
for mode = ["FIXED_FIRST_PULSE","MOVING_QUANTIZED_400MHZ"]
    cfg.isar.postprocess.loTrackingMode = mode;
    if mode == "MOVING_QUANTIZED_400MHZ"
        cfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
        cfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
    end
    result = rv_isar_run(cfg);
    s = result.isar.scene;
    post = result.isar.post;
    t = s.pulseTimeSec;
    p = s.sharedParameters;
    verifyEqual(testCase,post.phaseReferenceMode,"VARIANCE_UNIT");
    expectedStarts = ceil(s.priors.loStartSecPerPulse*200e6)+1;
    verifyEqual(testCase,post.segmentStartSamples,expectedStarts.');
    if mode == "MOVING_QUANTIZED_400MHZ"
        verifyEqual(testCase,nnz(diff(s.priors.loTicksPerPulse)),1);
        verifyGreaterThan(testCase,max(abs(post.rangeMigrationBins)),25);
        movingCrop = p;
        movingCrop.cropWindowMode = "MOVING_VELOCITY";
        [~,centres] = isarpath_form_hrrp([],s.cfg,s.priors,t,movingCrop);
        residualHz = s.cfg.kr*(s.priors.loStartSecNominalPerPulse-s.priors.loStartSecPerPulse);
        verifyEqual(testCase,centres,round((50e6+residualHz)/p.frequencyBinSpacingHz)+1);
    end
    for phase = ["MODEL_CV","MODEL_CA"]
        p.phaseCompensationMode = phase;
        [~,correction] = isarpath_phase_compensate(post.hrrfAligned{1},p,s.cfg,s.priors, ...
            t,post.rangeMigrationBins.',post.cropCenterBins.');
        % 消除特显点带来的全局相位，同时保留每一发的相位误差。
        residual = correction.*conj(post.phaseCorrection{1});
        verifyLessThan(testCase,max(abs(angle(residual*conj(residual(1))))),0.02);
    end
    [~,refs,audit] = isarpath_synthesize_profiles([],s.radarState,s.cfg,s.priors,t,p);
    verifyEqual(testCase,audit.loStartSecPerPulse,s.priors.loStartSecPerPulse);
    verifyLessThan(testCase,audit.maximumRawBeatHz,55e6);
    h = post.hrrfModelCrop{1};
    verifyLessThan(testCase,norm(refs(:,:,1)-h,'fro')/norm(h,'fro'),1e-7);
    verifyEqual(testCase,refs(:,:,1),refs(:,:,2));
end
end

function test_legacy_empty_or_absent(testCase)
cfg = point_config(10);
cfg.isar.lo = [];
cfg.isar.frequencyBiasHz = 20e6;
cfg.isar.postprocess.timeWindowSamples = 1200;
[a,scene] = rv_isar_run(cfg);
verifyFalse(testCase,isfield(scene.cfgISAR,'lo') || isfield(scene.cfg.isar,'lo'));
cfg.isar = rmfield(cfg.isar,'lo');
b = rv_isar_run(cfg);
verifyEqual(testCase,a.isar.cfg,b.isar.cfg);
verifyTrue(testCase,isequal(a.isar.beat.total,b.isar.beat.total));
verifyTrue(testCase,isequaln(a.isar.post,b.isar.post));
end

function test_four_scatterer_modes(testCase)
summary = sim_verify_6us_partial_lo([]);
m = summary.modes;
verifyEqual(testCase,[m.name],["full_8ghz_6us_ref","same_6ghz_4p5us_ref", ...
    "partial_fixed_lo_4096","partial_moving_q400_4096","partial_moving_q400_2048"]);
verifyEqual(testCase,[m.effectiveBandwidthHz],[8,6,6,6,6]*1e9,'AbsTol',1e-5);
verifyEqual(testCase,[m.effectiveCenterHz],[14,15,15,15,15]*1e9,'AbsTol',1e-5);
verifyEqual(testCase,[m.rangeWindowM],[5.625,5.625,5.625,5.625,11.25],'AbsTol',1e-10);
verifyEqual(testCase,[m(4:5).searchRadiusBins],[80,40]);
verifyEqual(testCase,[m(4:5).tickJumpBins].*[m(4:5).rangeBinM],[0.375,0.375],'AbsTol',1e-12);
verifyGreaterThan(testCase,[m(4:5).tickMarginBins],0);
verifyEqual(testCase,[m(1).nccFull8,m(2).nccSame6],[1,1],'AbsTol',1e-10);
verifyGreaterThanOrEqual(testCase,[m(3:5).nccSame6],0.98);
verifyGreaterThan(testCase,[m(2:5).nccFull8],0.9);
verifyGreaterThanOrEqual(testCase,[m(3:5).phaseNccCV],0.98);
verifyGreaterThanOrEqual(testCase,[m(3:5).phaseNccCA],0.98);
verifyEqual(testCase,[m.range3dBMm],0.886*3e11./(2*[m.effectiveBandwidthHz]),'RelTol',0.25);
verifyEqual(testCase,[m.azimuth3dBHz],repmat(0.886*1000/32,1,5),'RelTol',0.25);
for k = 1:numel(m)
    verifyLessThan(testCase,m(k).maxRcmcBins,m(k).searchRadiusBins);
    pts = m(k).points;
    verifyNumElements(testCase,pts,4);
    verifyEqual(testCase,size(unique([[pts.rangeBin].',[pts.dopplerBin].'],'rows'),1),4);
    verifyGreaterThan(testCase,min([pts.peakDb]),-20);
    spanM = max([pts.rangeM])-min([pts.rangeM]);
    verifyGreaterThan(testCase,spanM,0.5);
    verifyLessThan(testCase,spanM,2);
    % 对照相同四点刚体的距离投影，防止旁瓣被当作独立散射点。
    refRangeM = sort([m(2).points.rangeM]);
    verifyLessThan(testCase,max(abs(sort([pts.rangeM])-refRangeM)),0.025);
    verifyGreaterThan(testCase,max([pts.dopplerHz])-min([pts.dopplerHz]),80);
end
end

function cfg = point_config(velocityMps)
%POINT_CONFIG 构建单点的短记录，保留 1 kHz 重复频率。
%
% 功能说明：仅限制快时间记录长度以减少测试开销。
% 输入参数：velocityMps - 标量 double，径向速度 (m/s)。
% 输出参数：cfg - 标量 struct，rv_isar_run 的配置。
cfg = rv_isar_default_config();
cfg.targets.R0 = 10050;
cfg.targets.v_Mach = velocityMps/340;
cfg.targets.motionLosAngleDeg = 0;
cfg.targets.a_g = 0;
cfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
cfg.isar.Na = 2;
cfg.isar.T = 80e-6;
cfg.isar.Ta = 1e-3;
cfg.isar.fL = 10e9;
cfg.isar.fH = 18e9;
cfg.isar.Tr = 6e-6;
cfg.isar.lo = struct('fL',12e9,'Tr',4.5e-6);
cfg.isar.frequencyBiasHz = 50e6;
cfg.isar.priorAccelerationMps2 = 0;
cfg.isar.postprocess.timeWindowSamples = 900;
cfg.isar.postprocess.timeMarginSamples = 0;
cfg.isar.postprocess.rangeFftPoints = 4096;
cfg.isar.postprocess.cropCenterOffsetBinsEffective = 0;
cfg.isar.postprocess.rcmcSearchRadiusBins = 80;
end
