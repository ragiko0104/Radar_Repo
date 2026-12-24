function tests = test_rcs_rv_isar_integration
%TEST_RCS_RV_ISAR_INTEGRATION 验证散射表数据、逐脉冲低速回波与 RV/ISAR 链路。
%
% 功能说明：
%   检查数据归一化、视角插值、缓存、理想点对照、共享表三种运行模式、混排及延迟契约。
%
% 输入参数：
%   无。使用 runtests 运行此文件。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，数据与链路测试用例。
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
root = fileparts(fileparts(mfilename('fullpath')));
testCase.addTeardown(@path, path);
run(fullfile(root, 'startup_project.m'));
end

function test_memory_unit_gain(testCase)
input = struct('frequencyHz', 12e9:50e6:18e9, 'phiDeg', 33:0.2:57, ...
    'gain', ones(121, 121, 'single'));
ds = rcs_load_dataset(input);
verifyEqual(testCase, ds.frequencyHz, input.frequencyHz.');
verifyEqual(testCase, ds.phiDeg, input.phiDeg.');
verifyEqual(testCase, ds.gainTheta, complex(ones(121)));
verifyClass(testCase, ds.gainTheta, 'double');
verifyEqual(testCase, ds.gainPhi, complex(zeros(121)));
verifyEqual(testCase, ds.sourcePath, "");
verifyEqual(testCase, ds.geometry, struct('lengthM', 0.900, 'baseRadiusM', 0.233, ...
    'noseRadiusM', 0.026, 'origin', "baseCenter"));
end

function test_memory_dimensions_and_validation(testCase)
theta = complex([1, 2, 3; 4, 5, 6], [7, 8, 9; 1, 2, 3]);
input = struct('frequencyHz', [12e9, 12.05e9], 'phiDeg', [33, 34, 35], ...
    'gainTheta', theta, 'gainPhi', -1i .* theta);
ds = rcs_load_dataset(input);
verifyEqual(testCase, ds.gainTheta, theta);
verifyEqual(testCase, ds.gainPhi, -1i .* theta);
bad = input;
bad.gainTheta = theta.';
verifyError(testCase, @() rcs_load_dataset(bad), 'RV_ISAR_Path:InvalidRcsGain');
bad = input;
bad.gainPhi(1) = NaN;
verifyError(testCase, @() rcs_load_dataset(bad), 'RV_ISAR_Path:InvalidRcsGain');
bad = input;
bad.phiDeg = [35, 34, 33];
verifyError(testCase, @() rcs_load_dataset(bad), 'RV_ISAR_Path:InvalidRcsAxes');
end

function test_shared_workbook(testCase)
entry = which('radar.echo_generate_rcs_lfm');
pathToSheet = fullfile(fileparts(fileparts(fileparts(entry))), ...
    'docs', 'rcs_data', 'RCS_data.xlsx');
ds = rcs_load_dataset();
verifyEqual(testCase, ds.sourcePath, string(pathToSheet));
verifyEqual(testCase, rcs_load_dataset(pathToSheet), ds);
verifyEqual(testCase, rcs_load_dataset(""), ds);
verifyEqual(testCase, ds.frequencyHz, (12e9:50e6:18e9).');
verifyEqual(testCase, ds.phiDeg, (33:0.2:57).');
verifySize(testCase, ds.gainTheta, [121, 121]);
verifySize(testCase, ds.gainPhi, [121, 121]);
tbl = readtable(pathToSheet, 'VariableNamingRule', 'preserve');
% 用不对称的频率、角度索引独立定位原始行，捕获方阵转置和共轭错误。
freqIdx = [1; 2; 88; 121];
angleIdx = [121; 67; 23; 1];
row = (freqIdx - 1) .* 121 + angleIdx;
element = sub2ind([121, 121], freqIdx, angleIdx);
verifyEqual(testCase, ds.gainTheta(element), sqrt(4*pi) .* ...
    complex(tbl.('Re(Etheta)')(row), tbl.('Im(Etheta)')(row)));
verifyEqual(testCase, ds.gainPhi(element), sqrt(4*pi) .* ...
    complex(tbl.('Re(Ephi)')(row), tbl.('Im(Ephi)')(row)));
verifyEqual(testCase, abs(ds.gainTheta(element)).^2, tbl.('RCS(theta)')(row), ...
    'RelTol', 2e-7);
end

function test_scatterer_aligned_grid(testCase)
%TEST_SCATTERER_ALIGNED_GRID 验证默认视角插值在全部原始格点还原复增益。
% 功能说明：按 1°/s 扫描工作簿的 121 个视角，逐频点检查幅度和相位。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
ds = rcs_load_dataset();
[target, radarState] = aspect_scan(ds);
verifyEqual(testCase, target.metadata.rcs.aspectInterpMethod, "scattererAligned");
[gain, kin] = rcs_eval_aspect_gain(target, radarState, 33:0.2:57);
verifyEqual(testCase, kin.phiDeg, ds.phiDeg, 'AbsTol', 1e-12);
verifyLessThan(testCase, max(abs(gain - ds.gainTheta), [], 'all'), 1e-12);
end

function test_scatterer_aligned_unit_gain(testCase)
%TEST_SCATTERER_ALIGNED_UNIT_GAIN 验证零距离散射在大跨度插值下保持恒等。
% 功能说明：只保留 33° 和 57° 两列单位频响，在 45° 检查复增益。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
ds = struct('frequencyHz', 12e9:50e6:18e9, 'phiDeg', [33,57], 'gain', ones(121,2));
[target, radarState] = aspect_scan(ds);
gain = rcs_eval_aspect_gain(target, radarState, 45);
verifySize(testCase, gain, [121,1]);
verifyLessThan(testCase, max(abs(gain - 1)), 1e-12);
end

function test_scatterer_aligned_midpoints(testCase)
%TEST_SCATTERER_ALIGNED_MIDPOINTS 检查原表 0.2° 间隔内的近反相衰落。
% 功能说明：以相邻两格的平均功率为参考，逐频点检查中点低于参考 12 dB 的情况。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
ds = rcs_load_dataset();
[target, radarState] = aspect_scan(ds);
querySec = (ds.phiDeg(1:end-1) + ds.phiDeg(2:end)) / 2;
gain = rcs_eval_aspect_gain(target, radarState, querySec);
left = ds.gainTheta(:,1:end-1);
right = ds.gainTheta(:,2:end);
threshold = 10^(-12/10) * (abs(left).^2 + abs(right).^2) / 2;
verifyTrue(testCase, any(abs((left + right) / 2).^2 < threshold, 'all'));
verifyTrue(testCase, all(abs(gain).^2 >= threshold, 'all'));
end

function test_scatterer_aligned_held_out_angles(testCase)
%TEST_SCATTERER_ALIGNED_HELD_OUT_ANGLES 用真实工作簿的留出角验证 RV 功率与 ISAR 相干性。
% 功能说明：只用奇数列建 0.4° 表，以偶数列为真值，按视角统计窄带功率和宽带距离像误差。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
ds = rcs_load_dataset();
coarse = struct('frequencyHz', ds.frequencyHz, 'phiDeg', ds.phiDeg(1:2:end), ...
    'gainTheta', ds.gainTheta(:,1:2:end));
querySec = ds.phiDeg(2:2:end);
truth = ds.gainTheta(:,2:2:end);
[target, radarState] = aspect_scan(coarse, "scattererAligned");
aligned = rcs_eval_aspect_gain(target, radarState, querySec);
linearTarget = aspect_scan(coarse, "complexLinear");
linear = rcs_eval_aspect_gain(linearTarget, radarState, querySec);

rv = ds.frequencyHz >= 12.50e9 & ds.frequencyHz <= 12.60e9;
powerRv = @(gain) mean(abs(gain(rv,:)).^2, 1);
errDb = 10 * log10(powerRv(aligned) ./ powerRv(truth));
linearErrDb = 10 * log10(powerRv(linear) ./ powerRv(truth));
verifyLessThan(testCase, sqrt(mean(errDb.^2)), 0.3);
verifyGreaterThan(testCase, min(errDb), -0.5);
verifyGreaterThan(testCase, sqrt(mean(linearErrDb.^2)), 4);

hTruth = ifft(truth, [], 1);
hAligned = ifft(aligned, [], 1);
rho = abs(dot(hTruth, hAligned, 1)) ./ (vecnorm(hTruth) .* vecnorm(hAligned));
verifyGreaterThan(testCase, median(rho), 0.99);
end

function test_scatterer_aligned_cache_update(testCase)
%TEST_SCATTERER_ALIGNED_CACHE_UPDATE 检查原位修改频响后的缓存失效。
% 功能说明：同一非格点重复查询，再按 HIL 的用法直接放大目标表。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
[target, radarState] = aspect_scan(rcs_load_dataset());
gain = rcs_eval_aspect_gain(target, radarState, 45.1);
verifyGreaterThan(testCase, norm(gain), 0);
verifyEqual(testCase, rcs_eval_aspect_gain(target, radarState, 45.1), gain);
target.metadata.rcs.dataset.gainTheta = 1000 * target.metadata.rcs.dataset.gainTheta;
scaled = rcs_eval_aspect_gain(target, radarState, 45.1);
verifyEqual(testCase, scaled, 1000 * gain, 'AbsTol', 1e-12);
end

function test_aspect_fallback_and_nearest(testCase)
%TEST_ASPECT_FALLBACK_AND_NEAREST 检查退化表回退及最近邻行为。
% 功能说明：用非格点对比短表、异常频率轴及无效几何的查询结果。
% 输入参数：testCase - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
ds = rcs_load_dataset();
[target, radarState] = aspect_scan(ds, "complexLinear");
linear = rcs_eval_aspect_gain(target, radarState, 33.05);
nearest = aspect_scan(ds, "nearest");
verifyEqual(testCase, rcs_eval_aspect_gain(nearest, radarState, 33.05), ds.gainTheta(:,1));

short = struct('frequencyHz', ds.frequencyHz(1:7), 'phiDeg', ds.phiDeg, ...
    'gainTheta', ds.gainTheta(1:7,:));
verifyEqual(testCase, rcs_eval_aspect_gain(aspect_scan(short), radarState, 33.05), ...
    linear(1:7), 'AbsTol', 1e-12);
% 构造器要求连续 DFT 栅格，直接修改已构造目标以覆盖查表层保护。
target.metadata.rcs.aspectInterpMethod = "scattererAligned";
target.metadata.rcs.dataset.frequencyHz(end) = ds.frequencyHz(end) + 1;
verifyEqual(testCase, rcs_eval_aspect_gain(target, radarState, 33.05), linear);
target.metadata.rcs.dataset.frequencyHz = flipud(ds.frequencyHz);
verifyEqual(testCase, rcs_eval_aspect_gain(target, radarState, 33.05), linear);
target.metadata.rcs.dataset.frequencyHz = ds.frequencyHz;
target.metadata.rcs.dataset.geometry.lengthM = 0;
verifyEqual(testCase, rcs_eval_aspect_gain(target, radarState, 33.05), linear);
% 视角超过 90° 时锥尖在锥底之后，整表应由未移相分支还原。
target.metadata.rcs.dataset = ds;
target.metadata.rcs.dataset.phiDeg = ds.phiDeg + 60;
verifyEqual(testCase, rcs_eval_aspect_gain(target, radarState, 93.05), linear, 'AbsTol', 1e-12);
end

function [target, radarState] = aspect_scan(ds, method)
%ASPECT_SCAN 构造每秒转动一度的定点目标和静止雷达。
% 功能说明：锥轴初始指向雷达，0 至 180 s 内时刻数值等于视角度数。
% 输入参数：ds - 1×1 struct，内存复增益表。method - 可选 string 标量，默认沿用构造器配置。
% 输出参数：target、radarState - 1×1 struct，目标和雷达状态，位置单位 m，速度单位 m/s。
motion = struct('type', "yawScan", 'yawRateRadps', pi/180);
opts = struct('dataset', ds, 'initialAttitudeYprRad', [0,0,0]);
if nargin >= 2 && ~isempty(method), opts.aspectInterpMethod = method; end
target = rcs_build_target(motion, opts);
radarState = struct('position_I', [0,-1,0], 'velocity_I', [0,0,0]);
end

function test_path_cache_and_modified_workbook(testCase)
fixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
pathToSheet = fullfile(fixture.Folder, 'custom.xlsx');
phi = repmat((33:0.2:57).', 121, 1);
field = ones(size(phi));
cols = {'Theta', 'Phi', 'Re(Etheta)', 'Im(Etheta)', 'Re(Ephi)', 'Im(Ephi)'};
tbl = table(90 .* field, phi, field, -field, field, 2 .* field, 'VariableNames', cols);
writetable(tbl, pathToSheet);
ds = rcs_load_dataset(pathToSheet);
verifyEqual(testCase, ds.gainTheta(2, 7), sqrt(4*pi) .* (1 - 1i));
verifyEqual(testCase, rcs_load_dataset(string(pathToSheet)), ds);
% 显式推进时间戳，在文件系统时间分辨率较低时也能可靠验证失效。
file = java.io.File(pathToSheet);
stamp = file.lastModified();
tbl.('Im(Etheta)')(128) = 3;
writetable(tbl, pathToSheet);
assertTrue(testCase, file.setLastModified(stamp + int64(60000)));
reloaded = rcs_load_dataset(pathToSheet);
verifyEqual(testCase, reloaded.gainTheta(2, 7), sqrt(4*pi) .* (1 + 3i));
verifyEqual(testCase, reloaded.gainPhi, ds.gainPhi);

tbl.Phi([122, 123]) = tbl.Phi([123, 122]);
writetable(tbl, pathToSheet);
assertTrue(testCase, file.setLastModified(stamp + int64(120000)));
verifyError(testCase, @() rcs_load_dataset(pathToSheet), ...
    'RV_ISAR_Path:InvalidRcsWorkbookGrid');
end

function test_unit_gain_against_ideal_point(testCase)
cfg = rcs_demo_lowspeed_config(struct('switches',struct('runMode',"both")));
cfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
point = rv_isar_run(cfg);
cfg.scatterer.modelTypes = "rcs";
cfg.rv.returnGroups = true;
cfg.scatterer.overrides.dataset = struct('frequencyHz',(12e9:50e6:18e9).', ...
    'phiDeg',[33,57], 'gain',ones(121,2));
rcs = rv_isar_run(cfg);
verifyEqual(testCase, rcs.rv.measurement.matchedCount, 1);
verifyEqual(testCase, rcs.rv.echo.groupKeys, "rcs");
verifyEqual(testCase, rcs.rv.echo.groups.signal, rcs.rv.echo.total);
verifyLessThan(testCase, abs(rcs.rv.measurement.rawRangeErrorM), 0.1);
verifyLessThan(testCase, abs(rcs.rv.measurement.rawVelocityErrorMps), 0.1);
verifyLessThan(testCase, abs(rcs.rv.measurement.velocityMps-point.rv.measurement.velocityMps), 0.1);
verifyTrue(testCase, point.isar.post.valid && rcs.isar.post.valid);
n = size(rcs.isar.beat.total,2);
[pointPeak, pointBin] = max(abs(fft(point.isar.beat.total,[],2)),[],2);
[rcsPeak, rcsBin] = max(abs(fft(rcs.isar.beat.total,[],2)),[],2);
% 一个记录 FFT 栅格的频差，另校验正频分支和 1/2 混频幅度。
verifyLessThanOrEqual(testCase, max(abs(rcsBin-pointBin)), 1);
verifyLessThan(testCase, max(rcsBin), n/2);
verifyEqual(testCase, rcsPeak./pointPeak, ones(cfg.isar.Na,1), 'AbsTol',0.04);
sz = size(point.isar.post.image{1});
[~,i] = max(point.isar.post.image{1}(:));
[~,j] = max(rcs.isar.post.image{1}(:));
[dopplerP,rangeP] = ind2sub(sz,i);
[dopplerR,rangeR] = ind2sub(sz,j);
verifyLessThanOrEqual(testCase, abs([dopplerR-dopplerP,rangeR-rangeP]), [1,1]);
fprintf(['Unit gain: raw RV errors %.6g m / %.6g m/s, first beat %.0f / %.0f Hz, ' ...
    'image peaks [D R] %s / %s (RCS / point).\n'], ...
    rcs.rv.measurement.rawRangeErrorM,rcs.rv.measurement.rawVelocityErrorMps, ...
    (rcsBin(1)-1)*cfg.isar.fs_scope/n,(pointBin(1)-1)*cfg.isar.fs_scope/n, ...
    mat2str([dopplerR,rangeR]),mat2str([dopplerP,rangeP]));
end

function test_shared_table_modes_assess_and_plot(testCase)
cfg = rcs_demo_lowspeed_config();
for mode = ["rv","isar","both"]
    cfg.switches.runMode = mode;
    result = rv_isar_run(cfg);
    verifyEqual(testCase, [result.ranRV,result.ranISAR], [mode~="isar",mode~="rv"]);
    if result.ranRV, verifyEqual(testCase,result.rv.measurement.matchedCount,1); end
    if result.ranISAR
        verifyTrue(testCase,result.isar.post.valid);
        verifyEqual(testCase,result.isar.beat.sampleRateHz,200e6);
        meta = result.isar.beatInfo.perTarget{1};
        verifyEqual(testCase,meta.phiDegPerPulse([1,end]),[45;43.65],'AbsTol',1e-9);
    end
end
saveOpts = struct('enable',false,'enableSave',false);
assessOpts = struct('printSummary',false);
[detail,~,file] = assess_rv_measurement(result.rv,assessOpts,saveOpts);
verifyEqual(testCase,detail.matchedCount,1);
verifyEqual(testCase,file,"");
for assess = {@assess_isar_dispersion,@assess_isar_rcmc,@assess_isar_image,@assess_isar_scatterers}
    [~,tbl,file] = assess{1}(result.isar,assessOpts,saveOpts);
    verifyGreaterThan(testCase,height(tbl),0);
    verifyEqual(testCase,file,"");
end
plots = {@plot_scatterer_geometry,@plot_rv_pulse_compression,@plot_isar_hrrp_matrix,@plot_isar_images};
inputs = {result.isar.scene,result.rv,result.isar,result.isar};
for k = 1:numel(plots)
    [fig,file] = plots{k}(inputs{k},struct('visible','off'),saveOpts);
    testCase.addTeardown(@close,fig);
    verifyEqual(testCase,string(fig.Visible),"off");
    verifyEqual(testCase,file,"");
end
end

function test_mixed_low_speed_scene(testCase)
cfg = rcs_demo_lowspeed_config();
cfg.targets.targetIndices = [1,2];
cfg.scatterer.modelTypes = {"legacy_ZXT4";"rcs"};
cfg.switches.runMode = "both";
% 共享表在这六个窄带的峰功率比四点模型低约 24–30 dB。
% 使用局部 CFAR 判决；默认按全场峰值再筛选会剔除已通过 CFAR 的较弱峰。
opts.rvOptions.cfarOverrides.peakAverageMode = 'NO';
[result,scene] = rv_isar_run(cfg,opts);
verifyEqual(testCase,scene.scatterer.activeModelTypes(2),"rcs");
verifyEqual(testCase,result.rv.measurement.matchedCount,2);
verifyEqual(testCase,result.rv.measurement.falseEstimateCount,0);
verifyEqual(testCase,result.isar.post.valid,[true;true]);
verifyEqual(testCase,result.priorSource,"rvMeasurement");
verifyEqual(testCase,[result.isar.echo.perTarget.isRcsDeferred],[false,true]);
verifyEqual(testCase,result.isar.beat.total, ...
    result.isar.beat.perTarget(1).signal + result.isar.beat.perTarget(2).signal);
% 直接用原算子去斜第一个普通目标的一发，检验混排的本振相位与 1/N 幅度。
sc = result.isar.scene;
req = struct('fastTimeSec',sc.fastTimeSec,'referenceStartTimeSec',sc.referenceStartTimeSec(1), ...
    'f0Hz',sc.cfg.fL,'f1Hz',sc.cfg.fH,'pulseWidthSec',sc.cfg.Tr, ...
    'referenceDelaySec',sc.tauRefSec,'outputSampleRateHz',sc.fsScopeHz);
ref = radar.lfm_local_reference_beat({result.isar.echo.perTarget(1).total(1,:)},req,sc.dechirpOptions);
verifyEqual(testCase,result.isar.beat.perTarget(1).signal(1,:),ref.total/2,'AbsTol',1e-12);
end

function test_deferred_pulse_contract(testCase)
cfg = rcs_demo_lowspeed_config();
cfg.scatterer.modelTypes = struct('kind',"rcs",'rfSampleRateHz',64e9);
scene = rv_isar_build_scene(cfg);
isar = isarpath_build_scene(scene);
amp = exp(1j*(1:cfg.isar.Na));
[echo,info] = isarpath_generate_echo(isar,struct('targetAmplitude',amp,'echoMode',"stopAndGo"));
verifyTrue(testCase,info.hasRcsDeferred);
verifyTrue(testCase,echo.perTarget.isRcsDeferred);
verifyEmpty(testCase,echo.perTarget.total);
verifyEmpty(testCase,echo.total);
verifyEqual(testCase,echo.perTarget.targetAmplitude,amp);
verifyEqual(testCase,isar.targetsISAR.metadata.rcs.rfSampleRateHz,64e9);
% 在一发 64 GSa/s 上验证覆盖模式、目标幅度以及整行去直流。
isar.cfg.Na = 1;
isar.pulseTimeSec = isar.pulseTimeSec(1);
echo.perTarget.targetAmplitude = amp(1);
[beat,diag] = isarpath_dechirp(echo,isar);
verifyEqual(testCase,diag.perTarget{1}.intraPulseModel,"FROZEN");
verifySize(testCase,beat.total,[1,isar.NScope]);
verifyGreaterThan(testCase,max(abs(beat.total)),0);
verifyLessThan(testCase,abs(mean(beat.total)),1e-12);
isar.cfg.echoMode = "stopAndGo";
unit = rcs_generate_isar_beat(isar.targetsISAR,isar,1,1);
verifyEqual(testCase,beat.total,amp(1).*unit,'AbsTol',1e-12);
end

function test_synthesize_profiles(testCase)
cfg = rcs_demo_lowspeed_config(struct('isar',struct('Na',4)));
cfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
scene = isarpath_build_scene(rv_isar_build_scene(cfg));
t = scene.pulseTimeSec;
p = scene.sharedParameters;
prior = scene.priors;
sensor = scene.radarState;
sensor.position_I = sensor.position_I(t(1)); % 此配置中雷达静止
% 旧前端固定接收四点及中心位置回调。将理想点装入第一槽，其余同址点振幅为零。
ideal = scene.targetsISAR;
motion = ideal.payload.motion;
motion.positionFcn = @(query) ideal.centerStateFcn(ideal,sensor,query).position_I;
point = scatterermodel.createRigidPointCloudTarget(repmat(ideal.payload.positionTemplate_B,4,1), ...
    [ideal.payload.alpha0;zeros(3,1)],motion);
[pointH,pointRefs,pointAudit] = isarpath_synthesize_profiles(point,sensor,scene.cfg,prior,t,p);
verifyTrue(testCase,pointAudit.hasIsolatedChannels);
[pointPeak,pointBins] = max(abs(pointH(:,:,1)),[],2);
verifyGreaterThan(testCase,pointPeak,zeros(4,1));

cfg.scatterer.modelTypes = "rcs";
for unitGain = [true,false]
    if unitGain
        cfg.scatterer.overrides.dataset = struct('frequencyHz',(12e9:50e6:18e9).', ...
            'phiDeg',[33,57], 'gain',ones(121,2));
    else
        cfg.scatterer.overrides = struct(); % 由 rcs_load_dataset 读取共享工作簿
    end
    scene = isarpath_build_scene(rv_isar_build_scene(cfg));
    wave = scene.cfg;
    wave.generatePriorWaveform = unitGain;
    [H,refs,audit] = isarpath_synthesize_profiles(scene.targetsISAR,scene.radarState,wave,prior,t,p);
    verifySize(testCase,H,[4,p.hrrfBins,5]);
    verifyTrue(testCase,all(any(H(:,:,1) ~= 0,2)));
    verifyTrue(testCase,all(isfinite(H(:,:,1)),'all'));
    verifyTrue(testCase,all(H(:,:,2:5) == 0,'all'));
    verifyFalse(testCase,audit.hasIsolatedChannels);
    verifyEqual(testCase,audit.coherentSumError,0);
    verifyEqual(testCase,audit.generatedPulseCount,4);
    verifyEqual(testCase,audit.rfSampleRateHz,scene.targetsISAR.metadata.rcs.rfSampleRateHz);
    verifyEqual(testCase,audit.ifSampleRateHz,200e6);
    verifyEqual(testCase,audit.rcsMeta.phiDegPerPulse,45-90*t,'AbsTol',1e-9);
    verifyGreaterThan(testCase,audit.maximumRawBeatHz,19e6);
    verifyLessThan(testCase,audit.maximumRawBeatHz,21e6);
    if unitGain
        [~,bins] = max(abs(H(:,:,1)),[],2);
        verifyEqual(testCase,bins,pointBins);
        verifyEqual(testCase,refs,pointRefs);
    else
        verifyTrue(testCase,all(refs == 0,'all'));
    end
end
end
