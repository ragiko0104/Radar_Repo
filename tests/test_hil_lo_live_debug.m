function tests = test_hil_lo_live_debug
%TEST_HIL_LO_LIVE_DEBUG 离线验证合路本振分节调试脚本。
%
% 功能说明：
%   模拟编辑器分节、UXR 采集、同帧调参和短会话回放，核对脉压、功率与图表。
%
% 输入参数：
%   无。使用 runtests('tests/test_hil_lo_live_debug.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，无需连接仪器。
tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 初始化工程路径。
% 功能说明：记录脚本位置，套件完成后恢复 MATLAB 搜索路径。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，工程和脚本路径写入 tc.TestData。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
tc.TestData.root = root;
tc.TestData.script = fullfile(root,'code','hil_lo_live_debug.m');
end

function setup(tc)
%SETUP 隔离每个测试的临时文件和图窗。
% 功能说明：临时目录和本次新增的图窗在测试结束后自动清理。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，临时目录写入 tc.TestData。
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
tc.TestData.folder = tmp.Folder;
existing = findall(groot,'Type','figure');
tc.addTeardown(@() delete(setdiff(findall(groot,'Type','figure'),existing)));
end

function test_temporary_editor_section(tc)
%TEST_TEMPORARY_EDITOR_SECTION 模拟 Ctrl+Enter 单独执行第一节。
% 功能说明：从工程根目录和 code 目录调用临时脚本，检查路径和默认值。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
root = tc.TestData.root;
lines = readlines(tc.TestData.script,'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"));
tc.assertNumElements(sections,4);
tc.verifyFalse(any(startsWith(strip(lines),"function ")));
editorDir = fullfile(tc.TestData.folder,'Editor');
mkdir(editorDir);
writelines(lines(1:sections(2)-1),fullfile(editorDir,'LiveEditorEvaluationHelperLo.m'),'Encoding','UTF-8');
tc.applyFixture(matlab.unittest.fixtures.PathFixture(editorDir));
for folder = {root,fullfile(root,'code')}
    tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(folder{1}));
    LiveEditorEvaluationHelperLo;
    tc.verifyEqual(inspectRoot,root);
    tc.verifyEqual(project_root,root);
    tc.verifyEqual(which('bench_apply_targets_config'),fullfile(root,'bench','matlab','bench_apply_targets_config.m'));
    tc.verifyEqual(dsoIp,'192.168.1.2');
    tc.verifyEqual(dsoChannel,2);
    tc.verifyEqual(dsoSampleRateHz,40e9);
    tc.verifyEqual(dsoTriggerSource,'AUX');
    tc.verifyEqual(dsoCaptureDurationSec,1e-3);
    tc.verifyEqual(dsoTimebasePositionSec,1.2e-3);
    tc.verifyEqual(captureSource,'live');
    tc.verifyFalse(dsoUseMock);
    tc.verifyFalse(enableSaveCapture);
    tc.verifyFalse(enableSaveOutputs);
    tc.verifyEqual(exist('dsoCapture','var'),0);
end
end

function test_live_mock_capture_and_workspace_retune(tc)
%TEST_LIVE_MOCK_CAPTURE_AND_WORKSPACE_RETUNE 验证模拟采集及同帧调参。
% 功能说明：读取 12M 点单目标实射频，验证已知首点偏差、分段功率和导出，再独立重跑后两节。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
captureSource = 'live';
dsoUseMock = true;
dsoCaptureDurationSec = 300e-6;
figVisible = 'off';
enableSaveCapture = true;
enableSaveOutputs = true;
sessionDir = tc.TestData.folder;
saveDir = fullfile(sessionDir,'export');
pushedTableJson = fullfile(sessionDir,'selected.json');
targetsJson = fullfile(sessionDir,'unused.json');
delayUs = 67.25;
mockWaveform = mock_lo_waveform(pushedTableJson,delayUs,dsoCaptureDurationSec);
mockWaveform.xorg = 1.2e-3+37.5e-9;
% 显式下发表应优先于会话下发表及其他真值。
writelines('{"lo_active_targets":1,"lo_quantized_delays_us":[99]}',fullfile(sessionDir,'lo_pushed_table.json'));
run(tc.TestData.script);

tc.verifyEqual(captureSource,'live');
tc.verifyEqual(char(figLoTfSpec.Visible),figVisible);
tc.verifyEqual(isfile(inspectMatPath),enableSaveCapture);
tc.verifyEqual(saveOpts.enable,enableSaveOutputs);
tc.verifyEqual(loTruthPath,string(targetsJson));
tc.verifyEqual(hilCfg.dso.useMock,dsoUseMock);
tc.verifyEqual(hilCfg.dso.sampleRateHz,40e9);
tc.verifyFalse(hilCfg.dso.singleChannelOnly);
tc.verifyFalse(any(dsoCapture.scpiLog == ":CHANnel1:DISPlay OFF"));
tc.verifyEqual(hilCfg.dso.captureDurationSec,dsoCaptureDurationSec);
tc.verifyEqual(dsoCapture.channel,2);
tc.verifyEqual(dsoCapture.sampleRateHz,dsoSampleRateHz,'AbsTol',eps(dsoSampleRateHz));
tc.verifyClass(dsoCapture.voltageV,'single');
tc.verifyNumElements(dsoCapture.voltageV,12e6);
tc.verifyEqual(dsoCapture.timeOriginSec,mockWaveform.xorg,'AbsTol',1e-15);
commands = [":CHANnel2:DISPlay ON";":ACQuire:SRATe:ANALog 40000000000"; ...
    ":TIMebase:REFerence LEFT";":TIMebase:POSition 0.0012";":ACQuire:POINts:ANALog 12000000"; ...
    ":TRIGger:EDGE:SOURce AUX";":TRIGger:EDGE:SLOPe NEG";":TRIGger:LEVel AUX,0.4"; ...
    ":SINGle";":WAVeform:SOURce CHANnel2"];
tc.verifyEqual(dsoCapture.scpiLog(ismember(dsoCapture.scpiLog,commands)),commands);
tc.verifyError(@() conn.query('*OPC?'),'hil:DsoClosed');
tc.verifyNumElements(dir(fullfile(saveDir,'lo_debug_ch2_*.mat')),1);
original = load(inspectMatPath,'capture');
tc.verifyEqual(dsoCapture,original.capture);
tc.verifyEqual(loPrior.biasMode,"none");
tc.verifyEqual(loPrior.frequencyBiasHz,0);
tc.verifyEqual(loReport.waveformInfo.analysisOriginSec,37.5e-9,'AbsTol',1e-15);
tc.verifyTrue(loReport.passed,loReport.summaryReason);
tc.verifyEqual(loReport.verdict,"PASS");
tc.verifyEmpty(loReport.figureHandle);
tc.verifyEqual(loReport.config.windowType,"hamming");
tc.verifyEqual([loPulse.matchedCount loPulse.missingCount loPulse.extraCount],[1 0 0]);
tc.verifyEqual(loDelayTable.Properties.VariableNames, ...
    {'TargetIndex','ExpectedUs','MeasuredUs','AbsErrNs','RelErrNs','PeakAmpV','SnrDb','Status'});
tc.verifyEqual(loDelayTable.TargetIndex,1);
tc.verifyEqual(loDelayTable.Status,"PASS");
tc.verifyEqual(loDelayTable.ExpectedUs,delayUs,'AbsTol',1e-10);
tc.verifyEqual(loDelayTable.MeasuredUs,delayUs+0.0375,'AbsTol',1e-4);
tc.verifyEqual(loDelayTable.AbsErrNs,37.5,'AbsTol',0.1);
tc.verifyEqual(loDelayTable.RelErrNs,0,'AbsTol',1e-5);
tc.verifyEqual(loDelayTable.PeakAmpV,1,'AbsTol',0.02);
tc.verifyGreaterThan(loDelayTable.SnrDb,30);

% 峰值 1 V 的扫频信号占 200 µs 局部窗的一半，50 Ω 总功率为 5 mW，按带宽分配。
tc.verifyEqual(loWindowUs,[50 250],'AbsTol',1e-8);
tc.verifyEqual(loBandTable.StartGHz,(10:19).');
tc.verifyEqual(loBandTable.StopGHz,(11:20).');
tc.verifyEqual(loBandTable.PowerDbm(3:8),repmat(10*log10(5/6),6,1),'AbsTol',0.15);
tc.verifyEqual([loDac1Dbm loDac0Dbm],10*log10(5*[2.8 3.2]/6),'AbsTol',0.15);
tc.verifyEqual(loBandDiffDb,10*log10(2.8/3.2),'AbsTol',0.1);
tc.verifyGreaterThan(min(loDac1Dbm,loDac0Dbm)-max(loBandTable.PowerDbm([1 10])),30);
tc.verifyEqual(inspectSaveDir,string(saveDir));
verify_exports(tc,saveDir,[figLoTfSpec figLoEval],loDelayTable,loBandTable);

% 模拟驱动也要求非空地址。仅从临时文件各跑一节，不能重新打开连接或累减原点。
dsoIp = "";
captureSource = 'workspace';
loWindowType = 'hann';
loRelToleranceUs = 0.02;
lines = readlines(tc.TestData.script,'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"));
processFile = fullfile(tc.TestData.folder,'process_lo_frame.m');
plotFile = fullfile(tc.TestData.folder,'plot_lo_frame.m');
writelines(lines(sections(3):sections(4)-1),processFile,'Encoding','UTF-8');
writelines(lines(sections(4):end),plotFile,'Encoding','UTF-8');
run(processFile);
run(plotFile);
tc.verifyEqual(captureSource,'workspace');
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(dsoCapture,original.capture);
tc.verifyEqual(loCapture.timeOriginSec,37.5e-9,'AbsTol',1e-15);
tc.verifyEqual(char(loReport.config.windowType),loWindowType);
tc.verifyEqual(loReport.config.relToleranceSec,loRelToleranceUs*1e-6);
tc.verifyTrue(loReport.passed,loReport.summaryReason);
tc.verifyEqual(loDelayTable.AbsErrNs,37.5,'AbsTol',0.1);
tc.verifyEqual(fileparts(inspectSaveDir),string(saveDir));
tc.verifyNumElements(dir(fullfile(saveDir,'*.mat')),1);
verify_exports(tc,inspectSaveDir,[figLoTfSpec figLoEval],loDelayTable,loBandTable);
end

function test_live_mock_single_channel_80gsa(tc)
%TEST_LIVE_MOCK_SINGLE_CHANNEL_80GSA 验证 80 GSa/s 下的单通道采集配置。
% 功能说明：仅运行前两节，核对 AUX 触发时 CH1 关闭、CH2 开启与采样率设置的顺序。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
captureSource = 'live';
dsoUseMock = true;
dsoSampleRateHz = 80e9;
dsoChannel = 2;
dsoTriggerSource = 'AUX';
mockWaveform = zeros(1024,1,'single');
dsoCaptureDurationSec = numel(mockWaveform)/dsoSampleRateHz;

lines = readlines(tc.TestData.script,'Encoding','UTF-8');
sections = find(startsWith(lines,"%%"));
writelines(lines(1:sections(3)-1),fullfile(tc.TestData.folder,'capture_lo_frame.m'),'Encoding','UTF-8');
tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(tc.TestData.root));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(tc.TestData.folder));
capture_lo_frame;

tc.verifyTrue(hilCfg.dso.singleChannelOnly);
commands = ["*CLS";":CHANnel1:DISPlay OFF";":CHANnel2:DISPlay ON"; ...
    ":ACQuire:SRATe:ANALog:AUTO OFF";":ACQuire:SRATe:ANALog 80000000000";":TRIGger:EDGE:SOURce AUX"];
tc.verifyEqual(dsoCapture.scpiLog(ismember(dsoCapture.scpiLog,commands)),commands);
end

function test_file_replay_short_session(tc)
%TEST_FILE_REPLAY_SHORT_SESSION 从工程外用短会话名回放本通道记录。
% 功能说明：自动选择本通道最新 MAT 和会话量化表，验证零首点及时间窗右端裁剪。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionPath = tempname(fullfile(tc.TestData.root,'results'));
[~,sessionDir] = fileparts(sessionPath);
[created,msg] = mkdir(sessionPath);
tc.assertTrue(created && isempty(msg),msg);
tc.addTeardown(@rmdir,sessionPath,'s');
tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(tc.TestData.folder));
tc.assertFalse(isfolder(sessionDir));
uxrFolder = fullfile(sessionPath,'uxr');
mkdir(uxrFolder);
save(fullfile(uxrFolder,'first_ch4.mat'),'sessionDir');
wave = mock_lo_waveform(fullfile(sessionPath,'lo_pushed_table.json'),70,180e-6);
writelines('{"targets":[{"R0_m":800,"v_radial_mps":10}]}',fullfile(sessionPath,'targets_truth.json'));
capture = struct('voltageV',wave.voltageV,'sampleRateHz',40e9,'timeOriginSec',0,'channel',2);
matPath = fullfile(uxrFolder,'lo_debug_ch2_20260101_120000_000.mat');
save(matPath,'capture','-v6');
capture = struct('voltageV',zeros(1024,1),'sampleRateHz',200e6,'timeOriginSec',0,'channel',2);
save(fullfile(uxrFolder,'uxr_newer_ch2.mat'),'capture');
save(fullfile(uxrFolder,'zzz_ch1.mat'),'sessionDir');
captureSource = 'file';
dsoIp = "";
figVisible = 'off';
hil_lo_live_debug;

tc.verifyEqual(captureSource,'file');
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(inspectSessionDir,string(sessionPath));
tc.verifyEqual(inspectMatPath,string(matPath));
tc.verifyEqual(dsoCapture.sourcePath,string(matPath));
tc.verifyEqual(dsoCapture.channel,2);
tc.verifyEqual(loCapture.timeOriginSec,0);
tc.verifyEqual(loReport.waveformInfo.sampleRateHz,40e9);
tc.verifyTrue(loReport.passed,loReport.summaryReason);
tc.verifyEqual(loPulse.matchedCount,1);
tc.verifyEqual(loDelayTable.ExpectedUs,70,'AbsTol',1e-10);
tc.verifyEqual(loDelayTable.MeasuredUs,70,'AbsTol',1e-4);
tc.verifyEqual(loWindowUs,[50 180],'AbsTol',1e-8);
tc.verifyEqual(char(figLoTfSpec.Visible),figVisible);
tc.verifyEqual(fileparts(inspectSaveDir),fullfile(string(uxrFolder),'lo_debug'));
tc.verifyFalse(isfolder(inspectSaveDir));
end

function test_file_rate_filter_and_legacy_path(tc)
%TEST_FILE_RATE_FILTER_AND_LEGACY_PATH 排除 RV 记录并验证显式历史 CH4。
% 功能说明：先仅放入低采样率文件，再验证通用高速记录和显式历史路径。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查错误标识、采样率和实际通道。
sessionDir = tc.TestData.folder;
captureSource = 'file';
figVisible = 'off';
loPulseWidthSec = 32e-9;
capture = struct('voltageV',zeros(8192,1,'single'),'sampleRateHz',200e6,'channel',2);
save(fullfile(sessionDir,'uxr_rv_ch2.mat'),'capture');
errorId = '';
try
    hil_lo_live_debug;
catch err
    errorId = err.identifier;
end
tc.assertEqual(errorId,'hil:MissingCapture');
capture.sampleRateHz = 40e9;
rfPath = fullfile(sessionDir,'rf_ch2.mat');
save(rfPath,'capture');
hil_lo_live_debug;
tc.verifyEqual(inspectMatPath,string(rfPath));
tc.verifyEqual(dsoCapture.sampleRateHz,40e9);
capture.channel = 4;
captureMatPath = fullfile(sessionDir,'lo_debug_ch4_legacy.mat');
save(captureMatPath,'capture');
hil_lo_live_debug;
tc.verifyEqual(dsoCapture.channel,4);
tc.verifyEqual(inspectMatPath,string(captureMatPath));
end

function test_short_workspace_record(tc)
%TEST_SHORT_WORKSPACE_RECORD 验证短记录、目标初距先验和漏检显示。
% 功能说明：用零电压直接进入 workspace 分支，默认局部窗在记录之外，应回退至整段。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
captureSource = 'workspace';
dsoIp = "";
figVisible = 'off';
sessionDir = tc.TestData.folder;
writelines('{"targets":[{"R0_m":7.5,"v_radial_mps":0}]}',fullfile(sessionDir,'targets_truth.json'));
loPulseWidthSec = 32e-9;
dsoCapture = struct('voltageV',zeros(8192,1,'single'),'sampleRateHz',64e9,'timeOriginSec',1.2e-3);
hil_lo_live_debug;

tc.verifyEqual(captureSource,'workspace');
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(dsoCapture.timeOriginSec,1.2e-3);
tc.verifyEqual(loCapture.timeOriginSec,0);
tc.verifyEqual(loPrior.biasMode,"isar");
tc.verifyEqual(loPrior.targetRangeM,7.5);
tc.verifyEqual(loDelayTable.ExpectedUs,(50e-9-20e6*loPulseWidthSec/6e9)*1e6,'AbsTol',1e-12);
tc.verifyEqual(loPsdNfft,8192);
tc.verifyEqual(loWindowUs,[0 0.128],'AbsTol',1e-12);
tc.verifyEqual(loReport.verdict,"FAIL");
tc.verifyEqual(loDelayTable.Status,"MISSING");
tc.verifyTrue(isnan(loDelayTable.MeasuredUs));
tc.verifyEqual(char(figLoEval.Visible),figVisible);
tc.verifyFalse(isfolder(inspectSaveDir));
end

function wave = mock_lo_waveform(tablePath,delayUs,durationSec)
%MOCK_LO_WAVEFORM 构造单路全带宽实射频并写入含空闲槽的量化表。
% 功能说明：复用公共库生成 100 µs、12–18 GHz、峰值 1 V 的 LFM，仅为有效脉宽生成双精度数据。
% 输入参数：tablePath - 标量文本路径，delayUs - 标量起点 (µs)，durationSec - 标量记录时长 (s)。
% 输出参数：wave - 标量 struct，含 N×1 single 实电压 (V)、采样间隔 (s) 和量化步长 (V/码)。
fsHz = 40e9;
pulse = single(signal.LFM_wave(12e9,18e9,100e-6,0,fsHz));
voltageV = zeros(round(durationSec*fsHz),1,'single');
first = round(delayUs*1e-6*fsHz)+1;
voltageV(first:first+numel(pulse)-1) = pulse;
wave = struct('voltageV',voltageV,'xinc',1/fsHz,'yinc',1/30000);
pushed = struct('lo_active_targets',1,'lo_quantized_delays_us',[delayUs zeros(1,9)]);
writelines(jsonencode(pushed),tablePath,'Encoding','UTF-8');
end

function verify_exports(tc,folder,figures,delays,bands)
%VERIFY_EXPORTS 检查图窗、两张 PNG 与两份 CSV。
% 功能说明：核对图窗布局和时频矩阵上限，回读文件检查格式和数值。
% 输入参数：tc - 标量测试用例，folder - 目录文本，figures - 1×2 Figure，delays 和 bands 为结果表。
% 输出参数：无，检查结果由 tc 记录。
tc.assertTrue(all(isgraphics(figures,'figure')));
for fig = figures
    tc.verifyEqual(char(fig.Visible),'off');
end
tc.verifyNumElements(findall(figures(1),'Type','axes'),3);
tc.verifyNumElements(findall(figures(2),'Type','axes'),4);
tf = findall(figures(1),'Type','image');
tc.assertNumElements(tf,1);
tc.verifyLessThanOrEqual(size(tf.CData,2),1600);
tc.verifyEqual(reshape(tf.YData([1 end]),1,2),[10 20],'AbsTol',0.02);
for file = ["lo_tf_spectrum.png","lo_pulse_compression_eval.png"]
    info = imfinfo(fullfile(folder,file));
    tc.verifyEqual(info.Format,'png');
    tc.verifyGreaterThan(min(info.Width,info.Height),300);
end
savedDelays = readtable(fullfile(folder,'lo_delay_table.csv'),'TextType','string');
savedBands = readtable(fullfile(folder,'lo_band_power.csv'));
tc.verifyEqual(savedDelays.Properties.VariableNames,delays.Properties.VariableNames);
tc.verifyEqual(savedDelays.MeasuredUs,delays.MeasuredUs,'AbsTol',1e-9);
tc.verifyEqual(savedDelays.Status,delays.Status);
tc.verifyEqual(savedBands.Properties.VariableNames,bands.Properties.VariableNames);
tc.verifyEqual(savedBands.PowerDbm,bands.PowerDbm,'AbsTol',1e-9);
end
