function tests = test_hil_awg_cache
%TEST_HIL_AWG_CACHE 离线检查逐目标变速、固定缩放、块级恢复与磁盘直传。
%
% 功能说明：
%   在临时目录生成三个缩短帧，模拟断电后比较全部字节，所有上传均为 Mock。
%
% 输入参数：
%   无。在仓库根目录执行 runtests('tests/test_hil_awg_cache.m')。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组。
tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 加载工程及台架入口。
% 功能说明：临时修改搜索路径，测试结束自动还原。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'bench','matlab')));
tc.TestData.profiles = fullfile(root,'bench','profiles');
end

function test_varvel10(tc)
%TEST_VARVEL10 校验十目标真值及 45 度投影单位。
% 功能说明：逐项与原版初距、加速度及工程常数对照。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
path = fullfile(tc.TestData.profiles,'targets_h3_varvel10.json');
original = jsondecode(fileread(fullfile(tc.TestData.profiles,'targets_default10.json')));
profile = jsondecode(fileread(path));
[sim,summary] = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',path));
tc.verifyEqual(summary.targetCount,10);
tc.verifyEqual([profile.targets.id],0:9);
tc.verifyEqual([profile.targets.R0_m],[original.targets.R0_m]);
speeds = [3468 3506 3544 3581 3619 3657 3695 3732 3770 3808];
accels = [-150 -120 -110 -108 -106 -103 -102 -101 -101 -101];
tc.verifyEqual([profile.targets.v_radial_mps],speeds);
tc.verifyGreaterThan(min(diff([summary.targets.v_radial_mps])),0);
tc.verifyEqual([profile.targets.a_radial_mps2],accels);
tc.verifyEqual([sim.constants.Mach sim.constants.g],[340 10]);
tc.verifyEqual([profile.targets.v_Mach],speeds/(sim.constants.Mach*cosd(45)),'AbsTol',1e-13);
tc.verifyEqual([profile.targets.a_g],accels/(sim.constants.g*cosd(45)),'AbsTol',1e-13);
end

function test_multimode10_cache(tc)
%TEST_MULTIMODE10_CACHE 核对逐目标真值、紧凑建库、断点及模拟回放。
% 功能说明：用同一份十目标档案检查波形源和清单，改变单项参数应拒绝续建。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
folder = fullfile(string(temporary.Folder),'multimode');
cfg = struct('libraryDir',folder,'targetsJson',fullfile(tc.TestData.profiles,'targets_multimode10_110km.json'), ...
    'bodyRotationMode',"perTarget",'frameEpochsSec',0.1,'compactZeroRuns',true,'useMock',true,'fixedPeakScale',32);
[sim,summary] = bench_apply_targets_config(rv_isar_default_config(),cfg);
sim.isar.Na = 1;
sim.isar.bodyRotationMode = cfg.bodyRotationMode;
sim.switches.runMode = "both";
hilCfg = hil_default_config(struct('simCfg',sim,'tx',struct('waveformType',"composite_rf",'frameEpochsSec',0.1)));
scene = rv_isar_build_scene(hilCfg.simCfg);
stream = hil_stream_composite_rf(scene,hilCfg,struct('fixedPeakScale',cfg.fixedPeakScale));
settings = stream.isarScene.microMotion;
tc.verifyEqual(settings.mode,"perTarget");
tc.verifySize(settings.perTarget,[10 1]);
for k = 1:10
    motion = summary.targets(k).microMotion;
    target = stream.isarScene.targetsISAR(k);
    meta = target.metadata.isarMicroMotion;
    kin = target.centerStateFcn(target,stream.isarScene.radarState,stream.isarScene.pulseTimeSec);
    tc.verifyEqual(stream.isarScene.scattererState{k}.kinematics.C_IB,kin.C_IB,'AbsTol',1e-12);
    tc.verifyEqual(rmfield(meta,'truth'),settings.perTarget(k));
    tc.verifyEqual(meta.mode,string(motion.bodyRotationMode));
    tc.verifyEqual(meta.pivot,"bodyOrigin");
    tc.verifyEqual(meta.truth.mode,meta.mode);
    for name = string(fieldnames(rmfield(motion,'bodyRotationMode'))).'
        tc.verifyEqual(meta.(name),motion.(name));
    end
    tc.verifyEqual([meta.truth.spinFrequencyHz meta.truth.coningFrequencyHz meta.truth.swingFrequencyHz], ...
        [meta.spinFrequencyHz meta.precessionFrequencyHz meta.swingFrequencyHz],'AbsTol',1e-12);
    tc.verifyEqual(rad2deg([meta.truth.coningHalfAngleRad meta.truth.swingAngleMinRad meta.truth.swingAngleMaxRad]), ...
        [meta.precessionHalfAngleDeg meta.swingAngleMinDeg meta.swingAngleMaxDeg],'AbsTol',1e-12);
end

