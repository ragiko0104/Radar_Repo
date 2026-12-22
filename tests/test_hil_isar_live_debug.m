function tests = test_hil_isar_live_debug
%TEST_HIL_ISAR_LIVE_DEBUG 离线验证三机箱拍频成像分节调试脚本。
%
% 功能说明：
%   用合成拍频和临时会话验证编辑器分节、模拟采集、同帧调参、回放、目标选择和防覆盖导出。
%
% 输入参数：
%   无。使用 runtests('tests/test_hil_isar_live_debug.m') 运行。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组，无需连接仪器。
tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 初始化工程并记录脚本位置。
% 功能说明：测试套件完成时恢复原搜索路径。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，路径及分节信息写入 tc.TestData。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
tc.TestData.root = root;
tc.TestData.script = fullfile(root,'code','hil_isar_live_debug.m');
tc.TestData.lines = readlines(tc.TestData.script,'Encoding','UTF-8');
tc.TestData.sections = find(startsWith(tc.TestData.lines,"%%"));
end

function setup(tc)
%SETUP 分配独立临时目录并隔离图窗。
% 功能说明：只清理本次测试新增的图窗和临时文件。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，目录写入 tc.TestData。
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
tc.TestData.folder = tmp.Folder;
existing = findall(groot,'Type','figure');
tc.addTeardown(@() delete(setdiff(findall(groot,'Type','figure'),existing)));
end

function test_temporary_editor_section(tc)
%TEST_TEMPORARY_EDITOR_SECTION 模拟 Ctrl+Enter 单独执行第 1 节。
% 功能说明：从工程根目录和 code 目录按名称运行编辑器临时文件，核对默认值和路径。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
root = tc.TestData.root;
lines = tc.TestData.lines;
sections = tc.TestData.sections;
tc.assertNumElements(sections,4);
tc.verifyFalse(any(startsWith(strip(lines),"function ")));
tc.verifyLessThanOrEqual(max(strlength(lines)),120);
editorDir = fullfile(tc.TestData.folder,'Editor');
mkdir(editorDir);
writelines(lines(1:sections(2)-1),fullfile(editorDir,'LiveEditorEvaluationHelperIsar.m'),'Encoding','UTF-8');
tc.applyFixture(matlab.unittest.fixtures.PathFixture(editorDir));
for folder = {root,fullfile(root,'code')}
    tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(folder{1}));
    LiveEditorEvaluationHelperIsar;
    tc.verifyEqual(inspectRoot,root);
    tc.verifyEqual(project_root,root);
    tc.verifyEqual(which('bench_apply_targets_config'),fullfile(root,'bench','matlab','bench_apply_targets_config.m'));
    tc.verifyEqual(dsoIp,'192.168.1.2');
    tc.verifyEqual(dsoTriggerSource,'AUX');
    tc.verifyEqual(dsoChannel,1);
    tc.verifyEqual(dsoSampleRateHz,200e6);
    tc.verifyEqual(dsoCaptureDurationSec,33.3e-3);
    tc.verifyEqual(dsoTimebasePositionSec,0);
    tc.verifyEqual(captureSource,'live');
    tc.verifyFalse(dsoUseMock);
    tc.verifyTrue(enableSaveCapture);
    tc.verifyFalse(enableSaveOutputs);
    tc.verifyEqual(motionSource,'auto');
    tc.verifyEqual(motionFrameIndex,'last');
    tc.verifyEqual(exist('dsoCapture','var'),0);
end
end

function test_live_mock_capture_manifest_and_retune(tc)
%TEST_LIVE_MOCK_CAPTURE_MANIFEST_AND_RETUNE 验证复合帧模拟直采、下发先验和同帧调参。
% 功能说明：对比 Q5 与 CSV，验证切片、逐 PRI 评估、重复导出，再分别试调距离和切回真值。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionDir = tc.TestData.folder;
saveDir = fullfile(sessionDir,'export');
writelines('{"targets":[{"R0_m":12050,"v_radial_mps":25,"a_radial_mps2":-3}]}', ...
    fullfile(sessionDir,'targets_truth.json'));
