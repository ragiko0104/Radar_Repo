function tests = test_hil_end_to_end_loopback
%TEST_HIL_END_TO_END_LOOPBACK 验证从 M8195A 段字节到 UXR 距速及成像评估的闭环。
%
% 功能说明：
%   对 17、25 m/s 单点目标执行真实波形生成、上传、DAC 解包、模拟接收和 UXR
%   WORD 回读。软件黄金参考仅用于断言。紧凑帧使带 Marker 的段小于 Mock 的 16 MiB 上限。
%
% 输入参数：
%   无。使用 runtests('tests/test_hil_end_to_end_loopback.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，无硬件依赖。

tests = functiontests(localfunctions);
end

function setupOnce(testCase)
repo = fileparts(fileparts(mfilename('fullpath')));
run(fullfile(repo,'startup_project.m'));
testCase.TestData.cfg = bench_config();
end

function test_rv_both_sample_rates(testCase)
cfg = testCase.TestData.cfg;
cfg.tx.waveformType = "rv_bb_200m";
for count = 1:2
    cfg.simCfg.targets.targetIndices = 1:count;
    [scene,plan,info] = transmit(cfg);
    dac = read_segment(testCase,plan,info,cfg);
    for rate = [200e6,1e9]
        cfg.dso.sampleRateHz = rate;
        % 分别验证整数及半个 200 MHz 样本的硬件时延，均包含负的 pretrigger 时标。
        cfg.rx.hardwareDelaySec = 35e-9 + (rate==1e9)*2.5e-9;
        wave = scope_waveform(dac,cfg,-20e-9);
        capture = receive(cfg,wave);
        rv = hil_process_rv_capture(capture,scene,cfg,struct('useTimeOrigin',true));
        [detail,tbl] = assess_rv_measurement(rv);
        testCase.verifyEqual(detail.matchedCount,count);
        testCase.verifyEqual(detail.missedTargetCount,0);
        testCase.verifyLessThan(max(tbl.CalibratedRangeRelErrPct),0.05);
        testCase.verifyLessThan(max(abs(tbl.CalibratedVelocityMps-tbl.TruthVelocityMps)),1);
        % 首脉冲校准会消除公共距离偏置，另用原始距离独立检查帧头校准。
        testCase.verifyLessThan(max(abs(tbl.RawRangeM-tbl.TruthRangeM)),1);
        testCase.verifyEqual(rv.hilPreprocess.paddedSamples,0);
        testCase.verifyEqual(rv.hilPreprocess.inputSampleRateHz,rate,'RelTol',1e-14);
    end
end
end

function test_isar_multi_lo(testCase)
cfg = isar_config(testCase.TestData.cfg);
cfg.simCfg.targets.R0 = [600;900];
cfg.rx.hardwareDelaySec = 37.5e-9;
[scene,plan,info,golden] = transmit(cfg);
dac = read_segment(testCase,plan,info,cfg);
capture = receive(cfg,scope_waveform(dac,cfg,0));
isar = hil_process_isar_capture(capture,scene,[],cfg);
testCase.verifyEqual(isar.hilLoInfo.effectiveBeatOffsetHz,[20;45]*1e6);
testCase.verifyNotEqual(isar.hilLoInfo.effectiveLoStartSec(1),isar.hilLoInfo.effectiveLoStartSec(2));
testCase.verifyEmpty(isar.beat.perTarget);
verify_images(testCase,isar,golden);
end

function test_isar_shared_lo(testCase)
cfg = isar_config(testCase.TestData.cfg);
cfg.simCfg.targets.R0 = [600;630];
cfg.rx.loMode = "shared_lo";
cfg.rx.sharedLoStartSec = 3.6e-6;
cfg.rx.sharedBeatOffsetHz = 7e6; % 显式本振时刻优先
cfg.dso.sampleRateHz = 200e6;
[scene,plan,info,golden] = transmit(cfg);
testCase.verifyEqual(golden.beatInfo.quantizedReferenceStartTimeSec(:), ...
    repmat(3.6e-6,2,1),'AbsTol',1e-15);
dac = read_segment(testCase,plan,info,cfg);
capture = receive(cfg,scope_waveform(dac,cfg,0));
prep = hil_preprocess_dso_capture(capture,scene,cfg);
isar = hil_process_isar_capture(prep,scene,[],cfg);
testCase.verifyEqual(isar.hilLoInfo.effectiveLoStartSec,repmat(3.6e-6,2,1));
testCase.verifyEqual(isar.hilLoInfo.effectiveBeatOffsetHz,[24;36]*1e6,'AbsTol',1e-6);
testCase.verifyEqual(diff(isar.hilLoInfo.effectiveBeatOffsetHz),12e6,'AbsTol',1e-6);
testCase.verifyEqual(isar.post.segmentStartSamples(1,:),isar.post.segmentStartSamples(2,:));
testCase.verifyGreaterThan(min(diff(isar.post.cropCenterBins,1,1)),isar.sharedParameters.hrrfBins);
verify_images(testCase,isar,golden);

% 保持同一采集，分别经首目标偏置和场景首本振两条回退路径恢复同一时刻。
cfg.rx.sharedLoStartSec = [];
cfg.rx.sharedBeatOffsetHz = 24e6;
prior = struct('rangeM',scene.truth.R0,'velocityMps',scene.truth.v_radial0);
viaBias = hil_process_isar_capture(prep,scene,prior,cfg);
testCase.verifyEqual(viaBias.hilLoInfo.effectiveLoStartSec,isar.hilLoInfo.effectiveLoStartSec,'AbsTol',1e-15);
scene.cfgISAR.frequencyBiasHz(1) = 24e6;
cfg.rx.sharedBeatOffsetHz = [];
viaScene = hil_process_isar_capture(prep,scene,prior,cfg);
testCase.verifyEqual(viaScene.post.cropCenterBins,isar.post.cropCenterBins);
cfg.rx.sharedBeatOffsetHz = 90e6; % 目标 2 的 102 MHz 将混叠
testCase.verifyError(@() hil_process_isar_capture(prep,scene,prior,cfg),'hil:BeatOutsideNyquist');
end

function verify_images(testCase,isar,golden)
testCase.assertTrue(all(isar.post.valid) && all(golden.post.valid));
[q,tbl] = assess_isar_image(isar);
[~,widths] = assess_isar_scatterers(isar,struct('expectedPeakCount',1));
testCase.verifyEqual(widths.DetectedPeakCount,[1;1]);
testCase.verifyTrue(all(isfinite(tbl.ImageEntropy) & tbl.ImageEntropy > 0));
testCase.verifyLessThan(max(tbl.ImageEntropyNormalized),0.8);
for k = 1:2
    image = golden.post.image{k};
    [~,idx] = max(image(:));
    [row,col] = ind2sub(size(image),idx);
    testCase.verifyEqual([q(k).peakRow,q(k).peakColumn],[row,col]);
    w = [widths.ScattererRange3dBMeanM(k),widths.ScattererCrossRange3dBMeanM(k)];
    fullSpan = [diff(isar.post.rangeAxisM{k}([1 end])),diff(isar.post.crossAxisM{k}([1 end]))];
    testCase.verifyTrue(all(isfinite(w) & w > 0 & w < fullSpan/2));
end
end

function test_preprocess_grid_and_padding(testCase)
cfg = testCase.TestData.cfg;
cfg.tx.waveformType = "rv_bb_200m";
fs = 200e6;
scene.cfgRV = struct('Na',3,'T',7/fs,'Ta',10.5/fs,'fs',fs);
cfg.rx.removeDc = false;
raw = struct('voltageV',1:26,'sampleRateHz',fs,'timeOriginSec',10);
for method = ["hilbert","fft"]
    cfg.rx.analyticMethod = method;
    prep = hil_preprocess_dso_capture(raw,scene,cfg);
    testCase.verifyEqual(real(prep.frameMatrix),[1:7;12:18;22:26,0,0],'AbsTol',1e-12);
    testCase.verifyEqual(prep.paddedSamples,2);
end
% 已知电压、相位和 DC 的连续正弦，不依赖软件回波生成或同一移位函数。
scene.cfgRV = struct('Na',1,'T',192/fs,'Ta',192/fs,'fs',fs);
cfg.rx.removeDc = true;
cfg.rx.hardwareDelaySec = 22.5e-9;
raw.timeOriginSec = -500e-9;
t = raw.timeOriginSec + (0:511)/fs - cfg.rx.hardwareDelaySec;
raw.voltageV = 0.23+0.6*cos(2*pi*25e6*t+0.31);
exact = 0.6*exp(1j*(2*pi*25e6*(0:191)/fs+0.31));
for method = ["hilbert","fft"]
    cfg.rx.analyticMethod = method;
    prep = hil_preprocess_dso_capture(raw,scene,cfg,struct('useTimeOrigin',true));
    testCase.verifyLessThan(max(abs(prep.frameMatrix-exact)),0.01);
    testCase.verifyEqual(prep.dcOffsetV,0.23,'AbsTol',1e-12);
    testCase.verifyEqual(prep.paddedSamples,0);
end
raw.sampleRateHz = 100e6;
testCase.verifyError(@() hil_preprocess_dso_capture(raw,scene,cfg),'hil:CaptureRate');
end

function test_rf_interactive_scripts(testCase)
for kind = ["rv_rf","isar_rf"]
    run_rf_scripts(testCase,kind);
end
end

function run_rf_scripts(testCase,kind)
% 每次调用使用独立工作区，且只清理本用例创建的窗体。
hilCfg = isar_config(testCase.TestData.cfg);
hilCfg.tx.waveformType = kind;
hilCfg.simCfg.targets.R0 = [600;900];
hilCfg.simCfg.targets.targetIndices = 1;
hilCfg.rx.hardwareDelaySec = 40e-9;
existing = findall(groot,'Type','figure');
guard = onCleanup(@() close_created_figures(existing));
hil_run_awg_tx;
dac = read_segment(testCase,txStreamPlan,awgUploadInfo,hilCfg);
% RF 输出先经模拟接收机下变频/去斜，再接入 UXR CH1。
if kind == "rv_rf"
    t = (0:numel(dac)-1).'/hilCfg.tx.fsAwgHz;
    baseband = dac.*(2*cos(2*pi*scene.cfgRV.fc*t));
else
    s = isarpath_build_scene(scene,[]);
    pri = round(s.cfg.Ta*hilCfg.tx.fsAwgHz);
    t = (0:pri-1).'/hilCfg.tx.fsAwgHz-round(s.referenceStartTimeSec*s.cfg.fs)/s.cfg.fs;
    lo = (t>=0 & t<s.cfg.Tr).*cos(2*pi*(s.cfg.fL*t+0.5*s.cfg.kr*t.^2));
    baseband = reshape(reshape(dac,pri,[]).*lo,[],1);
end
mockWaveform = scope_waveform(baseband,hilCfg,0); %#ok<NASGU>
enableSaveCapture = false; %#ok<NASGU>
hil_run_dso_rx;
figVisible = 'off'; doPlot = true; doAssess = true; enableSave = false; %#ok<NASGU>
hil_run_process_assess;
testCase.verifyEqual(result.runMode,extractBefore(kind,"_"));
if result.ranRV
    testCase.verifyEqual(result.rv.measurement.matchedCount,1);
    testCase.verifyLessThan(abs(hilTables.rv.RawRangeM-scene.truth.R0),1);
else
    testCase.verifyTrue(result.isar.post.valid);
    testCase.verifyTrue(isfinite(hilTables.image.ImageEntropy));
end
testCase.verifyEmpty(hilFigures);
testCase.verifyEmpty(setdiff(findall(groot,'Type','figure'),existing));
if kind == "rv_rf"
    % 单独验证历史文件入口；夹具在测试结束（包括断言失败）时回收整个临时目录。
    folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
    captureMatPath = fullfile(folder.Folder,'capture.mat');
    capture = dsoCapture;
    save(captureMatPath,'capture');
    clear dsoCapture
    doAssess = false; doPlot = false; %#ok<NASGU>
    liveRange = result.rv.measurement.rangeM;
    hil_run_process_assess;
    testCase.verifyEqual(result.rv.measurement.rangeM,liveRange);
end
end

function close_created_figures(existing)
delete(setdiff(findall(groot,'Type','figure'),existing));
end

function cfg = bench_config()
cfg = hil_default_config();
cfg.awg.useMock = true;
cfg.dso.useMock = true;
cfg.tx.chunkSamples = 512000;
cfg.awg.binblockChunkSamples = 128000;
cfg.awg.markerPulseWidthSec = 0.25e-6;
cfg.dso.readChunkSamples = 4096;
cfg.simCfg.targets.R0 = [1500;4650];
cfg.simCfg.targets.v_Mach = [17;25]/cfg.simCfg.constants.Mach;
cfg.simCfg.targets.motionLosAngleDeg = 0;
cfg.simCfg.targets.a_g = [0;0];
cfg.simCfg.rv.Tr = 14e-6;
cfg.simCfg.rv.T_space = 1e-6;
cfg.simCfg.rv.T = 124e-6;
cfg.simCfg.rv.Ta = 128e-6;
cfg.simCfg.rv.Na = 1;
end

function cfg = isar_config(cfg)
cfg.tx.waveformType = "isar_if_200m";
cfg.simCfg.isar.Na = 8;
cfg.simCfg.isar.Tr = 8e-6;
cfg.simCfg.isar.T = 15e-6;
cfg.simCfg.isar.Ta = 16e-6;
cfg.simCfg.isar.fH = cfg.simCfg.isar.fL+480e6; % kr = 6e13 Hz/s
cfg.simCfg.isar.frequencyBiasHz = [20e6;45e6];
p = cfg.simCfg.isar.postprocess;
p.timeWindowSamples = 1664;
p.rangeFftPoints = 4096;
p.hrrfBins = 96;
p.rcmcCorrelationPoints = 192;
p.rcmcSearchRadiusBins = 8;
p.cropCenterOffsetBinsEffective = 0;
p.timeMarginSamples = 16;
p.phaseCompensationMode = "MODEL_CV";
cfg.simCfg.isar.postprocess = p;
end

function [builtScene,plan,info,golden] = transmit(hilCfg) %#ok<INUSD>
keepGoldenRef = nargout >= 4; %#ok<NASGU>
hil_run_awg_tx;
builtScene = scene;
plan = txStreamPlan;
info = awgUploadInfo;
golden = goldenRef;
end

function dac = read_segment(testCase,plan,info,cfg)
bytes = info.mockSnapshot.segmentBytes;
testCase.assertNumElements(bytes,2*plan.totalSamplesAwg);
testCase.verifyEqual(info.dataFormat,'int16');
markers = bytes(2:2:end);
start = plan.pulses.offsetSamples+1;
testCase.verifyEqual(markers(start),uint8([3;2*ones(numel(start)-1,1)]));
testCase.verifyEqual(markers(start+round(cfg.awg.markerPulseWidthSec*plan.fsAwgHz)), ...
    zeros(size(start),'uint8'));
codes = typecast(bytes(1:2:end),'int8');
testCase.assertTrue(any(codes>1) && any(codes<-1));
dac = double(codes(:))*(cfg.awg.amplitudeVpp(1)/(2*127))+cfg.awg.offsetV(1);
end

function wave = scope_waveform(analog,cfg,originSec)
% 在 64 GHz 域插入实际物理时延，再经抗混叠接收滤波取样；不反用待测校时算子。
fs = cfg.tx.fsAwgHz;
rate = cfg.dso.sampleRateHz;
lead = round((cfg.rx.hardwareDelaySec-originSec)*fs);
v = resample([zeros(lead,1);analog;zeros(1280,1)],1,round(fs/rate));
wave = struct('voltageV',v+0.031,'xinc',1/rate,'xorg',originSec,'yinc',2e-5);
end

function capture = receive(cfg,wave)
conn = hil_dso_connect(cfg,wave);
guard = onCleanup(conn.close);
capture = hil_dso_capture(conn,cfg);
end