bench_awg_cache_build(cfg);
manifestPath = fullfile(folder,'waveform_library.json');
cache = jsondecode(fileread(manifestPath));
tc.verifyEqual(cache.bodyRotationMode,'perTarget');
tc.verifyEqual(cache.storageFormat,'compact_zero_runs');
tc.verifyEqual(cache.targets,jsondecode(jsonencode(summary.targets)));
tc.verifyEqual(cache.frames.status,'completed');
changed = rmfield(cfg,'targetsJson');
changed.customTargets = summary.targets;
changed.customTargets(9).microMotion.swingFrequencyHz = 2.9;
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');
tc.verifyEqual(jsondecode(fileread(manifestPath)),cache);
verify_compact_resume(tc,cfg,cache,1);
resumed = bench_awg_cache_build(rmfield(cfg,'bodyRotationMode'));
tc.verifyEqual(resumed.targets,cache.targets);
result = bench_awg_tx(struct('useMock',true,'fromCacheDir',folder,'epochSec',0.1));
tc.verifyEqual(result.bodyRotationMode,"perTarget");
tc.verifyEqual(result.targets,cache.targets);
tc.verifyTrue(result.upload.compactZeroRuns);
tc.verifyEqual(result.upload.logicalTotalSamples,cache.frameSamplesAwg);
tc.verifyEqual(result.upload.totalBytesSent,cache.frames.activeBytes+2*cache.zeroTileSamples);
cache.targets(3).microMotion = rmfield(cache.targets(3).microMotion,'bodyRotationMode');
writelines(string(jsonencode(cache)),manifestPath,'Encoding','UTF-8');
tc.verifyError(@() bench_awg_cache_build(cfg),'bench:CacheMismatch');
tc.verifyError(@() bench_awg_tx(struct('useMock',true,'fromCacheDir',folder,'epochSec',0.1)), ...
    'bench:CacheFormat');
end

function test_multimode10_rcs_aspect(tc)
%TEST_MULTIMODE10_RCS_ASPECT 校验十目标微动期间的 FEKO 查表视角裕度。
% 功能说明：按台架初始姿态加载逐目标微动，检查各慢时间点距表边界至少 0.5°。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
file = fullfile(tc.TestData.profiles,'targets_multimode10_110km.json');
[sim,summary] = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',file));
sim.isar.bodyRotationMode = "perTarget";
sim.scatterer.modelTypes = "rcs_cone";
sim.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
scene = rv_isar_build_scene(sim);
targets = isar_apply_micro_motion(scene.targets,scene.cfgISAR);
tc.assertNumElements(targets,10);
slowTimeSec = (0:0.05:1.85).';
for k = 1:numel(targets)
    [~,kin] = rcs_eval_aspect_gain(targets(k),scene.radarState,slowTimeSec);
    tc.verifySize(kin.phiDeg,size(slowTimeSec));
    marginDeg = min(kin.phiDeg-33,57-kin.phiDeg);
    tc.verifyGreaterThanOrEqual(marginDeg,0.5-1e-10,sprintf('T%d',summary.targets(k).id));
end
end

function test_per_target_overrides(tc)
%TEST_PER_TARGET_OVERRIDES 检查继承、混合恒角速度、同模式及错误配置。
% 功能说明：分别用 cell 和结构数组覆盖，同时检查空覆盖仍走全局路径。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
sim = rv_isar_default_config();
sim.targets.targetIndices = [1 2];
sim.isar.bodyRotationMode = "coneSpin";
sim.isar.spinFrequencyHz = 3;
scene = rv_isar_build_scene(sim);
cfg = scene.cfgISAR;
[~,globalSettings] = isar_apply_micro_motion(scene.targets,cfg);
cfg.perTargetMicroMotion = {};
[~,emptySettings] = isar_apply_micro_motion(scene.targets,cfg);
tc.verifyEqual(emptySettings,globalSettings);
tc.verifyFalse(isfield(emptySettings,'perTarget'));
cfg.perTargetMicroMotion = struct('spinFrequencyHz',{4;5});
[~,settings] = isar_apply_micro_motion(scene.targets,cfg);
tc.verifyEqual(settings.mode,"coneSpin");
tc.verifyEqual([settings.perTarget.spinFrequencyHz],[4 5]);
tc.verifyEqual([settings.perTarget.precessionHalfAngleDeg],repmat(cfg.precessionHalfAngleDeg,1,2));
cfg.perTargetMicroMotion = {struct('bodyRotationMode',"constantBodyRate",'omegaBody_B',[0;0;2*pi]);struct()};
[targets,settings] = isar_apply_micro_motion(scene.targets,cfg);
tc.verifyEqual(settings.mode,"perTarget");
tc.verifyEqual([settings.perTarget.spinFrequencyHz],[1 3]);
tc.verifyEqual(targets(1).metadata.isarMicroMotion.truth.omegaBody_B,[0 0 2*pi]);
tc.verifyEqual(targets(2).metadata.isarMicroMotion.mode,"coneSpin");
direct = sim.isar;
direct.perTargetMicroMotion = {struct('bodyRotationMode',"constantBodyRate");struct()};
[~,fallback] = isar_apply_micro_motion(scene.targets,direct);
tc.verifyEqual(fallback.perTarget(1).omegaBody_B,[0 6*pi 0]);
id = 'RadarProject:ISARMotion:PerTarget';
cfg.bodyRotationMode = "perTarget";
tc.verifyError(@() isar_apply_micro_motion(scene.targets,cfg),id);
cfg.perTargetMicroMotion = {struct('bodyRotationMode',"spin")};
tc.verifyError(@() isar_apply_micro_motion(scene.targets,cfg),id);
cfg.perTargetMicroMotion = [];
tc.verifyError(@() isar_apply_micro_motion(scene.targets,cfg),id);
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
build = struct('libraryDir',temporary.Folder,'useMock',true,'bodyRotationMode',"perTarget");
tc.verifyError(@() bench_awg_cache_build(build),'bench:CacheConfig');
build.customTargets = struct('R0_m',{10050,11550},'v_Mach',1,'microMotion',{struct('bodyRotationMode','spin'),struct()});
tc.verifyError(@() bench_awg_cache_build(build),'bench:CacheConfig');
build.customTargets(2).microMotion.bodyRotationMode = 'coneSpin';
build.spinFrequencyHz = 0;
tc.verifyError(@() bench_awg_cache_build(build),'bench:CacheConfig');
end

