function tests = test_hil_inspect_uxr_capture
%TEST_HIL_INSPECT_UXR_CAPTURE 离线验证 UXR 交互检查脚本的两个通道。
%
% 功能说明：
%   用台架模拟驱动生成含预触发段的真实格式 MAT 和采集摘要，检查会话真值、
%   复合帧切片、工作区中间量、隐藏图窗、PNG 及原始文件的字节内容。
%
% 输入参数：
%   无，通过 runtests('tests/test_hil_inspect_uxr_capture.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，不连接仪器。

tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 初始化工程及台架函数路径，测试后还原。
% 功能说明：将原始搜索路径的恢复操作注册到测试套件。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
addpath(fullfile(root,'bench','matlab'));
end

function setup(tc)
%SETUP 为每个通道分配独立会话。
% 功能说明：准备单目标真值，注册临时目录和本次新增图窗的清理操作。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，路径写入 tc.TestData。
fixture = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
tc.TestData.folder = fixture.Folder;
existing = findall(groot,'Type','figure');
tc.addTeardown(@() delete(setdiff(findall(groot,'Type','figure'),existing)));
truth = struct('id',8,'R0_m',12050,'v_radial_mps',25,'a_radial_mps2',-3);
tc.TestData.truthPath = fullfile(fixture.Folder,'targets_truth.json');
writelines(jsonencode(struct('targets',truth)),tc.TestData.truthPath);
end

function test_temporary_editor_section(tc)
%TEST_TEMPORARY_EDITOR_SECTION 检查 Ctrl+Enter 执行临时脚本时的工程定位。
% 功能说明：复制第一节到临时文件，分别从工程根目录和 code 目录执行。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
root = fileparts(fileparts(mfilename('fullpath')));
codeDir = fullfile(root,'code');
lines = readlines(fullfile(codeDir,'hil_inspect_uxr_capture.m'),'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"),2);
editorDir = fullfile(tc.TestData.folder,'Editor_uxr');
mkdir(editorDir);
writelines(lines(1:sections(2)-1),fullfile(editorDir,'LiveEditorEvaluationHelperUxr.m'), ...
    'Encoding','UTF-8');
tc.applyFixture(matlab.unittest.fixtures.PathFixture(editorDir));
for folder = {root,codeDir}
    tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(folder{1}));
    % 按名称调用，避免 run(完整路径) 将当前目录切换到临时目录。
    LiveEditorEvaluationHelperUxr;
    tc.verifyEqual(inspectRoot,root);
    tc.verifyEqual(project_root,root);
end
end

function test_short_session_dir(tc)
%TEST_SHORT_SESSION_DIR 检查 results 下的会话短目录名补全。
% 功能说明：从独立工作目录运行脚本，利用空 uxr 目录在查找采集记录时停止。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
root = fileparts(fileparts(mfilename('fullpath')));
tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(tc.TestData.folder));
sessionPath = tempname(fullfile(root,'results'));
[~,sessionDir] = fileparts(sessionPath);
[created,msg] = mkdir(sessionPath);
tc.assertTrue(created && isempty(msg),msg);
tc.addTeardown(@rmdir,sessionPath,'s');
mkdir(fullfile(sessionPath,'uxr'));
tc.assertFalse(isfolder(sessionDir));

errorId = '';
try
    hil_inspect_uxr_capture;
catch err
    errorId = err.identifier;
end
tc.assertEqual(errorId,'hil:MissingCapture');
tc.verifyEqual(inspectSessionDir,string(sessionPath));
tc.verifyEqual(uxrDir,fullfile(string(sessionPath),'uxr'));
end

function test_ch2_auto_selection(tc)
%TEST_CH2_AUTO_SELECTION 检查 CH2 自动选取和六段 CFAR 标记。
% 功能说明：以相同回波在台架入口的距速误差为参考，校验脚本和 PNG。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionDir = tc.TestData.folder;
cfg = struct('sessionDir',sessionDir,'channels','CH2','processMode','rv', ...
    'targetsJson',tc.TestData.truthPath,'noPlots',true);
