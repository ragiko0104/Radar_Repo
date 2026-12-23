function tests = test_hil_rcs_streaming
%TEST_HIL_RCS_STREAMING 验证 64 GSa/s 流式 FEKO 实射频回波。
%
% 功能说明：
%   用共享工作簿的逐发参考检查六段 RV、ISAR、跨块尾迹和多帧幅度；
%   用单位散射表及独立点目标流验证带内增益和混排相干叠加。
%
% 输入参数：
%   无。通过 runtests('tests/test_hil_rcs_streaming.m') 离线运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组。
tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 加载项目及只读公共库，套件结束时恢复搜索路径。
tc.addTeardown(@path,path);
run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end

function test_workbook_reference_and_chunk_boundaries(tc)
%TEST_WORKBOOK_REFERENCE_AND_CHUNK_BOUNDARIES 检查真实工作簿的逐点精度和跨块尾迹。
cfg = compact_config();
scene = rv_isar_build_scene(cfg.simCfg);
tc.assertTrue(endsWith(scene.targets.metadata.rcs.dataset.sourcePath,'RCS_data.xlsx'));
tc.assertEqual(scene.targets.metadata.rcs.rfSampleRateHz,50e9);
fs = cfg.tx.fsAwgHz;
opts.sceneOptions.tauTxSec = 513.25/fs;
small = hil_stream_composite_rf(scene,cfg,opts);
[ref,starts,stops] = composite_reference(scene,cfg,opts.sceneOptions.tauTxSec);
x = collect(small);
tc.assertEqual(small.plan.fsAwgHz,64e9);
tc.verifyLessThan(starts(1),0);  % 首帧左端截断，其他 RV 子段须保留负时标前沿
tc.verifyGreaterThan(stops(1),starts(2)); % 相邻两段尾迹确实重叠
tc.verifyEqual(small.peakScale,max(abs(ref))*cfg.tx.peakHeadroom,'RelTol',2e-7);
raw = x*small.peakScale;
rvEnd = small.plan.frames.isarOffsetSamples(1);
rvErr = max(abs(raw(1:rvEnd)-ref(1:rvEnd)));
isarErr = max(abs(raw(rvEnd+1:end)-ref(rvEnd+1:end)));
tc.verifyLessThan(rvErr,2e-7*max(abs(ref(1:rvEnd))));
tc.verifyLessThan(isarErr,2e-7*max(abs(ref(rvEnd+1:end))));
cfg.tx.chunkSamples = 65536;
large = hil_stream_composite_rf(scene,cfg,opts);
tc.verifyEqual(large.numChunks,1);
% 每发只与一个块相交。若调度提前读过回波，峰值扫描就会产生额外命中。
stats = large.getRcsCacheStats();
tc.verifyEqual([stats.misses,stats.hits],[numel(starts),0]);
tc.verifyEqual(large.peakScale,small.peakScale);
largeWave = collect(large);
tc.verifyEqual(largeWave,x);
fprintf('FEKO 64 GSa/s: %d samples, %d chunks, 1280 taps, max RF errors RV %.3g / ISAR %.3g, chunk difference %.3g.\n', ...
    numel(x),small.numChunks,rvErr,isarErr,max(abs(largeWave-x)));
end

