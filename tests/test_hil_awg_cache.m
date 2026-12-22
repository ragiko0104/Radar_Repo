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
% 功能说明：核对实际 Mock 内存、开输出命令、序列标志和计划内容。
% 输入参数：tc 为测试用例，folder、session 为路径，paths 为帧路径行向量，manifest 为清单。
% 输出参数：无。
cfg = struct('fromCacheDir',folder,'useMock',true,'epochSec',0.3);
tc.verifyError(@() bench_awg_tx(cfg),'bench:CacheEpoch');
cfg.epochSec = 0.2+5e-10;
log = evalc('[result,snapshot] = bench_awg_tx(cfg);');
tc.verifyTrue(contains(log,'AWG_TX_DONE'));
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
