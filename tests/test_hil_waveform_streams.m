function tests = test_hil_waveform_streams
%TEST_HIL_WAVEFORM_STREAMS 验证 HIL 分块、同步位及低速目标的射频物理一致性。
%
% 功能说明：
%   用多音、阶跃和零输入校验分块边界，再用软件本振接收低速单点回波，
%   检查拍频、距速估计及 200 MSa/s 参考信号的 PRI 排列。
%
% 输入参数：
%   无。可从仓库根目录运行 runtests('tests/test_hil_waveform_streams.m')。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，各测试可独立执行。

tests = functiontests(localfunctions);
end

function setupOnce(testCase)
repoRoot = fileparts(fileparts(mfilename('fullpath')));
run(fullfile(repoRoot, 'startup_project.m'));
testCase.TestData.cfg = hil_default_config();
end

function test_config_and_plans(testCase)
cfg = testCase.TestData.cfg;
assert(cfg.simCfg.switches.runMode == "both" && ~cfg.tx.saveToDisk);
assert(isequal(cfg.simCfg.targets.R0, [10050;20050]));
assert(isequal(cfg.simCfg.targets.v_Mach, [0.05;0.08]) && all(cfg.simCfg.targets.a_g == 0.1));
assert(isequal(cfg.simCfg.scatterer.modelTypes, @scatterermodel.configs.cfg_ideal_point));
assert(cfg.simCfg.isar.bodyRotationMode == "constantBodyRate" && ...
    isequal(cfg.simCfg.isar.omegaBody_B, [0 0 pi/2]));
custom = hil_default_config(struct('simCfg', struct('targets', struct('targetIndices', 1)), ...
    'awg', struct('markerMode', "none")));
assert(isequal(custom.simCfg.targets.targetIndices, 1) && custom.tx.fsAwgHz == 64e9);
scene = rv_isar_build_scene(custom.simCfg);
for kind = ["isar_rf","rv_rf","isar_if_200m","rv_bb_200m"]
    custom.tx.waveformType = kind;
    plan = hil_plan_waveforms(scene, custom);
    offsets = [plan.chunks.offsetSamples];
    lengths = [plan.chunks.lengthSamples];
    assert(isequal(offsets, [0 cumsum(lengths(1:end-1))]));
    assert(all(mod(lengths, 256) == 0) && all(lengths <= cfg.tx.chunkSamples));
    assert(sum(lengths) == plan.totalSamplesAwg && ~plan.markerEnabled);
    assert(strcmp(plan.dataFormat, 'int8') && plan.estimatedPeakRamMB < 32000);
    assert(plan.paddingSamplesAwg == 0);
    if startsWith(kind, "isar")
        assert(plan.totalSamplesAwg == 2048000000 && plan.numChunks == 125);
    else
        assert(plan.totalSamplesAwg == 76800000 && plan.numChunks == 5);
    end
    if plan.isResampled
        assert(all(mod(offsets, 320) == 0) && all(mod(lengths, 320) == 0));
        assert(isequal(320*[plan.chunks.inputOffsetSamples], offsets));
        assert(isequal(320*[plan.chunks.inputLengthSamples], lengths));
    end
end
bad = struct('tx', struct('waveformType', "rv_bb_200m", 'chunkSamples', 256));
testCase.verifyError(@() hil_default_config(bad), 'hil:ChunkAlignment');
bad.tx.chunkSamples = 321;
testCase.verifyError(@() hil_default_config(bad), 'hil:ChunkAlignment');
testCase.verifyError(@() hil_default_config(struct('tx',struct('fsBasebandHz',1e9))), 'hil:SampleRates');
custom.tx.waveformType = "isar_rf";
custom.tx.chunkSamples = 2048000000;
testCase.verifyError(@() hil_plan_waveforms(scene, custom), 'hil:MemoryBudget');
end