function test_rcs_cache_and_exact_support(tc)
%TEST_RCS_CACHE_AND_EXACT_SUPPORT 比较十目标跨块缓存及两种调度的完整回波。
cfg = compact_config();
cfg.tx.chunkSamples = 512;
cfg.simCfg.targets.targetIndices = 1:10;
cfg.simCfg.targets.R0 = linspace(0.8,1.2,10).';
cfg.simCfg.targets.v_Mach = (-4:5).' / cfg.simCfg.constants.Mach;
cfg.simCfg.targets.a_g = zeros(10,1);
cfg.simCfg.scatterer.overrides.timeScaleOptions = struct('HalfWidth',13);
% 整点和非整点发射，兼有静止、靠近和远离。只启用两个 ISAR 脉冲。
cfg.simCfg.isar.Tr = 2048.75/cfg.tx.fsAwgHz;
cfg.simCfg.isar.Ta = 5300.5/cfg.tx.fsAwgHz;
scene = rv_isar_build_scene(cfg.simCfg);
opts.targetAmplitude = [zeros(10,6),ones(10,1),1i*ones(10,1)];
exact = hil_stream_composite_rf(scene,cfg,opts);
scan = exact.getRcsCacheStats();
tc.verifyEqual(scan.misses,nnz(opts.targetAmplitude));
tc.verifyGreaterThan(scan.hits,0);
x = collect(exact);
replay = exact.getRcsCacheStats();
tc.verifyEqual(replay.misses,scan.misses);
tc.verifyEqual(replay.hits-scan.hits,scan.misses+scan.hits);
tc.verifyGreaterThan(replay.bytes,0);
tc.verifyEqual(replay.bytes,scan.bytes);
tc.verifyEqual(max(abs(x)),1/cfg.tx.peakHeadroom,'AbsTol',eps);

% marginEstimate 读取公共库实测支撑；两条路径只允许归一化往返的舍入差异。
cfg.tx.normalizationMode = "marginEstimate";
margin = hil_stream_composite_rf(scene,cfg,opts);
ref = collect(margin)*margin.peakScale;
tc.verifyEqual(x*exact.peakScale,ref,'AbsTol',4*eps(max(abs(ref))));
end

function test_rcs_cache_capacity_and_eviction(tc)
%TEST_RCS_CACHE_CAPACITY_AND_EVICTION 核对容量优先级和小缓存回放。
% 功能说明：同一短帧用环境变量保留全部脉冲，再显式限制到仅容纳一发。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
name = 'HIL_RCS_CACHE_MIB';
tc.addTeardown(@setenv,name,getenv(name));
setenv(name,'1.5');
cfg = compact_config();
cfg.tx.chunkSamples = 65536;
scene = rv_isar_build_scene(cfg.simCfg);
cached = hil_stream_composite_rf(scene,cfg);
scan = cached.getRcsCacheStats();
tc.verifyEqual(scan.capacityBytes,1.5*2^20);
expected = collect(cached);
replay = cached.getRcsCacheStats();
tc.verifyEqual(replay.misses,scan.misses);

opts = struct('rcsCacheCapacityBytes',uint32(16384));
limited = hil_stream_composite_rf(scene,cfg,opts);
scan = limited.getRcsCacheStats();
tc.verifyEqual(scan.capacityBytes,16384);
tc.verifyLessThanOrEqual(scan.bytes,scan.capacityBytes);
tc.verifyEqual(collect(limited),expected);
replay = limited.getRcsCacheStats();
tc.verifyGreaterThan(replay.misses,scan.misses);
tc.verifyLessThanOrEqual(replay.bytes,replay.capacityBytes);

setenv(name,'Inf');
auto = hil_stream_composite_rf(scene,cfg,struct('fixedPeakScale',1));
stats = auto.getRcsCacheStats();
tc.verifyGreaterThanOrEqual(stats.capacityBytes,512*2^20);
tc.verifyLessThanOrEqual(stats.capacityBytes,12*2^30);
tc.verifyEqual(mod(stats.capacityBytes,2^20),0);
if ~ispc, tc.verifyEqual(stats.capacityBytes,512*2^20); end
end

function test_rcs_cache_320_pulses(tc)
%TEST_RCS_CACHE_320_PULSES 验证十目标各 32 发可同时驻留。
% 功能说明：用短脉冲隔离条目上限，跨块重读不得增加未命中次数。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
cfg = compact_config();
cfg.tx.chunkSamples = 16384;
cfg.simCfg.targets.targetIndices = 1:10;
cfg.simCfg.targets.R0 = linspace(0.8,1.2,10).';
cfg.simCfg.targets.v_Mach = zeros(10,1);
cfg.simCfg.targets.a_g = zeros(10,1);
cfg.simCfg.isar.Na = 32;
opts = struct('rcsCacheCapacityBytes',320*2^20);
s = hil_stream_isar_rf(rv_isar_build_scene(cfg.simCfg),cfg,opts);
scan = s.getRcsCacheStats();
tc.verifyEqual(scan.misses,320);
tc.verifyGreaterThan(scan.hits,0);
collect(s);
replay = s.getRcsCacheStats();
tc.verifyEqual(replay.misses,scan.misses);
tc.verifyEqual(replay.hits-scan.hits,scan.misses+scan.hits);
end