sim = bench_apply_targets_config(rv_isar_default_config(),cfg);
refScene = rv_isar_build_scene(sim);
wf = rvpath_derive_waveform(refScene.cfgRV);
[~,bb] = rvpath_generate_echo(refScene.targets,refScene.radarState,wf,refScene.constants.c);
v = real(bb(:));
cfg.mockWaveforms.CH2 = struct('voltageV',[zeros(20000,1);v], ...
    'yinc',max(abs(v))/30000,'xorg',-1e-4);
bench = bench_uxr_capture(cfg);
original = read_bytes(bench.channels.matPath);
save(fullfile(sessionDir,'uxr','lo_debug_newer_ch2.mat'),'sessionDir');
save(fullfile(sessionDir,'uxr','uxr_newer_ch3.mat'),'sessionDir');

figVisible = 'off';
enableSave = true;
hil_inspect_uxr_capture;

tc.verifyEqual(inspectMatPath,bench.channels.matPath);
tc.verifyEqual(dsoCapture.channel,2);
tc.verifySubstring(figRvPc.Name,'CH2');
tc.verifyEqual(hilCfg.tx.waveformType,"composite_rf");
tc.verifyEqual(result.sliceMode,"rv_only");
tc.verifyEqual(scene.truth.R0,12050);
tc.verifyEqual(hilTables.rv.TruthRangeM,12050);
tc.verifyEqual(rvRes.hilPreprocess.timeOriginSec,-1e-4,'AbsTol',1e-15);
tc.verifyEqual(rvRes.hilPreprocess.segmentOffsetSec,0);
tc.verifyEqual(rvRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(pc.localOscillatorMode,'floating');
tc.verifyNumElements(pc.compressed,6);
tc.verifyNumElements(cfar.refinedPeaks,6);
tc.verifyEqual(meas.matchedCount,1);
tc.verifyEqual(meas.matchedCount,bench.processing.rv.matchedCount);
tc.verifyEqual(meas.rawRangeErrorM,bench.processing.rv.rangeMeanErrM,'AbsTol',1e-8);
tc.verifyEqual(meas.rawVelocityErrorMps,bench.processing.rv.velocityMeanErrMps,'AbsTol',1e-8);
tc.verifyEqual(timeUs(1),-100,'AbsTol',1e-10);
tc.verifyEqual(freqHz(end),100e6,'AbsTol',1e-6);
tc.verifyEqual(sum(powerV2),var(double(dsoCapture.voltageV),1),'RelTol',1e-9);
tc.verifyNumElements(findall(figRvPc,'Type','axes'),6);
tc.verifyNumElements(findall(figRvPc,'Type','line','Marker','o'),6);
tc.verifyTrue(enableSave);
verify_exports(tc,sessionDir,[figRaw figRvPc],figVisible,bench.channels.matPath,original);

% 旧会话中只有本振占用 CH2 文件名，RV 应回退到实际记录为 CH3 的文件。
sessionDir = fullfile(tc.TestData.folder,'legacy');
mkdir(fullfile(sessionDir,'uxr'));
copyfile(tc.TestData.truthPath,fullfile(sessionDir,'targets_truth.json'));
capture = dsoCapture;
capture.channel = 3;
legacyPath = fullfile(sessionDir,'uxr','uxr_old_ch3.mat');
save(legacyPath,'capture');
save(fullfile(sessionDir,'uxr','lo_debug_newer_ch2.mat'),'sessionDir');
enableSave = false;
hil_inspect_uxr_capture;
tc.verifyEqual(inspectMatPath,string(legacyPath));
tc.verifyEqual(dsoCapture.channel,3);
tc.verifySubstring(figRvPc.Name,'CH3');
tc.verifyEqual(result.sliceMode,"rv_only");
end

function test_ch1_explicit_capture(tc)
%TEST_CH1_EXPLICIT_CAPTURE 检查 CH1 自动识别及 B 模式复合帧切片。
% 功能说明：显式指定采集文件，校验成像历元、距离像、聚焦图和 PNG。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionDir = tc.TestData.folder;
% 100 μs 预触发、1.2 ms RV 静默窗和 32 个 1 ms 拍频 PRI。
tSec = (0:199999).'/200e6;
beatV = single(0.2*sin(2*pi*20e6*tSec));
mock.CH1 = struct('voltageV',[zeros(260000,1,'single');repmat(beatV,32,1)],'xorg',-1e-4);
bench = bench_uxr_capture(struct('sessionDir',sessionDir,'channels','CH1', ...
    'mockWaveforms',mock,'mode','B','targetsJson',tc.TestData.truthPath));
captureMatPath = bench.channels.matPath;
original = read_bytes(captureMatPath);

figVisible = 'off';
enableSave = true;
hil_inspect_uxr_capture;

tc.verifyEqual(captureMatPath,bench.channels.matPath);
tc.verifyEqual(channelMode,'isar');
tc.verifyEqual(result.sliceMode,"isar_only");
tc.verifyEqual(isarRes.hilPreprocess.timeOriginSec,-1e-4,'AbsTol',1e-15);
tc.verifyEqual(isarRes.hilPreprocess.segmentOffsetSec,1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(isarRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(isarRes.scene.pulseTimeSec(1),1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(isarRes.sharedParameters.cropWindowMode,"MOVING_VELOCITY");
tc.verifyEqual(isarRes.sharedParameters.rcmcSearchRadiusBins,80);
tc.verifyEqual(height(hilTables.summary),1);
tc.verifyTrue(isarRes.post.valid(1));
tc.verifySize(isarRes.post.hrrfAligned{1},[32 1024]);
tc.verifySize(isarRes.post.image{1},[256 1024]);
tc.verifyNumElements(findall(figIsar,'Type','image'),2);
tc.verifyTrue(enableSave);
verify_exports(tc,sessionDir,[figRaw figIsar],figVisible,captureMatPath,original);
end

function verify_exports(tc,folder,figures,visibility,matPath,original)
%VERIFY_EXPORTS 检查隐藏图窗、两个可解码 PNG 和原始采集文件。
%
% 功能说明：
%   独立枚举输出目录并逐字节比对输入，避免依赖脚本返回的文件清单。
% 输入参数：
%   tc - 标量测试用例，folder、matPath - 会话目录和 MAT 路径。
%   figures - 1×2 图窗句柄，visibility - 预期可见性字符向量。
%   original - N×1 uint8，采集文件原始字节。
% 输出参数：
%   无，检查结果由 tc 记录。
tc.assertTrue(all(isgraphics(figures,'figure')));
tc.verifyNumElements(findall(figures(1),'Type','axes'),2);
for fig = figures
    tc.verifyEqual(char(fig.Visible),visibility);
end
files = dir(fullfile(folder,'uxr','manual_inspect','*.png'));
tc.assertNumElements(files,2);
for k = 1:numel(files)
    info = imfinfo(fullfile(files(k).folder,files(k).name));
    tc.verifyEqual(info.Format,'png');
    tc.verifyGreaterThan(min(info.Height,info.Width),0);
end
tc.verifyEqual(read_bytes(matPath),original);
end

function bytes = read_bytes(file)
%READ_BYTES 读取采集文件的二进制快照。
%
% 功能说明：
%   只读打开并在退出时自动关闭文件。
% 输入参数：
%   file - 标量文本，MAT 文件路径。
% 输出参数：
%   bytes - N×1 uint8，完整文件内容。
[fid,msg] = fopen(file,'rb');
assert(fid >= 0,'hil:TestFile','%s',msg);
guard = onCleanup(@() fclose(fid));
bytes = fread(fid,Inf,'*uint8');
end