function test_fixed_peak_no_scan(tc)
%TEST_FIXED_PEAK_NO_SCAN 禁止固定缩放回退至任何峰值扫描。
% 功能说明：将扫描回调设为报错函数，分别检查两种归一化模式。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
sim = rv_isar_default_config();
sim.targets.targetIndices = 1;
sim.isar.Na = 1;
sim.isar.bodyRotationMode = "coneSwingSpin";
sim.switches.runMode = "both";
scene = rv_isar_build_scene(sim);
options = struct('fixedPeakScale',single(3.25),'scanProgressFcn',@() error('unexpected scan'));
for mode = ["exactScan","marginEstimate"]
    hilCfg = hil_default_config(struct('simCfg',sim,'tx',struct('normalizationMode',mode)));
    stream = hil_stream_composite_rf(scene,hilCfg,options);
    tc.verifyEqual(stream.peakScale,3.25);
end
end

function test_first_frame_scan_reuse(tc)
%TEST_FIRST_FRAME_SCAN_REUSE 对照固定除数逐字节检查首帧的两种存储格式。
% 功能说明：用单个静止 RCS 目标缩短合成时间，降低全库余量以同时验证削波计数。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
root = string(temporary.Folder);
cfg = struct('useMock',true,'targetModel',"rcs10",'frameEpochsSec',0, ...
    'customTargets',struct('R0_m',10050,'v_Mach',0),'headroomScale',0.9);
for format = ["raw","compact_zero_runs"]
    cfg.compactZeroRuns = format=="compact_zero_runs";
    cfg.libraryDir = fullfile(root,format);
    log = evalc('scanned = bench_awg_cache_build(cfg);');
    tc.verifyEqual(count(log,'RF exactScan complete:'),1);
    tc.verifyEqual(scanned.storageFormat,format);
    tc.verifyEqual(scanned.peakScale,scanned.frames.maxAbsRaw*cfg.headroomScale,'RelTol',1e-12);
    tc.verifyGreaterThan(scanned.frames.clippedSamples,0);

    fixedCfg = cfg;
    fixedCfg.libraryDir = fullfile(root,format+"_fixed");
    fixedCfg.fixedPeakScale = scanned.peakScale;
    log = evalc('fixed = bench_awg_cache_build(fixedCfg);');
    tc.verifyFalse(contains(log,'exactScan'));
    tc.verifyEqual(scanned.frames.clippedSamples,fixed.frames.clippedSamples);
    tc.verifyEqual(scanned.frames.maxAbsRaw,fixed.frames.maxAbsRaw,'RelTol',1e-12);
    compare_bytes(tc,fullfile(cfg.libraryDir,scanned.frames.fileName), ...
        fullfile(fixedCfg.libraryDir,fixed.frames.fileName));
    if cfg.compactZeroRuns
        tc.verifyLessThan(scanned.frames.activeBytes,scanned.frameBytes);
        compare_bytes(tc,fullfile(cfg.libraryDir,scanned.frames.runsFileName), ...
            fullfile(fixedCfg.libraryDir,fixed.frames.runsFileName));
    end
end
end

function test_build_resume_and_playback(tc)
%TEST_BUILD_RESUME_AND_PLAYBACK 逐字节检查断电接续及缓存回放。
% 功能说明：共享一次三帧精确生成，模拟第二帧半途断电和未提交尾字节。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
folder = fullfile(string(temporary.Folder),'library');
cfg = struct('libraryDir',folder,'useMock',true,'bodyRotationMode',"coneSwingSpin", ...
    'frameEpochsSec',[0 0.2 0.4],'targetIndices',1);