function test_full_width_rcs_cache(tc)
%TEST_FULL_WIDTH_RCS_CACHE 以十目标两发 100 µs 实际脉宽验证跨块回放不重复合成。
cfg = hil_default_config();
cfg.tx.chunkSamples = 2^21;
cfg.simCfg.targets.R0 = (10:19).';
cfg.simCfg.targets.v_Mach = zeros(10,1);
cfg.simCfg.targets.a_g = zeros(10,1);
cfg.simCfg.scatterer.modelTypes = "rcs_cone";
cfg.simCfg.isar.Na = 2;
cfg.simCfg.isar.frequencyBiasHz = 0; % 短距离夹具的参考窗从实际回波起点开始
cfg.simCfg.isar.Tr = 100e-6;
cfg.simCfg.isar.T = 110e-6;
cfg.simCfg.isar.Ta = cfg.simCfg.isar.T;
s = hil_stream_isar_rf(rv_isar_build_scene(cfg.simCfg),cfg,struct('rcsCacheCapacityBytes',512*2^20));
scan = s.getRcsCacheStats();
tc.verifyEqual(scan.capacityBytes,512*2^20);
% 静止 TIME_SCALE 每发为 6 400 000 个发射点和 1 279 个卷积延伸点。
tc.verifyEqual(scan.bytes,20*4*(6400000+1279));
tc.verifyEqual(scan.misses,20);
peak = 0;
for k = 1:s.numChunks
    peak = max(peak,max(abs(s.getChunk(k))));
end
replay = s.getRcsCacheStats();
tc.verifyEqual(replay.misses,20);
tc.verifyEqual(replay.hits-scan.hits,scan.misses+scan.hits);
tc.verifyEqual(peak,1/cfg.tx.peakHeadroom,'AbsTol',eps);
end

function test_two_frame_peak_modes(tc)
%TEST_TWO_FRAME_PEAK_MODES 对照两帧物理参考检查两种归一化的裕量。
cfg = compact_config();
cfg.tx.frameEpochsSec = [0.4e-6,3.2e-6];
cfg.tx.peakHeadroom = 1.125;
cfg.simCfg.isar.echoMode = "stopAndGo";
scene = rv_isar_build_scene(cfg.simCfg);
% 保留工作簿的复频响与角度变化，放大散射系数以暴露误用四点骨架的峰值上界。
ds = scene.targets.metadata.rcs.dataset;
scene.targets.metadata.rcs.dataset.gainTheta = 1000 * ds.gainTheta;
[ref,~,~] = composite_reference(scene,cfg,0);
tc.assertGreaterThan(max(abs(ref)),4);
for mode = ["exactScan","marginEstimate"]
    cfg.tx.normalizationMode = mode;
    s = hil_stream_composite_rf(scene,cfg);
    x = collect(s);
    tc.verifyEqual(s.frameEpochsSec,cfg.tx.frameEpochsSec(:));
    tc.verifyEqual(x*s.peakScale,ref,'AbsTol',2e-7*max(abs(ref)));
    tc.verifyLessThanOrEqual(max(abs(x)),1/cfg.tx.peakHeadroom + 4*eps);
    tc.verifyEqual(x(s.plan.validSamplesAwg+1:end),zeros(s.plan.paddingSamplesAwg,1));
    if mode == "exactScan"
        tc.verifyEqual(max(abs(x)),1/cfg.tx.peakHeadroom,'AbsTol',4*eps);
    end
    fprintf('FEKO 2 frames %s: peakScale %.9g, normalized peak %.9g.\n', ...
        mode,s.peakScale,max(abs(x)));