function test_marker_words(testCase)
cfg = testCase.TestData.cfg;
fs = cfg.tx.fsAwgHz;
scene.cfgISAR = struct('Na', 3, 'Ta', 8/fs, 'T', 6/fs);
plan = hil_plan_waveforms(scene, cfg);
cfg.awg.markerPulseWidthSec = 3/fs;
levels = [-1 -0.5 0 0.5 1 -2 2];
data = repmat(levels, 1, 4);
expectedCodes = repmat(int8([-127 -64 0 64 127 -127 127]), 1, 4);
indices = 0:numel(data)-1;
for mode = ["none","ch3","ch3_ch4"]
    cfg.awg.markerMode = mode;
    for offset = [0 1 7 15 23]
        x = data(offset+1:end);
        idx = indices(offset+1:end);
        if mod(offset, 2) == 1
            x = x.';
            idx = idx.';
        end
        [packed,m1,m2,fmt] = hil_build_marker_chunk(x, offset, plan, cfg);
        assert(isequal(size(packed),size(x),size(m1),size(m2)));
        assert(isequal(m1, (mode ~= "none") & (idx < 3)));
        assert(isequal(m2, (mode == "ch3_ch4") & (idx < 24) & (mod(idx,8) < 3)));
        expected = reshape(expectedCodes(offset+1:end), size(x));
        if mode == "none"
            assert(strcmp(fmt,'int8') && isa(packed,'int8') && isequal(packed,expected));
        else
            assert(strcmp(fmt,'int16') && isa(packed,'int16'));
            words = typecast(packed(:), 'uint16');
            low = typecast(uint8(bitand(words, uint16(255))), 'int8');
            assert(isequal(low, expected(:)));
            assert(isequal(logical(bitget(words,9)),m1(:)));
            assert(isequal(logical(bitget(words,10)),m2(:)) && all(words < 1024));
        end
    end
end
cfg.awg.ch4MarkerType = "frame_sync";
[~,m1,m2] = hil_build_marker_chunk(data, 0, plan, cfg);
assert(isequal(m1,m2));
cfg.awg.ch4MarkerType = "pri_sync";
cfg.awg.markerPulseWidthSec = 11/fs;
[~,~,m2] = hil_build_marker_chunk(data, 0, plan, cfg);
assert(isequal(m2,indices < 24));
[one,m1,m2] = hil_build_marker_chunk(-1, 8, plan, cfg);
assert(one == int16(129 + 256 + 512) && m1 && m2);
[empty,m1,m2] = hil_build_marker_chunk(zeros(0,1), plan.totalSamplesAwg, plan, cfg);
assert(isequal(size(empty),[0 1],size(m1),size(m2)));
end