configPath = fullfile(temporary.Folder,'config.json');
writelines(string(jsonencode(cfg)),configPath,'Encoding','UTF-8');
log = evalc('bench_awg_cache_build(configPath);');
tc.verifyTrue(contains(log,'AWG_CACHE_DONE'));
tc.verifyEqual(count(log,'RF exactScan complete:'),1);
manifestPath = fullfile(folder,'waveform_library.json');
manifest = jsondecode(fileread(manifestPath));
progress = jsondecode(fileread(fullfile(folder,'progress.json')));
tc.verifyEqual(progress.state,'completed');
tc.verifyEqual([progress.completedFrames progress.overallPct progress.etaSec],[3 100 0]);
tc.verifyEqual([manifest.frames.peakScale],repmat(manifest.peakScale,1,3));
tc.verifyEqual(manifest.peakScale,1.2*manifest.frames(1).maxAbsRaw,'RelTol',1e-10);
tc.verifyEqual(manifest.frameBytes,281600000);
tc.verifyEqual(string({manifest.frames.status}),repmat("completed",1,3));
paths = fullfile(folder,string({manifest.frames.fileName}));
tc.verifyEqual(paths(1),fullfile(folder,'frame_0001_0p0000s.bin'));
for file = paths
    tc.assertTrue(isfile(file));
    details = dir(file);
    tc.verifyEqual(details.bytes,manifest.frameBytes);
    fid = fopen(file,'rb','ieee-le');
    words = fread(fid,64001,'*uint16');
    fclose(fid);
    tc.verifyTrue(all(bitand(words(1:64000),768)==768));
    tc.verifyEqual(bitand(words(64001),768),uint16(0));
end
changed = cfg;
changed.bodyRotationMode = "spin";
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');
changed = cfg;
changed.targetIndices = 2;
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');
reference = fullfile(string(temporary.Folder),'reference.bin');
movefile(paths(2),reference);
part = paths(2)+".part";
statePath = fullfile(folder,'frame_0002_0p2000s.state.json');
state = manifest.frames(2);
state.status = 'running';
state.completedChunks = floor(manifest.totalChunks/2);
state.bytesWritten = 2*state.completedChunks*manifest.chunkSamples;
write_dirty_prefix(reference,part,state.bytesWritten);
tx = struct('fromCacheDir',folder,'epochSec',0.2,'useMock',true);
tc.verifyError(@() bench_awg_tx(tx),'bench:CacheIncomplete');
state.peakScale = 2*manifest.peakScale;
writelines(string(jsonencode(state)),statePath);
tc.verifyError(@() bench_awg_cache_build(cfg),'bench:CacheState');
state.peakScale = manifest.peakScale;
writelines(string(jsonencode(state)),statePath);
log = evalc('bench_awg_cache_build(cfg);');
tc.verifyFalse(contains(log,'exactScan'));
tc.verifyEqual(count(log,'AWG cache frame '),manifest.totalChunks-state.completedChunks);
tc.verifyTrue(contains(log,sprintf('frame 2/3 chunk %d/',state.completedChunks+1)));
tc.verifyFalse(isfile(part) || isfile(statePath));
compare_bytes(tc,paths(2),reference);
verify_playback(tc,folder,paths,manifest,temporary.Folder);
% 历史库无格式和微动字段，仍可读取并按原默认参数续传。
legacy = rmfield(manifest,{'storageFormat','microMotionParams'});
writelines(string(jsonencode(legacy)),manifestPath,'Encoding','UTF-8');
legacyPlan = bench_awg_tx(struct('fromCacheDir',folder,'sessionDir',folder,'cyclicSequence',true, ...
    'scheduleOnly',true,'useMock',true));
tc.verifyEqual(legacyPlan.numBatches,1);
changed = cfg;
changed.spinFrequencyHz = 2;
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');
restored = bench_awg_cache_build(cfg);
tc.verifyEqual(restored.microMotionParams,manifest.microMotionParams);
end

function test_compact_zero_runs_bit_exact_and_resume(tc)
%TEST_COMPACT_ZERO_RUNS_BIT_EXACT_AND_RESUME 检查 H3 紧凑建库、断点及逐字节回放。
% 功能说明：模拟第二帧只提交前半块并带脏尾，恢复后按实际 Mock 序列表展开三帧。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
root = string(temporary.Folder);
params = struct('spinFrequencyHz',1.25,'precessionFrequencyHz',1.5,'precessionHalfAngleDeg',8, ...
    'swingFrequencyHz',2.5,'swingAngleMinDeg',-6,'swingAngleMaxDeg',6);
cfg = params;
cfg.useMock = true;
cfg.targetIndices = 5;
cfg.bodyRotationMode = "coneSwingSpin";
cfg.frameEpochsSec = [0 0.1 0.2];
cfg.libraryDir = fullfile(root,'raw');
raw = bench_awg_cache_build(cfg);
paths = fullfile(cfg.libraryDir,string({raw.frames.fileName}));
folder = fullfile(root,'compact');
cfg.libraryDir = folder;
cfg.compactZeroRuns = true;
cfg.fixedPeakScale = raw.peakScale;
bench_awg_cache_build(cfg);
manifestPath = fullfile(folder,'waveform_library.json');
cache = jsondecode(fileread(manifestPath));
tc.verifyEqual(cache.storageFormat,'compact_zero_runs');
tc.verifyEqual(cache.microMotionParams,params);
tc.verifyEqual([cache.zeroTileSamples cache.minZeroRunTiles],[5120 12]);
tc.verifyTrue(all([cache.frames.activeBytes]<0.35*raw.frameBytes));
tc.verifyEqual([cache.frames.compressionRatio],[cache.frames.activeSamples]/raw.frameSamplesAwg,'AbsTol',1e-12);
changed = cfg;
changed.precessionHalfAngleDeg = 7;
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');
changed = cfg;
changed.minZeroRunTiles = 13;
tc.verifyError(@() bench_awg_cache_build(changed),'bench:CacheMismatch');

