function tests = test_hil_composite_multiframe
%TEST_HIL_COMPOSITE_MULTIFRAME 验证复合帧规划、UXR 定标和跨历元双链回环。
%
% 功能说明：
%   用低速双目标和离轴散射点验证物理历元、播放位置、微动和实测先验。
%   完整时序用于 Marker 及分机箱测试，射频回环使用四脉冲紧凑采集。
%
% 输入参数：
%   无，通过 runtests('tests/test_hil_composite_multiframe.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，仪器接口均在内存中运行。

tests = functiontests(localfunctions);
end

function setupOnce(tc)
run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
tc.TestData.cfg = bench_config();
end

function test_composite_and_multiframe_plan_and_markers(tc)
cfg = hil_default_config();
cfg.tx.waveformType = "composite_rf";
scene = rv_isar_build_scene(cfg.simCfg);
for count = 1:2
    cfg.tx.frameEpochsSec = (0:count-1)*1.9;
    plan = hil_plan_waveforms(scene,cfg);
    tc.verifyEqual(plan.durationSec,count*0.0332,'AbsTol',1e-14);
    tc.verifyEqual(plan.frames.epochSec,cfg.tx.frameEpochsSec(:));
    fs = plan.fsAwgHz;
    starts = (0:count-1).'*round(0.0332*fs);
    tc.verifyEqual(plan.frames.offsetSamples,starts);
    tc.verifyEqual(plan.frames.isarOffsetSamples,starts+round(0.0012*fs));
    tc.verifyEqual(plan.frames.endExclusiveSamples,starts+round(0.0332*fs));
    tc.verifyEqual(strlength(plan.awgMemoryWarning)>0,count==2);
    rvTimes = (0:5).'*(cfg.simCfg.rv.Tr+cfg.simCfg.rv.T_space);
    pulseOffsets = round([rvTimes; 0.0012+(0:31).'*0.001]*fs);
    expected = reshape(pulseOffsets+starts.',[],1);
    tc.verifyEqual(plan.pulses.offsetSamples,expected);
    tc.verifyEqual(plan.pulses.frameIndex,reshape(repelem(1:count,38),[],1));
    tc.verifyEqual(plan.pulses.segmentKind,repmat([repmat("rv",6,1);repmat("isar",32,1)],count,1));
    width = round(cfg.awg.markerPulseWidthSec*fs);
    for at = expected.'
        [~,ch3,ch4] = hil_build_marker_chunk([0 0],at+width-1,plan,cfg);
        tc.verifyEqual(ch3,[ismember(at,starts),false]);
        tc.verifyEqual(ch4,[true,false]);
        [~,ch3,ch4] = hil_build_marker_chunk(0,at,plan,cfg);
        tc.verifyEqual(ch3,ismember(at,starts));
        tc.verifyTrue(ch4);
    end
end
end

function test_dso_byte_and_word_high_rate_mock(tc)
cfg = hil_default_config();
cfg.dso.useMock = true;
cfg.dso.readChunkSamples = 17;
cfg.tx.waveformType = "composite_rf";
cfg.tx.frameEpochsSec = [0,1.9];
wave = struct('voltageV',0.4*sin((0:65).'*0.31)+0.1,'yorg',0.1,'yref',-2);
for rate = [1e9,40e9,50e9,64e9,80e9,128e9]
    cfg.dso.sampleRateHz = rate;
    for format = ["BYTE","WORD"]
        cfg.dso.waveformFormat = format;
        c = receive(cfg,wave);
        tc.verifyClass(c.voltageV,'single');
        tc.verifyEqual(c.sampleRateHz,rate,'RelTol',1e-14);
        tc.verifyEqual(c.preamble.format,2*double(format=="WORD"));
        tc.verifyLessThanOrEqual(max(abs(double(c.voltageV)-wave.voltageV)),c.preamble.yinc/2+3e-8);
        tc.verifyTrue(any(c.scpiLog==":WAVeform:FORMat "+format));
        tc.verifyEqual(any(contains(c.scpiLog,"BYTeorder")),format=="WORD");
        tc.verifyTrue(any(c.scpiLog==":TIMebase:RANGe 0.03652"));
        tc.verifyEqual(sum(startsWith(c.scpiLog,":WAVeform:DATA?")),4);
    end
end
% 仪器手册的 BYTE 编号为 1。重放真实头编号，验证饱和边界及带符号单字节。
cfg.dso.waveformFormat = "BYTE";
wave = struct('voltageV',[-150;-1;0;1;150],'yinc',1);
conn = hil_dso_connect(cfg,wave);
guard = onCleanup(conn.close);
query = conn.query;
conn.query = @(cmd) hardware_byte_reply(query,cmd);
cfg.dso.useMock = false;
c = hil_dso_capture(conn,cfg);
tc.verifyEqual(c.preamble.format,1);
tc.verifyEqual(c.voltageV,single([-127;-1;0;1;127]));
end

function reply = hardware_byte_reply(query,cmd)
reply = query(cmd);
if strcmpi(cmd,':WAVeform:PREamble?'), reply = regexprep(reply,'^0,','1,'); end
end

function test_rf_direct_composite_loopback(tc)
cfg = tc.TestData.cfg;
cfg.tx.waveformType = "composite_rf";
cfg.dso.sampleRateHz = 64e9;
cfg.dso.waveformFormat = "BYTE";
cfg.tx.rvIsarGapSec = 2e-6;
cfg.tx.interFrameGapSec = 5e-6;
cfg.tx.frameEpochsSec = [0,1.9];
scene = rv_isar_build_scene(cfg.simCfg);
stream = hil_stream_composite_rf(scene,cfg);
v = zeros(stream.plan.rawSamplesAwg,1,'single');
for k = 1:stream.numChunks
    [x,start,len] = stream.getChunk(k);
    len = min(len,numel(v)-start);
    v(start+1:start+len) = x(1:len);
end
full = receive(cfg,struct('voltageV',v));
secondStart = stream.plan.frames.offsetSamples(2);
last = stream.plan.frames.endExclusiveSamples(1);
selected = struct('frameIndex',2);
fromFull = hil_process_rf_direct_capture(full,scene,[],cfg,selected);
verify_rv(tc,fromFull);
verify_focus(tc,fromFull);
tc.verifyEqual(fromFull.frameEpochSec,1.9);
tc.verifyEqual(round(fromFull.frameStartSec*stream.plan.fsAwgHz),secondStart);
tc.verifyEqual(fromFull.sceneRv.truth.R0,[1500;4650]+1.9*[17;25],'AbsTol',1e-8);
% 长记录在所选帧首触发，尾部多采一个帧长。显式标志优先于长度推断。
triggered = full;
triggered.voltageV = [full.voltageV(secondStart+1:end);zeros(last,1,'single')];
selected.captureStartsAtFrame = true;
fromTrigger = hil_process_rf_direct_capture(triggered,scene,[],cfg,selected);
tc.verifyEqual(fromTrigger.frameStartSec,0);
tc.verifyEqual(fromTrigger.rv.echoBaseband,fromFull.rv.echoBaseband,'AbsTol',1e-8);
tc.verifyEqual(fromTrigger.isar.beat.total,fromFull.isar.beat.total,'AbsTol',1e-7);
c = full;
c.voltageV = full.voltageV(1:last);
opts = struct('compositeSliceMode',"both");
r = hil_process_rf_direct_capture(c,scene,[],cfg,opts);
verify_rv(tc,r);
verify_focus(tc,r);
[~,expected] = rvpath_generate_echo(r.sceneRv.targets,r.sceneRv.radarState, ...
    stream.rvWf,r.sceneRv.constants.c);
relativeError = norm(stream.peakScale*r.rv.echoBaseband-expected)/norm(expected);
tc.verifyLessThan(relativeError,0.035);
tc.verifyEqual(r.priorSource,"rvMeasurement");
dt = stream.plan.rvDurationSec+cfg.tx.rvIsarGapSec;
m = r.rv.measurement;
tc.verifyEqual(r.priorMotion.rangeM,m.calibratedRangeM(1,:).'+dt*m.calibratedVelocityMps(1,:).');
tc.verifyEqual(r.priorMotion.velocityMps,m.calibratedVelocityMps(1,:).');
tc.verifyEqual(r.isar.scene.priorRangeM,r.priorMotion.rangeM);
tc.verifyEqual(r.sceneIsar.truth.epochSec,dt);
tc.verifyEqual(r.isar.motion.mode,"coneSwingSpin");
golden = isarpath_run(r.sceneIsar,r.priorMotion);
verify_image_peaks(tc,r.isar,golden);

% 不同输入时钟对应的抽取比不能改变复包络幅度、物理时标或主峰位置。
for rate = [40e9,50e9,80e9,128e9]
    [up,down] = rat(rate/c.sampleRateHz);
    converted = struct('sampleRateHz',rate,'voltageV',resample(c.voltageV,up,down));
    replay = hil_process_rf_direct_capture(converted,scene,[],cfg);
    verify_rv(tc,replay);
    verify_focus(tc,replay);
    verify_image_peaks(tc,replay.isar,golden);
    tc.verifyLessThan(norm(stream.peakScale*replay.rv.echoBaseband-expected)/norm(expected),0.035);
end
% 无 RV 回波时仍应使用本帧 ISAR 真值正常成像。
muted = c;
muted.voltageV(1:round(stream.plan.rvDurationSec*c.sampleRateHz)) = 0;
fallback = hil_process_rf_direct_capture(muted,scene,[],cfg,opts);
tc.verifyEqual(fallback.rv.measurement.matchedCount,0);
tc.verifyEqual(fallback.priorSource,"truth");
tc.verifyEqual(fallback.priorMotion.rangeM,fallback.sceneIsar.truth.R0);
verify_focus(tc,fallback);

% 第二个回波位于首目标本振窗外，单本振重放可独立检查显式先验和脚本调度。
cfg.rx.loMode = "shared_lo";
cfg.rx.sharedBeatOffsetHz = 20e6;
cfg.simCfg.targets.targetIndices = 1;
one = rv_isar_build_scene(cfg.simCfg);
shared = dispatch(cfg,one,c,"isar");
tc.verifyTrue(shared.isar.post.valid);
tc.verifyEqual(shared.priorSource,"truth");
tc.verifyEqual(shared.isar.hilLoInfo.effectiveBeatOffsetHz,20e6,'AbsTol',1e-5);
prior = struct('rangeM',r.priorMotion.rangeM(1),'velocityMps',r.priorMotion.velocityMps(1));
shared = hil_process_rf_direct_capture(c,one,prior,cfg,struct('compositeSliceMode',"isar_only"));
tc.verifyEqual(shared.priorSource,"supplied");
tc.verifyEqual(shared.priorMotion,prior);
badRate = c;
badRate.sampleRateHz = 40.1e9;
tc.verifyError(@()hil_process_rf_direct_capture(badRate,scene,[],cfg,opts),'hil:RfCaptureRate');
end

function test_separate_chassis_1g_and_200m_slice_loopback(tc)
cfg = tc.TestData.cfg;
cfg.simCfg.rv.T = 1.2e-3;
cfg.simCfg.rv.Ta = 1.2e-3;
cfg.simCfg.isar.Ta = 32e-3/cfg.simCfg.isar.Na;
scene = rv_isar_build_scene(cfg.simCfg);
sig = hil_generate_200m_signals(scene,cfg);
v = single(sig.composite.realSignal);
tc.assertNumElements(v,round(0.0332*200e6));
for rate = [1e9,200e6]
    c = struct('sampleRateHz',rate,'voltageV',v);
    if rate == 1e9, c.voltageV = resample(v,5,1); end
    split = round(1.2e-3*rate);
    cfg.rx.compositeSliceMode = "rv_only";
    r = dispatch(cfg,scene,c);
    tc.verifyFalse(r.ranISAR);
    verify_rv(tc,r);
    cfg.rx.compositeSliceMode = "isar_only";
    s = dispatch(cfg,scene,c);
    tc.verifyFalse(s.ranRV);
    verify_focus(tc,s);
    tc.verifyEqual(s.isar.hilPreprocess.segmentOffsetSec,1.2e-3);
    verify_image_peaks(tc,s.isar,sig.composite.frames.isarResult);
    % 大直流污染另一段，所选段的全部复数样本仍须逐点一致。
    altered = c;
    altered.voltageV(1:split) = 100;
    p = hil_preprocess_dso_capture(altered,s.sceneIsar,cfg,struct('segmentOffsetSec',1.2e-3));
    tc.verifyEqual(p.frameMatrix,s.isar.beat.total);
    altered = c;
    altered.voltageV(split+1:end) = -100;
    cfg.rx.compositeSliceMode = "rv_only";
    p = hil_preprocess_dso_capture(altered,r.sceneRv,cfg);
    tc.verifyEqual(p.frameMatrix,r.rv.echoBaseband);
end
cfg.rx.compositeSliceMode = "both";
tc.verifyError(@()hil_preprocess_dso_capture(c,scene,cfg),'hil:AmbiguousSlice');
end

function test_dual_frame_epoch_progression(tc)
cfg = tc.TestData.cfg;
cfg.simCfg.isar.bodyRotationMode = "coneSpin";
cfg.tx.frameEpochsSec = [0,1.9];
cfg.tx.rvIsarGapSec = 3e-6;
cfg.tx.interFrameGapSec = 7e-6;
scene = rv_isar_build_scene(cfg.simCfg);
sig = hil_generate_200m_signals(scene,cfg);
c = struct('sampleRateHz',200e6,'voltageV',single(sig.composite.realSignal));
offset = scene.cfgRV.Na*scene.cfgRV.Ta+cfg.tx.rvIsarGapSec;
frameDur = offset+scene.cfgISAR.Na*scene.cfgISAR.Ta;
for idx = 1:2
    cfg.rx.frameIndex = idx;
    [r,tables] = dispatch(cfg,scene,c,"both",true,idx==1);
    tc.verifyTrue(isfield(tables,'rv') && isfield(tables,'image'));
    epoch = (idx-1)*1.9;
    tc.verifyEqual(r.frameIndex,idx);
    tc.verifyEqual(r.frameEpochSec,epoch);
    tc.verifyEqual(r.frameStartSec,(idx-1)*(frameDur+cfg.tx.interFrameGapSec),'AbsTol',1e-15);
    tc.verifyEqual(r.sceneRv.truth.R0,[1500;4650]+epoch*[17;25],'AbsTol',1e-8);
    tc.verifyEqual(r.sceneIsar.truth.R0,[1500;4650]+(epoch+offset)*[17;25],'AbsTol',1e-8);
    tc.verifyEqual(r.sceneIsar.truth.v_radial0,[17;25],'AbsTol',1e-9);
    tc.verifyEqual(r.isar.scene.pulseTimeSec(1),epoch+offset);
    tc.verifyEqual(r.isar.motion.mode,"coneSpin");
    verify_rv(tc,r);
    verify_focus(tc,r);
    verify_image_peaks(tc,r.isar,sig.composite.frames(idx).isarResult);
end
% 只下载第 20 帧时：相同物理历元，采集坐标中的段首回到零。
first = round(r.frameStartSec*c.sampleRateHz);
c.voltageV = c.voltageV(first+1:end);
s = dispatch(cfg,scene,c,"both");
tc.verifyEqual(s.frameStartSec,0);
tc.verifyEqual(s.sceneRv.truth,r.sceneRv.truth);
tc.verifyEqual(s.rv.echoBaseband,r.rv.echoBaseband);
tc.verifyEqual(s.isar.beat.total,r.isar.beat.total);
end

function verify_rv(tc,r)
tc.assertTrue(r.ranRV);
m = r.rv.measurement;
tc.assertEqual(m.matchedCount,2);
tc.verifyLessThan(max(abs(m.rangeM(1,:).'-r.sceneRv.truth.R0)),1);
tc.verifyLessThan(max(abs(m.calibratedVelocityMps(1,:).'-r.sceneRv.truth.v_radial0)),1);
end

function verify_focus(tc,r)
tc.assertTrue(r.ranISAR && all(r.isar.post.valid));
[~,q] = assess_isar_image(r.isar);
tc.verifyTrue(all(isfinite(q.ImageEntropyNormalized)));
tc.verifyLessThan(max(q.ImageEntropyNormalized),0.80);
end

function verify_image_peaks(tc,actual,golden)
for k = 1:2
    a = actual.post.image{k};
    b = golden.post.image{k};
    [~,i] = max(a(:));
    [~,j] = max(b(:));
    [ar,ac] = ind2sub(size(a),i);
    [br,bc] = ind2sub(size(b),j);
    tc.verifyLessThanOrEqual(abs(ar-br),1);
    tc.verifyLessThanOrEqual(abs(ac-bc),1);
end
end

function cfg = bench_config()
cfg = hil_default_config();
cfg.dso.useMock = true;
cfg.tx.waveformType = "composite_200m";
cfg.tx.normalizationMode = "marginEstimate";
cfg.tx.chunkSamples = 512000;
cfg.simCfg.targets.R0 = [1500;4650];
cfg.simCfg.targets.v_Mach = [17;25]/cfg.simCfg.constants.Mach;
cfg.simCfg.targets.motionLosAngleDeg = 0;
cfg.simCfg.targets.a_g = [0;0];
cfg.simCfg.scatterer.modelTypes = @scatterermodel.configs.cfg_rigid_cross4;
cfg.simCfg.scatterer.overrides = struct('points_B',[0.03,0,0.02],'alpha0',1);
cfg.simCfg.rv.Tr = 14e-6;
cfg.simCfg.rv.T_space = 1e-6;
cfg.simCfg.rv.T = 124e-6;
cfg.simCfg.rv.Ta = 128e-6;
cfg.simCfg.isar.bodyRotationMode = "coneSwingSpin";
cfg.simCfg.isar.Na = 4;
cfg.simCfg.isar.Tr = 8e-6;
cfg.simCfg.isar.T = 44e-6;
cfg.simCfg.isar.Ta = 48e-6;
cfg.simCfg.isar.fH = cfg.simCfg.isar.fL+480e6;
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

function c = receive(cfg,wave)
conn = hil_dso_connect(cfg,wave);
guard = onCleanup(conn.close);
c = hil_dso_capture(conn,cfg);
end

function [out,tables] = dispatch(hilCfg,scene,dsoCapture,rxChain,doAssess,doPlot) %#ok<INUSD>
if nargin < 6, doPlot = false; end %#ok<NASGU>
if nargin < 5, doAssess = false; end %#ok<NASGU>
if nargin < 4, rxChain = []; end %#ok<NASGU>
hil_run_process_assess;
out = result;
tables = hilTables;
end