end
end

function test_batch_mock_payload(tc)
%TEST_BATCH_MOCK_PAYLOAD 对比双帧批次和单帧尾批的完整模拟上传载荷。
hilCfg = compact_config();
hilCfg.tx.chunkSamples = 1024;
hilCfg.awg.markerPulseWidthSec = 9/hilCfg.tx.fsAwgHz;
allFrameEpochsSec = [0.4e-6,1.5e-6,3.2e-6];
folder = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
sessionDir = folder.Folder; %#ok<NASGU>
framesPerBatch = 2; %#ok<NASGU>
batchIndex = "all"; %#ok<NASGU>
hil_run_multiframe_batch_tx;
tc.verifyEqual(multiframeTxResult.batchTable.numFrames,[2;1]);
scene = rv_isar_build_scene(hilCfg.simCfg);
for b = 1:2
    rows = multiframeTxResult.batchTable(b,:);
    hilCfg.tx.frameEpochsSec = allFrameEpochsSec(rows.firstFrame:rows.lastFrame);
    ref = composite_reference(scene,hilCfg,0);
    upload = multiframeTxResult.uploads{b};
    tc.verifyEqual(upload.peakScale,hilCfg.tx.peakHeadroom*max(abs(ref)),'RelTol',2e-7);
    plan = hil_plan_waveforms(scene,hilCfg);
    words = hil_build_marker_chunk(ref/upload.peakScale,0,plan,hilCfg);
    tc.verifyEqual(upload.mockSnapshot.segmentBytes,typecast(words(:),'uint8'));
end
end

function test_unit_gain_point(tc)
%TEST_UNIT_GAIN_POINT 检查单位散射表对带内理想点回波的增益及相位。
cfg = compact_config();
cfg.simCfg.targets.v_Mach = 0;
cfg.simCfg.targets.R0 = 384*cfg.simCfg.constants.c/(2*cfg.tx.fsAwgHz);
cfg.simCfg.rv.Tr = 80e-9;
cfg.simCfg.rv.T_space = 24e-9;
cfg.simCfg.rv.T = 640e-9;
cfg.simCfg.rv.Ta = cfg.simCfg.rv.T;
cfg.simCfg.isar.Tr = cfg.simCfg.rv.Tr;
cfg.simCfg.isar.T = 140e-9;
cfg.simCfg.isar.Ta = cfg.simCfg.isar.T;
cfg.tx.chunkSamples = 8192;
cfg.simCfg.scatterer.overrides.dataset = struct('frequencyHz',(12e9:50e6:18e9).', ...
    'phiDeg',[0,180],'gain',ones(121,2));
unit = hil_stream_composite_rf(rv_isar_build_scene(cfg.simCfg),cfg);
cfg.simCfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
cfg.simCfg.scatterer.overrides = struct();
point = hil_stream_composite_rf(rv_isar_build_scene(cfg.simCfg),cfg);
y = collect(unit)*unit.peakScale;
p = collect(point)*point.peakScale;
% 有限散射频带使矩形门两端出现振铃。在距两端各半个 FIR 以上逐点比较。
width = round(cfg.simCfg.rv.Tr*cfg.tx.fsAwgHz);
bins = (641:width-640).' + 384 + point.plan.pulses.offsetSamples.';
diff = y(bins)-p(bins);
rmsError = vecnorm(diff)./vecnorm(p(bins));
tc.verifyLessThan(max(rmsError),0.008);
fprintf('Unit-gain in-band relative RMS: RV %.3g, ISAR %.3g.\n', ...
    max(rmsError(1:6)),max(rmsError(7:end)));
end

function test_mixed_order_and_coherent_amplitude(tc)
%TEST_MIXED_ORDER_AND_COHERENT_AMPLITUDE 检查两种排列的逐脉冲相干幅度。
check_mixed_stream(tc,@scatterermodel.configs.cfg_ideal_point);
end