[original,indexPath] = verify_compact_resume(tc,cfg,cache,2);
tx = struct('fromCacheDir',folder,'sessionDir',root,'useMock',true,'cyclicSequence',true, ...
    'framesPerBatch',3,'overlapFrames',0,'playbackMode',"arb");
tc.verifyError(@() bench_awg_tx(tx),'bench:AwgConfig');
tx.playbackMode = "sequence";
memorySamples = cache.zeroTileSamples+sum([cache.frames.activeSamples]);
tx.maxBatchSamplesAwg = memorySamples-1;
tc.verifyError(@() bench_awg_tx(tx),'hil:BatchCapacity');
tx.maxBatchSamplesAwg = memorySamples;
[result,snap] = bench_awg_tx(tx);
record = jsondecode(fileread(result.schedulePath));
tc.verifyEqual(record.microMotionParams,params);
tc.verifyEqual(record.samplesAwg,memorySamples);
tc.verifyEqual(record.logicalSamplesAwg,3*raw.frameSamplesAwg);
tc.verifyTrue(result.upload.compactZeroRuns && snap.continuous && snap.functionMode=="STS");
tc.verifyEqual(result.upload.awgMemorySamples,memorySamples);
tc.verifyEqual(result.upload.logicalTotalSamples,3*raw.frameSamplesAwg);
tc.verifyEqual(result.upload.totalBytesSent,2*memorySamples);
tc.verifyEqual(result.upload.segmentCount,1+sum([cache.frames.activeSegments]));
tc.verifyEqual(snap.sequenceTable,result.upload.sequenceTable);
tc.verifyEqual(snap.segments(1).segmentBytes,zeros(2*cache.zeroTileSamples,1,'uint8'));
tc.verifyTrue(any([snap.sequenceTable.segLoop]>=12));
compare_expanded_sequence(tc,snap,paths,raw.frameBytes);
single = struct('fromCacheDir',folder,'useMock',true,'epochSec',0.1);
[one,snap] = bench_awg_tx(single);
tc.verifyEqual(one.upload.playbackMode,"sequence");
tc.verifyTrue(snap.continuous);
compare_expanded_sequence(tc,snap,paths(2),raw.frameBytes);
bad = original;
bad.runs(1).fileOffsetBytes = 2;
writelines(string(jsonencode(bad)),indexPath,'Encoding','UTF-8');
tc.verifyError(@() bench_awg_tx(single),'hil:CacheRuns');
end

function [original,indexPath] = verify_compact_resume(tc,cfg,cache,index)
%VERIFY_COMPACT_RESUME 模拟紧凑帧部分写入后续建。
% 功能说明：截取前半段并附加脏尾，核对实际重写块数、载荷长度和索引。
% 输入参数：tc 为测试用例，cfg 和 cache 为配置与清单，index 为一基帧号。
% 输出参数：original 为原始段索引，indexPath 为索引文件路径。
folder = cfg.libraryDir;
state = cache.frames(index);
bin = fullfile(folder,state.fileName);
part = bin+".part";
indexPath = fullfile(folder,state.runsFileName);
statePath = replace(bin,".cbin",".state.json");
original = jsondecode(fileread(indexPath));
state.status = 'running';
state.completedChunks = floor(cache.totalChunks/2);
limit = state.completedChunks*cache.chunkSamples;
last = find(cumsum([original.runs.samples])>=limit,1);
prefix = original.runs(1:last);
prefix(end).samples = limit-sum([prefix(1:end-1).samples]);
if strcmp(prefix(end).kind,'zero')
    prefix(end).loopCount = prefix(end).samples/cache.zeroTileSamples;
end
active = strcmp({prefix.kind},'active');
state.activeSamples = sum([prefix(active).samples]);
state.bytesWritten = 2*state.activeSamples;
state.activeBytes = state.bytesWritten;
state.activeSegments = nnz(active);
state.compressionRatio = state.activeSamples/cache.frameSamplesAwg;
state.runs = num2cell(prefix);
write_dirty_prefix(bin,part,state.bytesWritten);
delete(bin);
delete(indexPath);
writelines(string(jsonencode(state)),statePath,'Encoding','UTF-8');
log = evalc('bench_awg_cache_build(cfg);');
tc.verifyEqual(count(log,'AWG cache frame '),cache.totalChunks-state.completedChunks);
tc.verifyFalse(isfile(part) || isfile(statePath));
tc.verifyEqual(jsondecode(fileread(indexPath)),original);
tc.verifyEqual(dir(bin).bytes,original.activeBytes);
end