firstRow = "{""rv_frame_id"":41,""hrrp_frame_id"":42,""targets_q5"":[[384000,800]]}";
lastRow = "{""rv_frame_id"":42,""hrrp_frame_id"":43,""range_offset_m"":-90,""targets_q5"":[[385296,-400]]}";
writelines([firstRow;lastRow],fullfile(sessionDir,'frame_manifest.jsonl'));
writelines(["frame_id,target_index,range_m,vel_mps";"42,0,12131,22"],fullfile(sessionDir,'rv_frames.csv'));
captureSource = 'live';
motionSource = 'auto';
dsoUseMock = true;
mockWaveform = mock_isar_waveform(1);
figVisible = 'off';
enableSaveCapture = true;
enableSaveOutputs = true;
run(tc.TestData.script);

tc.verifyEqual(captureSource,'live');
tc.verifyEqual(motionSource,'auto');
tc.verifyEqual(hilCfg.dso.useMock,dsoUseMock);
tc.verifyEqual(dsoCapture.channel,1);
tc.verifyEqual(dsoCapture.sampleRateHz,200e6,'AbsTol',eps(200e6));
tc.verifyClass(dsoCapture.voltageV,'single');
tc.verifyNumElements(dsoCapture.voltageV,6660000);
tc.verifyEqual(numel(dsoCapture.voltageV),numel(mockWaveform.voltageV));
tc.verifyTrue(any(dsoCapture.scpiLog == ":ACQuire:POINts:ANALog 6660000"));
tc.verifyTrue(all(ismember([":TRIGger:EDGE:SOURce AUX",":TRIGger:EDGE:SLOPe NEG", ...
    ":TRIGger:LEVel AUX,0.4"],dsoCapture.scpiLog)));