function test_resample_native_equivalence(testCase)
cfg = testCase.TestData.cfg;
cfg.tx.waveformType = "isar_if_200m";
cfg.tx.chunkSamples = 320000;
k = (0:3999).';
x = (0.7*sin(2*pi*k/41) + 0.2*cos(2*pi*k/67)) .* sin(pi*k/3999).^2;
plan = baseband_plan(numel(x), cfg);
stream = hil_stream_resample_to_awg(x.', plan, cfg);
assert(stream.numChunks == 4 && stream.peakScale == max(abs(x))*cfg.tx.peakHeadroom);
reference = resample(x, 320, 1, 10) ./ stream.peakScale;
y = zeros(size(reference));
for j = [4 2 1 3]
    [part,offset,len] = stream.getChunk(j);
    assert(iscolumn(part) && len == numel(part) && offset == (j-1)*320000);
    y(offset+1:offset+len) = part;
end
err = max(abs(y-reference));
assert(err < 1e-11 && max(abs(y)) <= 1);
fprintf('四块共 %d 点，与整段原生 resample 的全长最大绝对误差 %.3g。\n', numel(y), err);
end

function test_resample_tail_and_overshoot(testCase)
cfg = testCase.TestData.cfg;
cfg.tx.waveformType = "rv_bb_200m";
cfg.tx.chunkSamples = 1280;
plan = baseband_plan(49, cfg);
x = [zeros(7,1); ones(12,1); -ones(18,1); zeros(12,1)];
reference = resample(x,320,1,cfg.tx.resampleHalfFilterLen);
assert(max(abs(reference)) > cfg.tx.peakHeadroom);
stream = hil_stream_resample_to_awg(single(x), plan, cfg);
assert(abs(stream.peakScale - max(abs(reference))*cfg.tx.peakHeadroom) < 1e-12);
raw = arrayfun(@(k) stream.getChunk(k), (1:stream.numChunks).', 'UniformOutput', false);
y = vertcat(raw{:});
assert(max(abs(y)) <= 1 && max(abs(y(1:numel(reference))*stream.peakScale-reference)) < 1e-11);
assert(plan.paddingSamplesAwg == 192 && all(y(numel(reference)+1:end) == 0));
silent = hil_stream_resample_to_awg(zeros(size(x)), plan, cfg);
assert(silent.peakScale == 1 && all(silent.getChunk(silent.numChunks) == 0));
end

function test_full_frame_first_block(testCase)
cfg = testCase.TestData.cfg;
cfg.tx.waveformType = "isar_if_200m";
scene.cfgISAR = cfg.simCfg.isar;
plan = hil_plan_waveforms(scene, cfg);
assert(plan.numChunks == 125 && plan.totalSamplesAwg == 2048000000);
% 在隔离的空目录内检查波形函数是否生成文件，测试夹具负责恢复目录。
testCase.applyFixture(matlab.unittest.fixtures.WorkingFolderFixture);
x = zeros(plan.inputSamplesBaseband, 1);
n = (0:51199).';
x(1:numel(n)) = sin(2*pi*n/80) .* sin(pi*n/(numel(n)-1)).^2;
stream = hil_stream_resample_to_awg(x, plan, cfg);
t = tic;
[block,offset,len] = stream.getChunk(1);
elapsedSec = toc(t);
assert(offset == 0 && len == 16384000 && isequal(size(block), [len 1]));
assert(any(block) && max(abs(block)) <= 1);
info = whos('block');
assert(info.bytes == 8*len && info.bytes <= plan.estimatedPeakRamMB*1e6);
t = tic;
[packed,m1,m2] = hil_build_marker_chunk(block, offset, plan, cfg);
packSec = toc(t);
assert(isa(packed,'int16') && numel(packed) == len && nnz(m1) == 64000 && isequal(m1,m2));
files = dir;
assert(all(ismember({files.name}, {'.','..'})), '波形生成或打包在工作目录写入了文件。');
fprintf(['首块 %d 点，重采样 %.3f s，Marker 打包 %.3f s；' ...
    '输出缓冲 %.3f MB，规划工作数组 %.3f MB。\n'], ...
    len, elapsedSec, packSec, info.bytes/1e6, plan.estimatedPeakRamMB);
end

function plan = baseband_plan(inputCount, cfg)
timing = struct('Na', 1, 'Ta', inputCount/cfg.tx.fsBasebandHz, ...
    'T', inputCount/cfg.tx.fsBasebandHz);
scene = struct('cfgRV', timing, 'cfgISAR', timing);
plan = hil_plan_waveforms(scene, cfg);
end

function test_isar_rf_dechirp(testCase)
cfg = low_speed_config(testCase.TestData.cfg);
for mode = ["fastTimeExact","stopAndGo"]
    cfg.simCfg.isar.echoMode = mode;
    scene = rv_isar_build_scene(cfg.simCfg);
    stream = hil_stream_isar_rf(scene, cfg);
    isar = stream.isarScene;
    echo = isarpath_generate_echo(isar);
    [reference, info] = isarpath_dechirp(echo, isar);
    % 本振起点按参考链的高采样时钟量化，再在 64 GSa/s 连续相位上取样。
    startSec = info.quantizedReferenceStartTimeSec;
    lo = @(t) real_lo(t-startSec, isar.cfg);
    assert(all(stream.getChunk(1) == 0) && all(stream.getChunk(stream.numChunks) == 0));
    framePeaks = zeros(isar.cfg.Na,1);
    for p = 1:isar.cfg.Na
        [beatReal, peak] = receive_record(stream, p, isar.NScope, lo);
        measured = signal.keep_positive_frequency(beatReal);
        measured = measured - mean(measured);
        ref = reference.total(p,:);
        [~,m] = max(abs(fft(measured)));
        [~,r] = max(abs(fft(ref)));
        % 固定零时差的复相关保留参考时间原点；独立检查峰值频率。
        rho = real(measured * ref') / (norm(measured)*norm(ref));
        testCase.verifyLessThanOrEqual(abs(m-r), 1);
        testCase.verifyGreaterThan(rho, 0.99);
        testCase.verifyLessThanOrEqual(peak, 1);
        framePeaks(p) = peak;
        fprintf('ISAR %s 脉冲 %d，峰差 %d bin，零延时相关 %.6f。\n', mode, p, m-r, rho);
    end
    testCase.verifyEqual(max(framePeaks), 1/cfg.tx.peakHeadroom, 'AbsTol', 2e-12);
end
end

function test_rv_rf_measurement(testCase)
cfg = low_speed_config(testCase.TestData.cfg);
cfg.tx.normalizationMode = "marginEstimate";
scene = rv_isar_build_scene(cfg.simCfg);
stream = hil_stream_rv_rf(scene, cfg);
wf = stream.wf;
fs = cfg.tx.fsBasebandHz;
testCase.verifyEqual(stream.peakScale, cfg.tx.peakHeadroom, 'AbsTol', 1e-13);
lo = @(t) 2*exp(-1j*2*pi*wf.fc*t);
bb = receive_record(stream, 1, wf.N, lo) * stream.peakScale;
[~,reference] = rvpath_generate_echo(scene.targets, scene.radarState, wf, scene.constants.c);
% 六段分别比较复基带，保留每段载频相位；去掉两端各 16 个滤波过渡点。
for j = 1:numel(wf.delta_tau)
    t0 = wf.delta_tau(j) + 2*scene.truth.R0/scene.constants.c;
    ii = (ceil(t0*fs)+17):(floor((t0+wf.Tr)*fs)-16);
    relativeError = norm(bb(ii)-reference(ii))/norm(reference(ii));
    testCase.verifyLessThan(relativeError, 0.015);
end
pc = rvpath_pulse_compress(bb, wf, scene.switches.rvLfmSpectrumMode);
cfar = rvpath_cfar_peaks(pc, wf);
meas = rvpath_solve_rv(pc, cfar, wf, scene.truth, scene.constants, struct('printSummary', false));
testCase.verifyEqual(meas.matchedCount, 1);
% 单目标首脉冲校准会按真值消除常偏，故验收直接检查校准前的距速。
testCase.verifyLessThan(abs(meas.rangeM-scene.truth.R0), 1);
testCase.verifyLessThan(abs(meas.velocityMps-scene.truth.v_radial0), 1.5);
fprintf('RV 校准前，距离 %.3f m，径向速度 %.3f m/s。\n', meas.rangeM, meas.velocityMps);
end

function test_200m_reference_streams(testCase)
cfg = low_speed_config(testCase.TestData.cfg);
cfg.simCfg.rv.Na = 2;
scene = rv_isar_build_scene(cfg.simCfg);
sig = hil_generate_200m_signals(scene, cfg, struct('which', "both"));
testCase.verifyEqual(sig.rv.complexSignal, sig.rv.rvResult.echoBaseband);
testCase.verifyEqual(sig.isar.complexBeatTotal, sig.isar.isarResult.beat.total);
for kind = ["rv_bb_200m","isar_if_200m"]
    if kind == "rv_bb_200m"
        entry = sig.rv;
        matrix = entry.complexSignal;
        timing = scene.cfgRV;
    else
        entry = sig.isar;
        matrix = entry.complexBeatTotal;
        timing = scene.cfgISAR;
    end
    cfg.tx.waveformType = kind;
    plan = hil_plan_waveforms(scene, cfg);
    testCase.verifyEqual(entry.fsHz, 200e6);
    testCase.verifySize(entry.realSignal, [plan.inputSamplesBaseband 1]);
    rows = reshape(entry.realSignal, round(timing.Ta*entry.fsHz), timing.Na).';
    testCase.verifyEqual(rows(:,1:size(matrix,2)), real(matrix));
    gap = rows(:,size(matrix,2)+1:end);
    assert(~isempty(gap) && all(gap == 0, 'all'));
    stream = hil_stream_resample_to_awg(entry.realSignal, plan, cfg);
    [~,i] = max(abs(entry.realSignal));
    k = floor((i-1)*plan.ratio/plan.chunkSamples)+1;
    [chunk,offset,len] = stream.getChunk(k);
    assert(offset == plan.chunks(k).offsetSamples && mod(len,256) == 0);
    assert(iscolumn(chunk) && numel(chunk) == len && any(chunk) && max(abs(chunk)) <= 1);
end
end

function test_static_overlapping_scatterers(testCase)
cfg = low_speed_config(testCase.TestData.cfg);
cfg.tx.normalizationMode = "marginEstimate";
cfg.simCfg.isar.omegaBody_B = [0 0 0];
cfg.simCfg.targets.R0 = [10050;10080];
cfg.simCfg.targets.v_Mach = [0;0];
cfg.simCfg.targets.a_g = [0;0];
cfg.simCfg.scatterer.modelTypes = {@scatterermodel.configs.cfg_rigid_cross4; ...
    @scatterermodel.configs.cfg_ideal_point};
weights = [1;0.3j;-0.3;0.3];
cfg.simCfg.scatterer.overrides = {struct('alpha0', weights);struct('alpha0', 0.5j)};
scene = rv_isar_build_scene(cfg.simCfg);
stream = hil_stream_isar_rf(scene, cfg);
testCase.verifyEqual(stream.peakScale, (sum(abs(weights))+0.5)*cfg.tx.peakHeadroom, 'AbsTol', 1e-12);
sig = hil_generate_200m_signals(scene, cfg, struct('includeStream', true));
testCase.verifyFalse(isfield(sig, 'rv'));
testCase.verifyEqual(sig.isar.stream.plan.waveformType, "isar_if_200m");
ref = sig.isar.isarResult;
assert(~any(ref.post.valid) && any(abs(sig.isar.complexBeatTotal(:)) > 0));
% 取两个回波的重叠块，在公共 1 GHz 采样时刻逐点比对相干实射频。
fsRatio = cfg.tx.fsAwgHz/ref.scene.fsHighHz;
k = floor(75e-6*cfg.tx.fsAwgHz/cfg.tx.chunkSamples)+1;
[x,offset,len] = stream.getChunk(k);
ii = 0:fsRatio:len-1;
expected = real(ref.echo.total(1, (offset+ii)/fsRatio+1)).';
testCase.verifyLessThan(max(abs(stream.peakScale*x(ii+1)-expected)), 1e-7);
testCase.verifyEqual(stream.getChunk(k), x);
end

function cfg = low_speed_config(cfg)
cfg.simCfg.targets.R0 = 10050;
cfg.simCfg.targets.v_Mach = 0.05;
cfg.simCfg.targets.a_g = 0.1;
cfg.simCfg.targets.motionLosAngleDeg = 0;   % 径向速度即 17 m/s
cfg.simCfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
cfg.simCfg.switches.rvLfmSpectrumMode = 'idealTime';
cfg.simCfg.rv.T = 409.6e-6;
cfg.simCfg.rv.Ta = 420e-6;
cfg.simCfg.isar.Na = 2;
cfg.simCfg.isar.Tr = 20e-6;
cfg.simCfg.isar.T = 100e-6;
cfg.simCfg.isar.Ta = 128e-6;
cfg.simCfg.isar.frequencyBiasHz = 18e6;
cfg.simCfg.isar.postprocess.timeWindowSamples = 4096;
cfg.tx.chunkSamples = 655360;
end

function lo = real_lo(localTime, cfg)
lo = zeros(size(localTime));
active = localTime >= 0 & localTime < cfg.Tr;
t = localTime(active);
lo(active) = cos(2*pi*(cfg.fL*t + 0.5*cfg.kr*t.^2));
end

function [bb, peak] = receive_record(stream, p, nOut, lo)
% 每次处理 2048 个输出点，两侧各取 12 点护卫，覆盖 resample 的 10 点
% 半滤长。独立接收机仅通过 getChunk 读取已归一化的真实射频。
plan = stream.plan;
origin = plan.pulses.offsetSamples(p);
ratio = plan.ratio;
bb = zeros(1, nOut);
peak = 0;
for start = 0:2048:nOut-1
    stop = min(start+2048, nOut);
    left = max(0, start-12);
    right = min(nOut, stop+12);
    a = origin+left*ratio;
    b = origin+right*ratio-1;
    rf = zeros(b-a+1,1);
    for k = floor(a/plan.chunkSamples)+1:floor(b/plan.chunkSamples)+1
        [block,offset,len] = stream.getChunk(k);
        i = max(offset,a);
        j = min(offset+len-1,b);
        rf(i-a+1:j-a+1) = block(i-offset+1:j-offset+1);
    end
    if any(rf)
        peak = max(peak,max(abs(rf)));
        t = ((a-origin:b-origin).')/plan.fsAwgHz;
        filtered = resample(rf.*lo(t), 1, ratio);
        bb(start+1:stop) = filtered(start-left+1:stop-left).';
    end
end
end