function compare_expanded_sequence(tc,snap,paths,frameBytes)
%COMPARE_EXPANDED_SEQUENCE 按实际段号和重复次数逐字节比对所有原始帧。
% 功能说明：只依赖 Mock 段内存和序列表，分组展开循环以限制临时内存。
% 输入参数：tc 为测试用例，snap 为 Mock 快照，paths 为原始文件路径行向量，
%   frameBytes 为单帧字节数。
% 输出参数：无。
row = 1;
for path = paths
    fid = fopen(path,'rb');
    guard = onCleanup(@() fclose(fid));
    while ftell(fid)<frameBytes
        tc.assertLessThanOrEqual(row,numel(snap.sequenceTable));
        entry = snap.sequenceTable(row);
        tc.assertEqual(entry.idx,row-1);
        segment = snap.segments(entry.segId);
        tc.assertEqual(segment.id,entry.segId);
        tc.assertEqual(numel(segment.segmentBytes),2*segment.segmentSamples);
        left = entry.segLoop;
        while left>0
            copies = min(left,256);
            bytes = repmat(segment.segmentBytes,copies,1);
            actual = fread(fid,numel(bytes),'*uint8');
            tc.assertTrue(isequal(actual,bytes),sprintf('第 %d 个表项与原始波形不同。',row));
            left = left-copies;
        end
        row = row+1;
    end
    tc.verifyEqual(ftell(fid),frameBytes);
    tc.verifyEmpty(fread(fid,1));
    clear guard
end
tc.verifyEqual(row,numel(snap.sequenceTable)+1);
end

function test_compact_21frame_single_batch_plan(tc)
%TEST_COMPACT_21FRAME_SINGLE_BATCH_PLAN 校验完整逻辑帧长的 21 帧单批规划。
% 功能说明：使用小型有效段和长零段合成索引，验证物理容量及去除回卷帧的历元。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
folder = string(temporary.Folder);
tile = 5120;
samples = 2124800000;
epochs = 0:0.1:2;
cache = struct('formatVersion',1,'storageFormat',"compact_zero_runs",'targetModel',"zxt4", ...
    'bodyRotationMode',"coneSwingSpin",'targetCount',1,'targets',struct('id',4), ...
    'frameEpochsSec',epochs,'frameSamplesAwg',samples,'frameBytes',2*samples,'fsAwgHz',64e9, ...
    'zeroTileSamples',tile,'minZeroRunTiles',12,'chunkSamples',16384000,'peakScale',1, ...
    'markerMode',"ch3_ch4",'ch3MarkerType',"frame_sync",'ch4MarkerType',"frame_sync", ...
    'markerPulseWidthSec',1e-6,'isarDelaySec',1.2e-3,'useMock',true);
for k = 1:numel(epochs)
    stem = replace(string(sprintf('frame_%04d_%.4fs',k,epochs(k))),".","p");
    n = (13+k)*tile;
    cache.frames(k) = struct('epochSec',epochs(k),'fileName',stem+".cbin",'runsFileName',stem+".runs.json", ...
        'activeSamples',n,'activeBytes',2*n,'activeSegments',1,'bytesWritten',2*n,'peakScale',1,'status',"completed");
    index = struct('frameSamplesAwg',samples,'zeroTileSamples',tile,'activeSamples',n,'activeBytes',2*n);
    index.runs = [struct('kind',"active",'samples',n,'loopCount',1,'fileOffsetBytes',0), ...
        struct('kind',"zero",'samples',samples-n,'loopCount',(samples-n)/tile,'fileOffsetBytes',0)];
    writelines(string(jsonencode(index)),fullfile(folder,stem+".runs.json"),'Encoding','UTF-8');
    fid = fopen(fullfile(folder,stem+".cbin"),'wb','ieee-le');
    fwrite(fid,ones(n,1,'int16'),'int16');
    fclose(fid);
end
writelines(string(jsonencode(cache)),fullfile(folder,'waveform_library.json'),'Encoding','UTF-8');
cfg = struct('fromCacheDir',folder,'sessionDir',folder,'scheduleOnly',true,'useMock',true, ...
    'cyclicSequence',true,'framesPerBatch',21,'overlapFrames',0,'maxBatchSamplesAwg',8e9);