tc.verifyError(@() conn.query('*OPC?'),'hil:DsoClosed');
tc.verifyEqual(isfile(inspectMatPath),enableSaveCapture);
tc.verifyNumElements(dir(fullfile(saveDir,'isar_debug_ch1_*.mat')),1);
original = load(inspectMatPath,'capture');
tc.verifyEqual(dsoCapture,original.capture);
tc.verifyEqual(loadedMotion.source,"manifest");
tc.verifyEqual(loadedMotion.frameId,42);
tc.verifyEqual(loadedMotion.hrrpFrameId,43);
tc.verifyEqual(loadedMotion.targetsCount,1);
tc.verifyEqual(loadedMotion.rangeM,12040.5);
tc.verifyEqual(loadedMotion.velocityMps,-12.5);
tc.verifyEqual(isarRes.scene.priorRangeM,loadedMotion.rangeM);
tc.verifyEqual(isarRes.scene.priorVelocityMps,loadedMotion.velocityMps);
tc.verifyEqual(isarRes.hilPreprocess.segmentOffsetSec,1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(isarRes.scene.pulseTimeSec(1),1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(isarRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(isarRes.sharedParameters.rcmcSearchRadiusBins,250);
tc.verifyEqual(isarRes.sharedParameters.loTrackingMode,"MOVING_QUANTIZED_400MHZ");
tc.verifyEqual(isarRes.sharedParameters.cropWindowMode,"FIXED_FIRST_PULSE");
tc.verifyEqual(isarRes.sharedParameters.phaseCompensationMode,"VARIANCE_UNIT");
tc.verifyTrue(all(isarRes.post.valid));
tc.verifySize(isarRes.post.hrrfAligned{1},[32 1024]);
tc.verifySize(isarRes.post.image{1},[256 1024]);
tc.verifyTrue(isarAssessDetail.valid);
tc.verifySize(isarMetricsTable,[1 5]);
tc.verifyTrue(all(isfinite(table2array(isarMetricsTable)),'all'));
tc.verifyEqual(validPulseCount,32);
tc.verifyEqual(isarPriTable.PeakHz,repmat(20e6,32,1),'AbsTol',1);
tc.verifyEqual(isarPriTable.Samples,repmat(200000,32,1));
tc.verifyGreaterThanOrEqual(min(isarPriTable.SnrDb),25);
tc.verifyEqual(saveOpts.enable,enableSaveOutputs);
tc.verifyEqual(inspectSaveDir,string(saveDir));
tc.verifyEqual(char(figIsarRawHrrp.Visible),figVisible);
tc.verifyEqual(char(figIsarImage.Visible),figVisible);
tc.verifyNumElements(findall(figIsarRawHrrp,'Type','axes'),3);
tc.verifyNumElements(findall(figIsarImage,'Type','axes'),4);
tc.verifyEqual(plotTargetIndex,1);
tc.verifyEmpty(plotRangeHalfWidthM);
fullXLim = axIsarImage.XLim;
tc.verifyLessThanOrEqual(fullXLim(1),isarRangeM(1));
tc.verifyGreaterThanOrEqual(fullXLim(2),isarRangeM(end));
verify_exports(tc,inspectSaveDir,isarMetricsTable,isarPriTable,isarMotionTable);

% 复制分节到独立脚本，模拟单独执行。用原文件的修改时间检测覆盖。
lines = tc.TestData.lines;
sections = tc.TestData.sections;
processFile = fullfile(sessionDir,'process_isar_frame.m');
plotFile = write_plot_section(tc);
writelines(lines(sections(3):sections(4)-1),processFile,'Encoding','UTF-8');
oldFiles = dir(fullfile(saveDir,'isar_*.*'));
plotRangeHalfWidthM = 1.5;
run(plotFile);
tc.verifyEqual(axIsarImage.XLim,[max(isarRangeM(1),isarQuality.peakRange-1.5) ...
    min(isarRangeM(end),isarQuality.peakRange+1.5)],'AbsTol',1e-10);
tc.verifyEqual(fileparts(inspectSaveDir),string(saveDir));
verify_exports(tc,inspectSaveDir,isarMetricsTable,isarPriTable,isarMotionTable);
newFiles = dir(fullfile(saveDir,'isar_*.*'));
tc.verifyEqual([newFiles.datenum],[oldFiles.datenum]);

% 只运行后处理。实测微调始终以原距离为基准，改用真值时不再叠加 5 m。
dsoIp = "";
captureSource = 'workspace';
originalMotion = loadedMotion;
rcmcRadiusBins = 60;
motionRangeOffsetM = 5;
phaseCompMode = 'none';
segmentOffsetSec = 5e-9;
run(processFile);
tc.verifyEqual(priorMotion.rangeM,originalMotion.rangeM+motionRangeOffsetM);
tc.verifyEqual(isarRes.scene.priorRangeM,priorMotion.rangeM);
tc.verifyEqual(char(isarRes.sharedParameters.phaseCompensationMode),upper(phaseCompMode));
tc.verifyEqual(isarRes.hilPreprocess.segmentOffsetSec,1.2e-3+segmentOffsetSec,'AbsTol',1e-15);
tc.verifyEqual(loadedMotion,originalMotion);
useMeasuredMotion = false;
enableSaveOutputs = false;
plotRangeHalfWidthM = Inf;
run(processFile);
run(plotFile);
tc.verifyEqual(axIsarImage.XLim,fullXLim,'AbsTol',1e-10);
tc.verifyFalse(useMeasuredMotion);
tc.verifyFalse(enableSaveOutputs);
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(captureSource,'workspace');
tc.verifyEmpty(priorMotion);
tc.verifyEqual(isarRes.scene.priorSource,"truth");
tc.verifyEqual(isarRes.scene.priorRangeM,isarScene.truth.R0);
tc.verifyEqual(isarRes.sharedParameters.rcmcSearchRadiusBins,rcmcRadiusBins);
tc.verifySize(isarRes.post.rcmcCorrelationScore{1},[32 121]);
tc.verifyTrue(all(isarRes.post.valid));
tc.verifyEqual(isarMotionTable.RangeOffsetM,0);
tc.verifyEqual(isarMotionTable.Source,"truth");
tc.verifyEqual(loadedMotion,originalMotion);
tc.verifyEqual(dsoCapture,original.capture);
tc.verifyNumElements(dir(fullfile(saveDir,'*.mat')),1);
end

function test_file_replay_rv_csv_short_session(tc)
%TEST_FILE_REPLAY_RV_CSV_SHORT_SESSION 从外部目录用短会话名回放短记录。
% 功能说明：选择指定 RV 帧并按槽号排序，验证时基、B 模式、会话半径及第二个目标成像。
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
writelines('{"mode":"B","rcmcRadius":72}',fullfile(sessionPath,'session_meta.json'));
writelines('{"targets":[{"R0_m":12050,"v_radial_mps":25},{"R0_m":20050,"v_radial_mps":-8}]}', ...
    fullfile(sessionPath,'targets_truth.json'));
writelines(["frame_id,target_index,range_m,vel_mps,r_q5,v_q5";"17,1,20048,-9,641536,-288"; ...
    "17,0,12052,24,385664,768";"21,0,12060,26,385920,832";"21,1,20040,-10,641280,-320"], ...
    fullfile(sessionPath,'rv_frames.csv'));
wave = mock_isar_waveform(2);
capture = struct('voltageV',wave.voltageV(240001:end),'sampleRateHz',200e6,'channel',1,'timeOriginSec',1.2e-3);
matPath = fullfile(uxrFolder,'uxr_session_ch1.mat');
save(matPath,'capture','-v6');
save(fullfile(uxrFolder,'zzz_ch2.mat'),'sessionDir');
save(fullfile(uxrFolder,'lo_debug_ch1_newer.mat'),'sessionDir');
captureSource = 'file';
motionSource = 'rv_csv';
motionFrameIndex = 17;
plotTargetIndex = 2;
dsoIp = "";
figVisible = 'off';
hil_isar_live_debug;

tc.verifyEqual(captureSource,'file');
tc.verifyEqual(motionSource,'rv_csv');
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(inspectSessionDir,string(sessionPath));
tc.verifyEqual(inspectMatPath,string(matPath));
tc.verifyEqual(dsoCapture.sourcePath,string(matPath));
tc.verifyEqual(dsoCapture.voltageV,capture.voltageV);
tc.verifyEqual(loadedMotion.source,"rv_csv");
tc.verifyEqual(loadedMotion.frameId,motionFrameIndex);
tc.verifyEqual(loadedMotion.rangeM,[12052;20048]);
tc.verifyEqual(loadedMotion.velocityMps,[24;-9]);
tc.verifyEqual(isarRes.scene.priorRangeM,loadedMotion.rangeM);
tc.verifyEqual(isarRes.sharedParameters.rcmcSearchRadiusBins,72);
tc.verifyEqual(isarRes.sharedParameters.cropWindowMode,"MOVING_VELOCITY");
tc.verifyEqual(isarRes.sharedParameters.loTrackingMode,"MOVING_CONTINUOUS");
tc.verifyEqual(isarRes.hilPreprocess.segmentOffsetSec,1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(isarRes.hilPreprocess.timeOriginSec,capture.timeOriginSec);
tc.verifyEqual(isarRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(validPulseCount,32);
tc.verifyTrue(all(isarRes.post.valid));
tc.verifyTrue(all([isarAssessDetail.valid]));
tc.verifyEqual(isarMetricsTable.Target,[1;2]);
tc.verifyEqual(isarTarget,plotTargetIndex);
tc.verifyEqual(char(figIsarImage.Visible),figVisible);
tc.verifyEqual(fileparts(inspectSaveDir),fullfile(string(uxrFolder),'isar_debug'));
tc.verifyFalse(isfolder(inspectSaveDir));
end

function test_plot_target_grid_and_exports(tc)
%TEST_PLOT_TARGET_GRID_AND_EXPORTS 验证同一帧的多目标网格与防覆盖导出。
% 功能说明：用含重复编号的列向量选目标，再用 all 重绘，检查 HRRP、各主峰窗口、色标和导出文件。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionDir = tc.TestData.folder;
saveDir = fullfile(sessionDir,'export');
writelines('{"targets":[{"R0_m":12050,"v_radial_mps":25},{"R0_m":20050,"v_radial_mps":-8}]}', ...
    fullfile(sessionDir,'targets_truth.json'));
writelines(["frame_id,target_index,range_m,vel_mps";"17,0,12052,24";"17,1,20048,-9"], ...
    fullfile(sessionDir,'rv_frames.csv'));
wave = mock_isar_waveform(2);
dsoCapture = struct('voltageV',wave.voltageV(240001:end),'sampleRateHz',200e6,'timeOriginSec',1.2e-3);
captureSource = 'workspace';
mode = 'B';
figVisible = 'off';
enableSaveOutputs = true;
plotTargetIndex = uint8([2;1;2]);
run(tc.TestData.script);

tc.assertTrue(all([isarAssessDetail.valid]));
expectedTargets = [2 1];
tc.verifyEqual(plotTargets,expectedTargets);
tc.verifyEqual(isarTarget,2);
tc.verifyTrue(startsWith(axIsarHrrp.Title.String,'目标 2'));
tc.verifyEqual(char(figIsarRawHrrp.Visible),figVisible);
tc.verifyEqual(char(figIsarImage.Visible),figVisible);
tc.verifyNumElements(findall(figIsarRawHrrp,'Type','axes'),3);
tc.verifyNumElements(findall(figIsarImage,'Type','axes'),2);
tc.verifyNumElements(findall(figIsarImage,'Type','colorbar'),1);
tc.verifyEqual(imageLayout.GridSize,[1 2]);
for k = 1:numel(expectedTargets)
    target = expectedTargets(k);
    ax = axIsarImage(k);
    peakM = isarAssessDetail(target).peakRange;
    rangeAxisM = isarRes.post.rangeAxisM{target};
    tc.verifyEqual(ax.Layout.Tile,k);
    tc.verifyTrue(startsWith(ax.Title.String,sprintf('T%d | 熵',target)));
    tc.verifyEqual(ax.CLim,[-45 0]);
    tc.verifyEqual(ax.XLim,[max(rangeAxisM(1),peakM-3) min(rangeAxisM(end),peakM+3)],'AbsTol',1e-10);
end
tc.verifyEqual(inspectSaveDir,string(saveDir));
verify_exports(tc,inspectSaveDir,isarMetricsTable,isarPriTable,isarMotionTable);
oldFiles = dir(fullfile(saveDir,'isar_*.*'));

plotFile = write_plot_section(tc);
plotTargetIndex = 'all';
plotRangeHalfWidthM = Inf;
run(plotFile);
tc.verifyEqual(plotTargets,1:nTargets);
tc.verifyEqual(isarTarget,1);
tc.verifyNumElements(findall(figIsarRawHrrp,'Type','axes'),3);
tc.verifyNumElements(findall(figIsarImage,'Type','axes'),nTargets);
for k = 1:nTargets
    tc.verifyEqual(axIsarImage(k).XLim,isarRes.post.rangeAxisM{k}([1 end]),'AbsTol',1e-10);
end
tc.verifyEqual(fileparts(inspectSaveDir),string(saveDir));
verify_exports(tc,inspectSaveDir,isarMetricsTable,isarPriTable,isarMotionTable);
newFiles = dir(fullfile(saveDir,'isar_*.*'));
tc.verifyEqual([newFiles.datenum],[oldFiles.datenum]);

% 构造边缘主峰和无效图像，只重跑第 4 节，分别检查裁切和全轴回退。
enableSaveOutputs = false;
plotTargetIndex = "AlL";
plotRangeHalfWidthM = 1.25;
isarAssessDetail(1).peakRange = isarRangeM(1);
isarAssessDetail(2).valid = false;
isarAssessDetail(2).peakRange = NaN;
run(plotFile);
tc.verifyEqual(axIsarImage(1).XLim,isarRangeM(1)+[0 1.25],'AbsTol',1e-10);
tc.verifyEqual(axIsarImage(2).XLim,isarRes.post.rangeAxisM{2}([1 end]),'AbsTol',1e-10);
tc.verifyTrue(contains(axIsarImage(2).Title.String,'无效'));
end

function test_invalid_plot_options(tc)
%TEST_INVALID_PLOT_OPTIONS 验证非法目标选择和距离半宽均在绘图前报错。
% 功能说明：独立执行第 4 节，按参数核对异常标识。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
plotFile = write_plot_section(tc);
for value = {0,3,[1 3],[],1.5,NaN,Inf,1i,ones(2),'bad',["all" "all"]}
    tc.verifyError(@() run_plot_options(plotFile,value{1},[]),'hil:PlotTargetIndex');
end
for value = {0,-1,-Inf,NaN,1i,[1 2],"3"}
    tc.verifyError(@() run_plot_options(plotFile,1,value{1}),'hil:PlotRangeHalfWidthM');
end
end

function test_workspace_motion_fallback(tc)
%TEST_WORKSPACE_MOTION_FALLBACK 验证工作区短记录、实测来源切换和无会话回退。
% 功能说明：回放零时标的 32 ms 拍频，重新执行第 2 节以核对指定帧和默认 10 目标。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查结果由 tc 记录。
sessionDir = tc.TestData.folder;
dryDir = fullfile(sessionDir,'dryrun_001');
mkdir(dryDir);
writelines('{"targets":[{"R0_m":12050,"v_radial_mps":25,"a_radial_mps2":-3}]}', ...
    fullfile(sessionDir,'targets_truth.json'));
writelines(["frame_id,target_idx,range_m,vel_mps";"9,0,12045,21"],fullfile(dryDir,'rv_frames.csv'));
wave = mock_isar_waveform(1);
dsoCapture = struct('voltageV',wave.voltageV(240001:6640000),'sampleRateHz',200e6,'timeOriginSec',0);
captureSource = 'workspace';
dsoIp = "";
figVisible = 'off';
phaseCompMode = 'MODEL_CA';
hil_isar_live_debug;
tc.verifyEqual(captureSource,'workspace');
tc.verifyEqual(dsoIp,"");
tc.verifyEqual(char(figIsarRawHrrp.Visible),figVisible);
tc.verifyEqual(loadedMotion.source,"rv_csv");
tc.verifyEqual(loadedMotion.frameId,9);
tc.verifyEqual(loadedMotion.rangeM,12045);
tc.verifyEqual(isarRes.hilPreprocess.segmentOffsetSec,0);
tc.verifyEqual(isarRes.hilPreprocess.paddedSamples,0);
tc.verifyEqual(isarRes.scene.pulseTimeSec(1),1.2e-3,'AbsTol',1e-15);
tc.verifyEqual(char(isarRes.post.phaseReferenceMode),phaseCompMode);
tc.verifyEqual(isarRes.scene.priors.accelerationMps2,-3,'AbsTol',1e-9);
tc.verifyTrue(all(isarRes.post.valid));
tc.verifyEqual(validPulseCount,32);
tc.verifyFalse(isfolder(inspectSaveDir));

% 只换先验。指定 RV 帧号，避免把 HRRP 帧号或末行误用作索引。
lines = tc.TestData.lines;
sections = tc.TestData.sections;
loadFile = fullfile(sessionDir,'load_isar_frame.m');
writelines(lines(sections(2):sections(3)-1),loadFile,'Encoding','UTF-8');
firstRow = "{""rv_frame_id"":8,""hrrp_frame_id"":9,""sent_targets"":[{""range_m"":12044,""vel_mps"":23}]}";
lastRow = "{""rv_frame_id"":9,""hrrp_frame_id"":10,""targets_q5"":[[385632,672]]}";
writelines([firstRow;lastRow],fullfile(sessionDir,'frame_manifest.jsonl'));
motionFrameIndex = 8;
run(loadFile);
tc.verifyEqual(loadedMotion.source,"manifest");
tc.verifyEqual(loadedMotion.frameId,motionFrameIndex);
tc.verifyEqual(loadedMotion.rangeM,12044);
sessionDir = '';
run(loadFile);
tc.verifyEmpty(sessionDir);
tc.verifyEqual(loadedMotion.source,"truth");
tc.verifyEqual(loadedMotion.targetsCount,10);
tc.verifyEqual(loadedMotion.rangeM,scene.truth.R0);
tc.verifyEqual(loadedMotion.velocityMps,scene.truth.v_radial0);
tc.verifyEqual(dsoCapture.voltageV,wave.voltageV(240001:6640000));
end

function plotFile = write_plot_section(tc)
%WRITE_PLOT_SECTION 将第 4 节写为可独立执行的临时脚本。
% 功能说明：复用测试套件读取的分节边界，模拟同帧重绘。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：plotFile - 行字符向量，临时脚本绝对路径。
plotFile = fullfile(tc.TestData.folder,'plot_isar_frame.m');
writelines(tc.TestData.lines(tc.TestData.sections(4):end),plotFile,'Encoding','UTF-8');
end

function run_plot_options(plotFile,plotTargetIndex,plotRangeHalfWidthM)
%RUN_PLOT_OPTIONS 在独立工作区运行第 4 节的参数校验。
% 功能说明：仅提供双目标校验所需变量，预期在读取图像前抛出异常。
% 输入参数：plotFile - 脚本路径，plotTargetIndex、plotRangeHalfWidthM - 待校验的目标和半宽 (m)。
% 输出参数：无。
nTargets = 2;
figVisible = 'off';
enableSaveOutputs = false;
run(plotFile);
end

function wave = mock_isar_waveform(nTargets)
%MOCK_ISAR_WAVEFORM 生成 200 MSa/s 的 33.3 ms 实拍频记录。
% 功能说明：RV 段放置 7 MHz 干扰，32 个 PRI 含 100 µs 门控拍频，末尾留 0.1 ms。
% 输入参数：nTargets - 1×1 double，1 表示 20 MHz 单目标，2 时叠加 45 MHz。
% 输出参数：wave - 1×1 struct，含 6660000×1 single 电压 (V)、采样间隔 (s) 和步长 (V/码)。
fsHz = 200e6;
timeSec = (0:19999).'/fsHz;
pulseV = zeros(200000,1,'single');
pulseV(16001:36000) = single(0.2*sin(2*pi*20e6*timeSec));
if nTargets == 2
    pulseV(26601:46600) = pulseV(26601:46600) + single(0.1*sin(2*pi*45e6*timeSec));
end
rvV = single(0.4*sin(2*pi*7e6*(0:239999).'/fsHz));
wave = struct('voltageV',[rvV;repmat(pulseV,32,1);zeros(20000,1,'single')],'xinc',1/fsHz,'yinc',1/30000);
end

function verify_exports(tc,folder,metrics,priTable,motion)
%VERIFY_EXPORTS 检查两张图与两份可回读的结果表。
% 功能说明：验证 PNG 格式和尺寸、逐目标图像指标、逐脉冲 SNR 及实际使用的运动先验。
% 输入参数：tc - 标量测试用例，folder - 标量目录文本，metrics、priTable、motion 为结果表。
% 输出参数：无，检查结果由 tc 记录。
tc.verifyNumElements(dir(fullfile(folder,'*.png')),2);
tc.verifyNumElements(dir(fullfile(folder,'*.csv')),2);
for file = ["isar_raw_hrrp.png","isar_image_eval.png"]
    info = imfinfo(fullfile(folder,file));
    tc.verifyEqual(info.Format,'png');
    tc.verifyGreaterThan(min(info.Width,info.Height),300);
end
saved = readtable(fullfile(folder,'isar_metrics.csv'));
tc.verifyEqual(saved{:,metrics.Properties.VariableNames},table2array(metrics),'AbsTol',1e-9);
tc.verifyEqual(saved.ValidPulseCount,repmat(nnz(priTable.Valid),height(metrics),1));
tc.verifyEqual(saved{:,end-31:end},repmat(priTable.SnrDb.',height(metrics),1),'AbsTol',1e-9);
used = readtable(fullfile(folder,'isar_motion_prior.csv'),'TextType','string');
tc.verifyEqual(used.Source,motion.Source);
tc.verifyEqual(used.FrameId,motion.FrameId);
tc.verifyEqual(used.RangeM,motion.RangeM,'AbsTol',1e-9);
tc.verifyEqual(used.VelocityMps,motion.VelocityMps,'AbsTol',1e-9);
end