function test_zxt4_and_rcs(tc)
%TEST_ZXT4_AND_RCS 比较独立 ZXT4、RCS 与混合流的逐样点相干和。
check_mixed_stream(tc,@scatterermodel.configs.cfg_legacy_ZXT4);
end

function check_mixed_stream(tc,model)
%CHECK_MIXED_STREAM 核对几何散射体与 RCS 混排时的叠加和归一化。
cfg = compact_config();
cfg.tx.chunkSamples = 1024;
cfg.simCfg.targets.targetIndices = [1 2];
cfg.simCfg.targets.R0 = [1;1.003];
cfg.simCfg.targets.v_Mach = [0;0];
cfg.simCfg.targets.a_g = [0;0];
cfg.simCfg.scatterer.modelTypes = {model;"rcs"};
amp = [1,-1i,0,1,2,0,1,-1; 2i,3,1,0,-1,1,2,-1i];
scene = rv_isar_build_scene(cfg.simCfg);
s = hil_stream_composite_rf(scene,cfg,struct('targetAmplitude',amp));
raw = collect(s)*s.peakScale;
reference = zeros(size(raw));
for m = 1:2
    singleCfg = cfg.simCfg;
    singleCfg.targets.targetIndices = m;
    singleCfg.scatterer.modelTypes = cfg.simCfg.scatterer.modelTypes{m};
    one = hil_stream_composite_rf(rv_isar_build_scene(singleCfg),cfg,struct('targetAmplitude',amp(m,:)));
    reference = reference + collect(one)*one.peakScale;
end
tol = 8*eps(max(abs(reference)));
tc.verifyEqual(raw,reference,'AbsTol',tol);
cfg.simCfg.targets.targetIndices = [2 1];
cfg.simCfg.scatterer.modelTypes = flipud(cfg.simCfg.scatterer.modelTypes);
cfg.tx.normalizationMode = "marginEstimate";
s = hil_stream_composite_rf(rv_isar_build_scene(cfg.simCfg),cfg,struct('targetAmplitude',flipud(amp)));
x = collect(s);
tc.verifyLessThanOrEqual(max(abs(x)),1);
tc.verifyEqual(x*s.peakScale,reference,'AbsTol',tol);
fprintf('Mixed %s/FEKO: max RF error %.3g, reversed order %.3g.\n', ...
    func2str(model),max(abs(raw-reference)),max(abs(x*s.peakScale-reference)));
end

function cfg = compact_config()
%COMPACT_CONFIG 创建 64 GSa/s、单目标、短脉宽的离线台架配置。
cfg = hil_default_config();
fs = cfg.tx.fsAwgHz;
cfg.awg.useMock = true;
cfg.dso.useMock = true;
cfg.tx.waveformType = "composite_rf";
cfg.tx.chunkSamples = 256;
cfg.tx.frameEpochsSec = 0.4e-6;
cfg.tx.rvIsarGapSec = 768/fs;
cfg.tx.interFrameGapSec = 973/fs;
cfg.simCfg.targets.targetIndices = 1;
cfg.simCfg.targets.R0 = 1;
cfg.simCfg.targets.v_Mach = 4/cfg.simCfg.constants.Mach;
cfg.simCfg.targets.a_g = 0;
cfg.simCfg.scatterer.modelTypes = "rcs_cone";
cfg.simCfg.rv.fc = 15e9;
cfg.simCfg.rv.Na = 1;
cfg.simCfg.rv.Tr = 1280/fs;
cfg.simCfg.rv.T_space = 256.25/fs;
cfg.simCfg.rv.T = 12000/fs;
cfg.simCfg.rv.Ta = 12800/fs;
cfg.simCfg.isar.Na = 2;
cfg.simCfg.isar.Tr = 2048/fs;
cfg.simCfg.isar.T = 5000/fs;
cfg.simCfg.isar.Ta = 5300/fs;
cfg.simCfg.isar.fL = 13e9;
cfg.simCfg.isar.fH = 17e9;
cfg.simCfg.isar.frequencyBiasHz = 0;
cfg.simCfg.isar.omegaBody_B = [0,0,30000];
end