result = bench_awg_tx(cfg);
tc.verifyEmpty(result.upload);
record = jsondecode(fileread(fullfile(folder,'awg_cyclic_batch.json')));
tc.verifyEqual(record.storageFormat,'compact_zero_runs');
tc.verifyEqual([record.cycleLength record.numBatches record.overlapFrames],[21 1 0]);
tc.verifyEqual(record.validEpochsSec,epochs(2:end).','AbsTol',1e-12);
tc.verifyEqual(record.logicalSamplesAwg,21*samples);
tc.verifyEqual(record.samplesAwg,tile+sum([cache.frames.activeSamples]));
cfg.maxBatchSamplesAwg = record.samplesAwg-1;
tc.verifyError(@() bench_awg_tx(cfg),'hil:BatchCapacity');
end

function write_dirty_prefix(reference,part,numBytes)
%WRITE_DIRTY_PREFIX 复制完整块并附加奇数个未提交字节。
% 功能说明：固定内存大小，模拟进程中断。
% 输入参数：reference、part 为路径，numBytes 为已提交字节数。
% 输出参数：无。
input = fopen(reference,'rb');
closeInput = onCleanup(@() fclose(input));
output = fopen(part,'wb');
closeOutput = onCleanup(@() fclose(output));
while numBytes>0
    amount = min(numBytes,2^20);
    assert(fwrite(output,fread(input,amount,'*uint8'),'uint8')==amount);
    numBytes = numBytes-amount;
end
fwrite(output,[1 2 3 4 5],'uint8');
end

function compare_bytes(tc,file,expected)
%COMPARE_BYTES 按块比较完整字节序列。
% 功能说明：逐字节比较而非校验和，不加载整份磁盘文件。
% 输入参数：tc 为测试用例，file 为标量路径，expected 为参考路径或 uint8 列向量。
% 输出参数：无。
actual = fopen(file,'rb');
closeActual = onCleanup(@() fclose(actual));
if isstring(expected)
    other = fopen(expected,'rb');
    closeOther = onCleanup(@() fclose(other));
end
offset = 0;
while true
    block = fread(actual,2^22,'*uint8');
    if isempty(block), break, end
    if isstring(expected)
        bytes = fread(other,numel(block),'*uint8');
    else
        bytes = expected(offset+(1:numel(block)));
    end
    tc.assertTrue(isequal(block,bytes(:)),sprintf('byte offset %d',offset));
    offset = offset+numel(block);
end
if isstring(expected)
    tc.verifyEmpty(fread(other,1));
else
    tc.verifyEqual(offset,numel(expected));
end
end

function verify_playback(tc,folder,paths,manifest,session)
%VERIFY_PLAYBACK 检查单帧 ARB 和三段 Sequence 直传。
% 功能说明：核对 JSON 传输覆盖、默认分块、Mock 内存、开输出命令、序列标志和计划内容。
% 输入参数：tc 为测试用例，folder、session 为路径，paths 为帧路径行向量，manifest 为清单。
% 输出参数：无。
cfg = struct('fromCacheDir',folder,'useMock',true,'epochSec',0.3);
tc.verifyError(@() bench_awg_tx(cfg),'bench:CacheEpoch');
cfg.epochSec = 0.2+5e-10;
cfg.visaAddress = "TCPIP0::awg.example::inst0::INSTR";
cfg.binblockChunkSamples = 512000;
inputPath = fullfile(session,'awg_tx.json');
writelines(string(jsonencode(cfg)),inputPath,'Encoding','UTF-8');
log = evalc('[result,snapshot] = bench_awg_tx(inputPath);');
tc.verifyTrue(contains(log,'AWG_TX_DONE'));
tc.verifyEqual(result.awg.visaAddress,cfg.visaAddress);
tc.verifyEqual(result.awg.binblockChunkSamples,cfg.binblockChunkSamples);
tc.verifyEqual([snapshot.blocks.offsetSamples],0:cfg.binblockChunkSamples:manifest.frameSamplesAwg-1);
tc.verifyEqual(result.epochSec,0.2);
tc.verifyLessThanOrEqual(abs(result.epochSec-cfg.epochSec),1e-9);
tc.verifyEqual(result.upload.playbackMode,"arb");
tc.verifyTrue(snapshot.continuous && any(snapshot.scpiLog==":FUNC1:MODE ARB"));
tc.verifyTrue(any(snapshot.scpiLog==":TRACe1:SELect 1"));
compare_bytes(tc,paths(2),snapshot.segmentBytes);
cfg = struct('fromCacheDir',folder,'sessionDir',session,'useMock',true,'cyclicSequence',true, ...
    'scheduleOnly',true,'maxBatchSamplesAwg',3*manifest.frameSamplesAwg-1);
tc.verifyError(@() bench_awg_tx(cfg),'hil:BatchCapacity');
cfg.maxBatchSamplesAwg = 3*manifest.frameSamplesAwg;
planned = bench_awg_tx(cfg);
tc.verifyEmpty(planned.upload);
record = jsondecode(fileread(fullfile(session,'awg_cyclic_batch.json')));
tc.verifyEqual(string(record.fromCacheDir),folder);
tc.verifyEqual(record.targetModel,manifest.targetModel);
tc.verifyEqual(record.bodyRotationMode,'coneSwingSpin');
tc.verifyEqual(record.storageFormat,'raw');
tc.verifyEqual(record.microMotionParams,manifest.microMotionParams);
tc.verifyEqual(record.logicalSamplesAwg,3*manifest.frameSamplesAwg);
tc.verifyEqual(record.validEpochsSec,[0.2;0.4]);
cfg.scheduleOnly = false;
cfg.frameEpochsSec = [0 0.2 0.4];
log = evalc('[result,snapshot] = bench_awg_tx(cfg);');
tc.verifyTrue(contains(log,'AWG_TX_DONE'));
tc.verifyEqual(result.upload.segmentLengths,repmat(manifest.frameSamplesAwg,1,3));
tc.verifyEqual(result.upload.peakScale,manifest.peakScale);
tc.verifyEqual(snapshot.functionMode,"STS");
tc.verifyTrue(snapshot.continuous);
tc.verifyEqual(snapshot.outputsEnabled,[true false true true]);
tc.verifyEqual(snapshot.scpiLog(startsWith(snapshot.scpiLog,":STAB:DATA")), ...
    [":STAB:DATA 0,285212672,1,1,1,0,#hFFFFFFFF"; ":STAB:DATA 1,16777216,1,1,2,0,#hFFFFFFFF"; ...
    ":STAB:DATA 2,1627389952,1,1,3,0,#hFFFFFFFF"]);
for index = 1:3
    tc.verifyEqual([snapshot.segments(index).blocks.offsetSamples],0:8*1024*1024:manifest.frameSamplesAwg-1);
    compare_bytes(tc,paths(index),snapshot.segments(index).segmentBytes);
end
cfg.frameEpochsSec(2) = 0.25;
tc.verifyError(@() bench_awg_tx(cfg),'bench:CacheEpoch');
end

function test_packed_alignment(tc)
%TEST_PACKED_ALIGNMENT 验证不足 512 点的尾部及 ARB 跨文件拼接。
% 功能说明：两段各 768 点，分别验证单次播放、对齐及错误长度拒绝。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
files = fullfile(string(temporary.Folder),["one.bin" "two.bin"]);
payload = uint8(mod((1:3072).',256));
for index = 1:2
    fid = fopen(files(index),'wb');
    fwrite(fid,payload((index-1)*1536+(1:1536)),'uint8');
    fclose(fid);
end
hilCfg = hil_default_config(struct('awg',struct('useMock',true,'binblockChunkSamples',512)));
conn = hil_awg_connect(hilCfg);
tc.addTeardown(conn.close);
tc.verifyError(@() hil_awg_upload_cache(conn,files,[768 512],hilCfg),'hil:CacheSize');
tc.verifyEmpty(conn.getLog());
options = struct('sequenceLoopMode',"single");
info = hil_awg_upload_cache(conn,files,[768 768],hilCfg,options);
snapshot = conn.snapshot();
tc.verifyEqual(info.segmentLengths,1536);
tc.verifyEqual(snapshot.segmentBytes,payload);
tc.verifyFalse(snapshot.continuous);
options.playbackMode = "sequence";
info = hil_awg_upload_cache(conn,cellstr(files),[768 768],hilCfg,options);
tc.verifyEqual(info.segmentLengths,[768 768]);
tc.verifyTrue(any(info.scpiLog==":TRIG:BEG"));
snapshot = conn.snapshot();
tc.verifyEqual(vertcat(snapshot.segments.segmentBytes),payload);
end

function test_compact_zero_only_and_alignment(tc)
%TEST_COMPACT_ZERO_ONLY_AND_ALIGNMENT 核对最小零段、单项控制字及上传前校验。
% 功能说明：以空载荷模拟全零帧，再用同一连接直传带 256 点尾块的两个有效段。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
temporary = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
path = fullfile(temporary.Folder,'frame.cbin');
tile = 1280;
zero = struct('kind','zero','samples',12*tile,'loopCount',12,'fileOffsetBytes',0);
frame = struct('filePath',path,'frameSamplesAwg',12*tile,'activeBytes',0,'activeSamples',0,'runs',zero);
source = struct('mode',"compact_zero_runs",'zeroTileSamples',tile,'frames',frame);
hilCfg = hil_default_config(struct('awg',struct('useMock',true,'binblockChunkSamples',512)));
conn = hil_awg_connect(hilCfg);
tc.addTeardown(conn.close);
opts = struct('playbackMode',"sequence");
tc.verifyError(@() hil_awg_upload_cache(conn,source,[],hilCfg),'hil:CacheMode');
tc.verifyError(@() hil_awg_upload_cache(conn,source,[],hilCfg,opts),'hil:CacheFile');
fid = fopen(path,'wb');
fclose(fid);
bad = source;
bad.frames.runs.loopCount = 11;
tc.verifyError(@() hil_awg_upload_cache(conn,bad,[],hilCfg,opts),'hil:CacheRuns');
tc.verifyEmpty(conn.getLog());
info = hil_awg_upload_cache(conn,source,[],hilCfg,opts);
tc.verifyEqual(info.segmentLengths,tile);
tc.verifyTrue(any(info.scpiLog==":STAB:DATA 0,1895825408,1,12,1,0,#hFFFFFFFF"));
tc.verifyEqual(conn.snapshot().sequenceTable,info.sequenceTable);
payload = uint8(mod((1:4*tile).',251));
fid = fopen(path,'wb');
fwrite(fid,payload,'uint8');
fclose(fid);
before = conn.getLog();
tc.verifyError(@() hil_awg_upload_cache(conn,source,[],hilCfg,opts),'hil:CacheSize');
tc.verifyEqual(conn.getLog(),before);
first = struct('kind','active','samples',tile,'loopCount',1,'fileOffsetBytes',0);
last = first;
last.fileOffsetBytes = 2*tile;
source.frames.runs = [first zero last];
source.frames.frameSamplesAwg = 14*tile;
source.frames.activeSamples = 2*tile;
source.frames.activeBytes = 4*tile;
info = hil_awg_upload_cache(conn,source,[],hilCfg,opts);
snap = conn.snapshot();
tc.verifyEqual([snap.sequenceTable.segId],[2 1 3]);
tc.verifyEqual([snap.sequenceTable.segLoop],[1 12 1]);
tc.verifyEqual([snap.segments(3).blocks.offsetSamples],[0 512 1024]);
tc.verifyEqual(vertcat(snap.segments(2:3).segmentBytes),payload);
tc.verifyEqual([info.awgMemorySamples info.logicalTotalSamples],[3 14]*tile);
end
