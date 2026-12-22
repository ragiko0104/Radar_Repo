function tests = test_hil_rv_live_debug
%TEST_HIL_RV_LIVE_DEBUG 离线验证 UXR 测速测距分节调试脚本。
%
% 功能说明：
%   检查临时编辑器路径、模拟采集与导出、工作区调参和台架会话回放。
%
% 输入参数：
%   无。使用 runtests('tests/test_hil_rv_live_debug.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，无需仪器。
tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 初始化工程和台架路径。
% 功能说明：记录工程位置并在套件结束后恢复搜索路径。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，工程位置写入 tc.TestData。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
addpath(fullfile(root,'bench','matlab'));
tc.TestData.root = root;
tc.TestData.script = fullfile(root,'code','hil_rv_live_debug.m');
end

function setup(tc)
%SETUP 隔离每个测试的文件与图窗。
% 功能说明：登记临时目录和新增图窗的清理操作，保留测试前已存在的图窗。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，临时目录写入 tc.TestData。
folder = tempname;
[created,msg] = mkdir(folder);
tc.assertTrue(created && isempty(msg),msg);
tc.addTeardown(@rmdir,folder,'s');
tc.TestData.folder = folder;
existing = findall(groot,'Type','figure');
tc.addTeardown(@() delete(setdiff(findall(groot,'Type','figure'),existing)));
end

function test_temporary_editor_section(tc)
%TEST_TEMPORARY_EDITOR_SECTION 模拟 Ctrl+Enter 生成临时脚本。
% 功能说明：仅拷贝第 1 节，从工程根目录和 code 目录分别按名称执行。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查定位结果和默认参数。
root = tc.TestData.root;
lines = readlines(tc.TestData.script,'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"));
tc.assertNumElements(sections,4);
editorDir = fullfile(tc.TestData.folder,'Editor');
mkdir(editorDir);
writelines(lines(1:sections(2)-1),fullfile(editorDir,'LiveEditorEvaluationHelperRv.m'), ...
    'Encoding','UTF-8');
tc.applyFixture(matlab.unittest.fixtures.PathFixture(editorDir));
for folder = {root,fullfile(root,'code')}
    tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(folder{1}));
    LiveEditorEvaluationHelperRv;
    tc.verifyEqual(inspectRoot,root);
    tc.verifyEqual(project_root,root);
    tc.verifyEqual(dsoIp,'192.168.1.2');
    tc.verifyEqual(dsoChannel,2);
    tc.verifyEqual(dsoTriggerSource,'AUX');
    tc.verifyEqual(captureSource,'live');
    tc.verifyFalse(dsoUseMock);
    tc.verifyEqual(exist('dsoCapture','var'),0);
end
end

function test_live_mock_capture_and_param_sweep(tc)
%TEST_LIVE_MOCK_CAPTURE_AND_PARAM_SWEEP 验证采集、导出和同帧调参。
% 功能说明：用模拟 UXR 读取带预触发段的回波，再清空仪器地址并复用工作区。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查 SCPI、原始记录、匹配结果、图窗和文件。
captureSource = 'live';
dsoUseMock = true;
dsoChannel = 2;
dsoSampleRateHz = 200e6;
dsoNumSamples = 260000;
enableSaveCapture = true;
enableSaveOutputs = true;
figVisible = 'off';
sessionDir = tc.TestData.folder;
saveDir = fullfile(sessionDir,'export');
targetsJson = fullfile(sessionDir,'selected.json');
mockWaveform = mock_rv_waveform(targetsJson);
% 会话中的另一份真值不应覆盖显式 targetsJson。
writelines('{"targets":[{"R0_m":800,"v_radial_mps":10}]}',fullfile(sessionDir,'targets_truth.json'));
run(tc.TestData.script);

tc.verifyEqual(captureSource,'live');
tc.verifyEqual(hilCfg.tx.waveformType,"composite_rf");
tc.verifyEqual(hilCfg.dso.useMock,dsoUseMock);
tc.verifyEqual(hilCfg.dso.captureDurationSec,1.3e-3,'AbsTol',1e-15);
tc.verifyEqual(dsoCapture.channel,dsoChannel);
tc.verifyEqual(dsoCapture.sampleRateHz,dsoSampleRateHz);
tc.verifyNumElements(dsoCapture.voltageV,dsoNumSamples);
tc.verifyEqual(dsoCapture.timeOriginSec,mockWaveform.xorg,'AbsTol',1e-15);
commands = [":CHANnel2:DISPlay ON";":ACQuire:SRATe:ANALog 200000000"; ...
    ":TIMebase:REFerence LEFT";":TIMebase:POSition 0";":ACQuire:POINts:ANALog 260000"; ...
    ":TRIGger:EDGE:SOURce AUX";":TRIGger:EDGE:SLOPe NEG";":TRIGger:LEVel AUX,0.4"; ...
    ":SINGle";":WAVeform:SOURce CHANnel2";":WAVeform:DATA? 1,260000"];
tc.verifyEqual(dsoCapture.scpiLog(ismember(dsoCapture.scpiLog,commands)),commands);
files = dir(fullfile(saveDir,'rv_debug_ch2_*.mat'));
tc.assertNumElements(files,1);
matPath = fullfile(files.folder,files.name);
tc.verifyEqual(isfile(inspectMatPath),enableSaveCapture);
original = load(matPath,'capture');
tc.verifyEqual(dsoCapture,original.capture);
tc.verifyEqual(rvRes.hilPreprocess.timeOriginSec,-1e-4,'AbsTol',1e-15);
tc.verifyEqual(rvRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(pc.localOscillatorMode,'floating');
tc.verifyNumElements(pc.compressed,6);
tc.verifyNumElements(cfar.refinedPeaks,6);
tc.verifyEqual(meas.matchedCount,1);
tc.verifyEqual(rvAssessTable.TruthRangeM,12050);
tc.verifyEqual(rvAssessTable.TruthVelocityMps,25,'AbsTol',1e-10);
tc.verifyEqual(rvAssessTable.RawRangeM,rvRes.measurement.rangeM);
tc.verifyEqual(timeUs(1),-100,'AbsTol',1e-10);
tc.verifyEqual(freqHz(end),100e6,'AbsTol',1e-6);
tc.verifyEqual(sum(powerV2),var(double(dsoCapture.voltageV),1),'RelTol',1e-9);
tc.verifyEqual(inspectSaveDir,string(saveDir));
tc.verifyEqual(saveOpts.enable,enableSaveOutputs);
tc.verifyEqual(char(figRvRaw.Visible),figVisible);
verify_exports(tc,saveDir,[figRvRaw figRvTf figRvPc],rvAssessTable);

% 即便使用模拟器，hil_dso_connect 也要求非空 IP。误连会立即失败。
dsoIp = "";
captureSource = 'workspace';
% 分节运行，确保后两节既不重新建场景，也不依赖编辑器对脚本局部函数的解析。
lines = readlines(tc.TestData.script,'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"));
sectionFile = fullfile(tc.TestData.folder,'get_rv_frame.m');
writelines(lines(sections(2):sections(3)-1),sectionFile,'Encoding','UTF-8');
run(sectionFile);
tc.verifyEqual(captureSource,'workspace');
tc.verifyEqual(hilCfg.dso.ipAddress,dsoIp);
tc.verifyEqual(dsoCapture,original.capture);

rvSpectrumMode = 'fixedPoint';
cfarOverrides = struct('trainingCellsPerSide',80,'falseAlarmProbability',1e-5);
segmentOffsetSec = -5e-9;
solveOptions = struct('printSummary',false);
scene.cfgRV.rvConsistency.sigmaMultiplier = 3;
sectionFile = fullfile(tc.TestData.folder,'process_rv_frame.m');
writelines(lines(sections(3):sections(4)-1),sectionFile,'Encoding','UTF-8');
run(sectionFile);
enableSaveOutputs = false;
sectionFile = fullfile(tc.TestData.folder,'plot_rv_frame.m');
writelines(lines(sections(4):end),sectionFile,'Encoding','UTF-8');
run(sectionFile);

tc.verifyEqual(dsoCapture,original.capture);
tc.verifyNumElements(dir(fullfile(saveDir,'*.mat')),1);
tc.verifyEqual(scene.switches.rvLfmSpectrumMode,rvSpectrumMode);
tc.verifyEqual(rvRes.pulseCompression.localOscillatorMode,'fixedPoint');
tc.verifyEqual(rvOptions.cfarOverrides,cfarOverrides);
tc.verifyEqual(rvRes.cfar.parameters.trainingCellsPerSide,80);
tc.verifyEqual(cfar.parameters.falseAlarmProbability,1e-5);
tc.verifyEqual(rvRes.hilPreprocess.segmentOffsetSec,segmentOffsetSec);
tc.verifyEqual(rvRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(rvOptions.solveOptions,solveOptions);
tc.verifyEqual(meas.parameters.consistencySigmaMultiplier,3);
tc.verifyEqual(saveOpts.enable,enableSaveOutputs);
tc.verifyEqual(rvAssessTable.RawRangeM,meas.rangeM);
tc.verifyTrue(all(isgraphics([figRvRaw figRvTf figRvPc],'figure')));
end

function test_file_replay_short_session(tc)
%TEST_FILE_REPLAY_SHORT_SESSION 验证短会话名、通道筛选和真值回放。
% 功能说明：在 results 下建立独立台架会话，从无同名子目录的外部路径回放。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查文件定位、单目标解算和默认输出目录。
sessionPath = tempname(fullfile(tc.TestData.root,'results'));
[~,sessionDir] = fileparts(sessionPath);
[created,msg] = mkdir(sessionPath);
tc.assertTrue(created && isempty(msg),msg);
tc.addTeardown(@rmdir,sessionPath,'s');
tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(tc.TestData.folder));
tc.assertFalse(isfolder(sessionDir));
uxrFolder = fullfile(sessionPath,'uxr');
mkdir(uxrFolder);
cfg = struct('sessionDir',sessionPath,'channels','CH2','noPlots',true);
cfg.mockWaveforms.CH2 = mock_rv_waveform(fullfile(sessionPath,'targets_truth.json'));
bench = bench_uxr_capture(cfg);
save(fullfile(uxrFolder,'zzz_ch1.mat'),'sessionDir');
save(fullfile(uxrFolder,'uxr_newer_ch3.mat'),'sessionDir');
save(fullfile(uxrFolder,'lo_debug_newer_ch2.mat'),'sessionDir');
save(fullfile(uxrFolder,'other_ch2.mat'),'sessionDir');

captureSource = 'file';
dsoUseMock = true;
dsoIp = "";
figVisible = 'off';
hil_rv_live_debug;

tc.verifyEqual(captureSource,'file');
tc.verifyEqual(hilCfg.dso.useMock,dsoUseMock);
tc.verifyEqual(hilCfg.dso.ipAddress,dsoIp);
tc.verifyEqual(char(figRvRaw.Visible),figVisible);
tc.verifyEqual(inspectSessionDir,string(sessionPath));
tc.verifyEqual(inspectMatPath,bench.channels.matPath);
tc.verifyEqual(dsoCapture.sourcePath,bench.channels.matPath);
tc.verifyEqual(dsoCapture.channel,2);
tc.verifyEqual(scene.truth.R0,12050);
tc.verifyEqual(rvAssessTable.TruthRangeM,12050);
tc.verifyEqual(rvRes.measurement.matchedCount,1);
tc.verifyEqual(fileparts(inspectSaveDir),fullfile(string(uxrFolder),'rv_debug'));
tc.verifyFalse(isfolder(inspectSaveDir));
end

function test_rv_debug_and_legacy_replay(tc)
%TEST_RV_DEBUG_AND_LEGACY_REPLAY 检查跨目录回放与历史通道回退。
% 功能说明：先在仅有 LO 和历史 CH3 的会话回放，再加入 CH2 调试记录。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查实际文件和通道。
sessionDir = tc.TestData.folder;
uxrFolder = fullfile(sessionDir,'uxr');
rvFolder = fullfile(uxrFolder,'rv_debug','frame');
mkdir(rvFolder);
wave = mock_rv_waveform(fullfile(sessionDir,'targets_truth.json'));
capture = struct('voltageV',wave.voltageV,'sampleRateHz',200e6,'timeOriginSec',wave.xorg,'channel',3);
legacyPath = fullfile(uxrFolder,'uxr_old_ch3.mat');
save(legacyPath,'capture');
save(fullfile(uxrFolder,'lo_debug_old_ch2.mat'),'sessionDir');
captureSource = 'file';
figVisible = 'off';
hil_rv_live_debug;
tc.verifyEqual(inspectMatPath,string(legacyPath));
tc.verifyEqual(dsoCapture.channel,3);
tc.verifyEqual(dsoChannel,2);
capture.channel = 2;
debugPath = fullfile(rvFolder,'rv_debug_ch2_frame.mat');
save(debugPath,'capture');
save(fullfile(uxrFolder,'lo_debug_ch2_newer.mat'),'sessionDir');
hil_rv_live_debug;
tc.verifyEqual(inspectMatPath,string(debugPath));
tc.verifyEqual(dsoCapture.channel,2);
end

function wave = mock_rv_waveform(truthFile)
%MOCK_RV_WAVEFORM 合成单目标的 UXR 模拟输入。
% 功能说明：用工程六段回波生成器取实部，前置 0.1 ms 并按 WORD 动态范围定标。
% 输入参数：truthFile - 标量文本，待写入的目标真值 JSON 路径。
% 输出参数：wave - 1×1 struct，含 260000×1 实电压 (V)、量化步长 (V/码) 和首点时刻 (s)。
truth = struct('id',8,'R0_m',12050,'v_radial_mps',25,'a_radial_mps2',-3);
writelines(jsonencode(struct('targets',truth)),truthFile,'Encoding','UTF-8');
sim = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',truthFile));
refScene = rv_isar_build_scene(sim);
wf = rvpath_derive_waveform(refScene.cfgRV);
[~,bb] = rvpath_generate_echo(refScene.targets,refScene.radarState,wf,refScene.constants.c);
v = real(bb(:));
wave = struct('voltageV',[zeros(20000,1);v],'yinc',max(abs(v))/30000,'xorg',-1e-4);
end

function verify_exports(tc,folder,figures,expected)
%VERIFY_EXPORTS 检查无头图窗、导出的 PNG 和评估 CSV。
% 功能说明：独立读取三张图和评估表，检查图窗内容和表格数值。
% 输入参数：tc - 标量测试用例，folder - 目录文本，figures - 1×3 Figure，expected - 评估表。
% 输出参数：无，检查结果由 tc 记录。
tc.assertTrue(all(isgraphics(figures,'figure')));
for fig = figures
    tc.verifyEqual(char(fig.Visible),'off');
end
tc.verifyNumElements(findall(figures(1),'Type','axes'),2);
tc.verifyNotEmpty(findall(figures(2),'Type','image'));
pcAxes = findall(figures(3),'Type','axes');
tc.assertNumElements(pcAxes,6);
for k = 1:numel(pcAxes)
    tc.verifyNumElements(findall(pcAxes(k),'Type','line'),3);
end
files = dir(fullfile(folder,'*.png'));
tc.assertNumElements(files,3);
for k = 1:numel(files)
    info = imfinfo(fullfile(folder,files(k).name));
    tc.verifyEqual(info.Format,'png');
    tc.verifyGreaterThan(min(info.Width,info.Height),0);
end
csv = readtable(fullfile(folder,'assess_rv_measurement_p1.csv'));
tc.verifyEqual(csv.Properties.VariableNames,expected.Properties.VariableNames);
tc.verifyEqual(csv.RawRangeM,expected.RawRangeM,'RelTol',1e-10);
tc.verifyEqual(csv.RawVelocityMps,expected.RawVelocityMps,'RelTol',1e-10);
end