function x = collect(stream)
%COLLECT 逆序读取分块流并按绝对偏移拼接 double 列向量。
x = zeros(stream.plan.totalSamplesAwg,1);
for k = stream.numChunks:-1:1
    [v,offset,len] = stream.getChunk(k);
    assert(offset == (k-1)*stream.plan.chunkSamples && mod(len,256)==0 && ...
        isequal(size(v),[len,1]) && isreal(v) && isa(v,'double'));
    x(offset+1:offset+len) = v;
end
end

function [ref,starts,stops] = composite_reference(scene,cfg,tauTx)
%COMPOSITE_REFERENCE 独立枚举六段 RV 和 ISAR 发射，在整段记录上叠加回波。
% 输入参数：scene、cfg 为单目标场景和 HIL 配置，tauTx 为 ISAR 发射偏移 (s)。
% 输出参数：ref 为未归一化实射频列向量，starts、stops 为分量数×帧数的零基支撑。
fs = cfg.tx.fsAwgHz;
rv = rvpath_derive_waveform(scene.cfgRV);
s = scene.cfgISAR;
target = isar_apply_micro_motion(scene.targets,s);
isarStart = rv.Na*rv.Ta + cfg.tx.rvIsarGapSec;
frameWidth = isarStart + s.Na*s.Ta;
epochs = cfg.tx.frameEpochsSec;
n = round((numel(epochs)*frameWidth + (numel(epochs)-1)*cfg.tx.interFrameGapSec)*fs);
ref = zeros(ceil(n/256)*256,1);
txLocal = [rv.delta_tau, isarStart+(0:s.Na-1)*s.Ta+tauTx];
epochLocal = [rv.delta_tau, isarStart+(0:s.Na-1)*s.Ta];
width = [repmat(rv.Tr,1,6),repmat(s.Tr,1,s.Na)];
f0 = [rv.fc+rv.f0_v,repmat(s.fL,1,s.Na)];
f1 = [rv.fc+rv.f1_v,repmat(s.fH,1,s.Na)];
starts = zeros(numel(txLocal),numel(epochs));
stops = starts;
for frame = 1:numel(epochs)
    frameOffset = round((frame-1)*(frameWidth+cfg.tx.interFrameGapSec)*fs);
    for j = 1:numel(txLocal)
        [gain,motion] = rcs_eval_aspect_gain(target,scene.radarState,epochs(frame)+epochLocal(j));
        motion.cMps = scene.constants.c;
        req = struct('fsHz',fs,'pulseWidthSec',width(j),'f0Hz',f0(j),'f1Hz',f1(j));
        % 夹具中所有发射时刻都在 1/4 AWG 栅格上，以精确整数构造参考时标。
        quarter = round(4*txLocal(j)*fs);
        firstTx = ceil(quarter/4);
        if mod(quarter,4) ~= 0
            t = ((firstTx:firstTx+round(width(j)*fs)-1).'-quarter/4)/fs;
            req.txPulse = cos(2*pi*(f0(j)*t + (f1(j)-f0(j))/(2*width(j))*t.^2));
        end
        model = target.metadata.rcs.intraPulseModel;
        if j>6 && s.echoMode=="stopAndGo", model = "FROZEN"; end
        opts = struct('ReturnSparsePulses',true,'IntraPulseModel',model);
        [e,info] = radar.echo_generate_rcs_lfm(target.metadata.rcs.dataset.frequencyHz,gain,motion,req,opts);
        assert(info.tapCount==1280);
        idx = frameOffset + firstTx + (info.firstSample:info.lastSample).';
        valid = idx>=1 & idx<=n;
        ref(idx(valid)) = ref(idx(valid)) + double(e.pulses{1}(valid));
        starts(j,frame) = idx(1)-1;
        stops(j,frame) = idx(end)-1;
    end
end
end
