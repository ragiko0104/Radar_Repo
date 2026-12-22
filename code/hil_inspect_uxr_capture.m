%% 1. 顶部可调参数与路径初始化
% 按 Ctrl+Enter 顺序运行各节。已有变量优先，可选中赋值语句按 F9 改值。
% 切换通道时将 captureMatPath 置空，再从第 2 节开始。脚本只读离线记录。
if ~exist('sessionDir','var'),       sessionDir = ''; end          % 空时读 results/.current_session
if ~exist('captureMatPath','var'),   captureMatPath = ''; end      % 空时取该通道最新记录
if ~exist('channelMode','var'),      channelMode = 'rv'; end       % rv (CH2，兼容历史 CH3) / isar (CH1)
if ~exist('rvSpectrumMode','var'),   rvSpectrumMode = 'floating'; end % floating / fixedPoint / idealTime
if ~exist('plotPulseIndex','var'),   plotPulseIndex = 1; end       % RV 脉冲序号，从 1 开始
if ~exist('isarTargetIndex','var'),  isarTargetIndex = 1; end      % 真值列表中的序号，从 1 开始
if ~exist('doStandardAssess','var'), doStandardAssess = true; end
if ~exist('doStandardPlot','var'),   doStandardPlot = false; end
if ~exist('figVisible','var'),       figVisible = 'on'; end
if ~exist('enableSave','var'),       enableSave = false; end
if ~exist('saveSubdir','var'),       saveSubdir = 'manual_inspect'; end

% Ctrl+Enter 可能返回编辑器临时脚本的路径，须以启动文件确认工程根目录。
inspectRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(inspectRoot) || ~isfile(fullfile(inspectRoot,'startup_project.m'))
    try
        inspectEditorRoot = fileparts(fileparts(matlab.desktop.editor.getActiveFilename));
    catch
        inspectEditorRoot = '';  % 无头模式下编辑器可能不可用
    end
    inspectRoots = {inspectEditorRoot,pwd,fileparts(pwd)};
    inspectRoots = inspectRoots(~cellfun('isempty',inspectRoots));
    inspectIdx = find(isfile(fullfile(inspectRoots,'startup_project.m')),1);
    assert(~isempty(inspectIdx),'hil:MissingStartup', ...
        '未找到 startup_project.m，请先 cd 到 RV_ISAR_Path 根目录，再运行第 1 节。');
    inspectRoot = inspectRoots{inspectIdx};
end
run(fullfile(inspectRoot,'startup_project.m'));
addpath(fullfile(inspectRoot,'bench','matlab'));

%% 2. 加载示波器 .mat 与会话真值场景
% 保留两个空路径开关，重复执行本节时重新解析会话和最新记录。
mustBeTextScalar(sessionDir);
mustBeTextScalar(captureMatPath);
mustBeTextScalar(channelMode);
mustBeMember(string(channelMode),["rv","isar"]);
mustBeTextScalar(rvSpectrumMode);
mustBeMember(string(rvSpectrumMode),["floating","fixedPoint","idealTime"]);
inspectSessionDir = string(sessionDir);
if inspectSessionDir == ""
    sessionPointer = fullfile(inspectRoot,'results','.current_session');
    assert(isfile(sessionPointer),'hil:MissingSession', ...
        '未找到会话指针 %s，请在第 1 节指定 sessionDir。',sessionPointer);
    inspectSessionDir = strip(erase(string(fileread(sessionPointer,'Encoding','UTF-8')),char(65279)));
    assert(inspectSessionDir ~= "",'hil:MissingSession','会话指针 %s 为空。',sessionPointer);
end
if ~isfolder(inspectSessionDir) && isfolder(fullfile(inspectRoot,'results',inspectSessionDir))
    inspectSessionDir = fullfile(inspectRoot,'results',inspectSessionDir);
end
assert(isfolder(inspectSessionDir),'hil:MissingSession', ...
    '会话目录 %s 不存在，请将 sessionDir 设为绝对路径或 results/ 下的会话目录名。',inspectSessionDir);
uxrDir = fullfile(inspectSessionDir,'uxr');
inspectMatPath = string(captureMatPath);
autoSelect = inspectMatPath == "";
if autoSelect
    assert(isfolder(uxrDir),'hil:MissingUxrDir','未找到会话采集目录 %s。',uxrDir);
    inspectChannels = [2 3];
    if strcmp(channelMode,'isar'), inspectChannels = 1; end
    for inspectChannel = inspectChannels
        records = dir(fullfile(uxrDir,"*_ch"+inspectChannel+".mat"));
        if isempty(records), continue; end
        records = records(~[records.isdir] & ~startsWith({records.name},'lo_debug_','IgnoreCase',true));
        if ~isempty(records), break; end
    end
    assert(~isempty(records),'hil:MissingCapture','目录 %s 下没有 %s 采集记录。',uxrDir,channelMode);
    % 同一修改时刻按台架文件名中的毫秒时间戳取较新的一份。
    newest = find([records.datenum] == max([records.datenum]),1,'last');
    inspectMatPath = fullfile(uxrDir,records(newest).name);
end
assert(isfile(inspectMatPath),'hil:MissingCapture','示波器文件不存在，请检查 %s。',inspectMatPath);
assert(endsWith(inspectMatPath,".mat",'IgnoreCase',true),'hil:CaptureFormat','请选择 UXR 的 .mat 文件。');
dsoCapture = hil_load_dso_waveform(inspectMatPath);
assert(isfield(dsoCapture,'channel') && isnumeric(dsoCapture.channel) && ...
    isscalar(dsoCapture.channel) && ismember(dsoCapture.channel,[1 2 3]), ...
    'hil:CaptureChannel','%s 的 capture.channel 应为 1、2 或 3。',inspectMatPath);
if autoSelect
    assert(dsoCapture.channel == inspectChannel,'hil:CaptureChannel', ...
        '文件名与实际通道 CH%d 不符，请检查 %s。',dsoCapture.channel,inspectMatPath);
elseif (dsoCapture.channel == 1) ~= strcmp(channelMode,'isar')
    if dsoCapture.channel == 1
        channelMode = 'isar';
    else
        channelMode = 'rv';
    end
    fprintf('指定文件记录的是 CH%d，已切换到 %s 模式。\n',dsoCapture.channel,channelMode);
end

truthPath = fullfile(inspectSessionDir,'targets_truth.json');
simCfg = rv_isar_default_config();
if isfile(truthPath)
    simCfg = bench_apply_targets_config(simCfg,struct('targetsJson',truthPath));
else
    fprintf('未找到 %s，采用工程默认场景。\n',truthPath);
end
simCfg.switches.runMode = string(channelMode);
simCfg.switches.rvLfmSpectrumMode = rvSpectrumMode;
simCfg.isar.bodyRotationMode = "coneSpin";
[captureFolder,captureStem] = fileparts(inspectMatPath);
if strcmp(channelMode,'isar')
    % bench_uxr_capture 用同一前缀保存 *_ch1.mat 和 *.json。
    benchMode = "A";
    benchWaveform = "zxt4";
    captureJson = fullfile(captureFolder,regexprep(captureStem,'_ch1$','') + ".json");
    sessionJson = fullfile(inspectSessionDir,'session_meta.json');
    captureMeta = struct();
    if isfile(captureJson)
        captureMeta = jsondecode(fileread(captureJson,'Encoding','UTF-8'));
    end
    if isfield(captureMeta,'mode')
        benchMode = upper(string(captureMeta.mode));
    elseif isfile(sessionJson)
        sessionMeta = jsondecode(fileread(sessionJson,'Encoding','UTF-8'));
        if isfield(sessionMeta,'mode'), benchMode = upper(string(sessionMeta.mode)); end
    end
    if isfield(captureMeta,'waveform'), benchWaveform = lower(string(captureMeta.waveform)); end
    mustBeTextScalar(benchMode);
    mustBeMember(benchMode,["A","B"]);
    mustBeTextScalar(benchWaveform);
    mustBeMember(benchWaveform,["zxt4","rcs10","rv_rf"]);
    simCfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
    if benchMode == "A"
        simCfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
        simCfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
        simCfg.isar.postprocess.rcmcSearchRadiusBins = 250;
    else
        simCfg.isar.postprocess.loTrackingMode = "FIXED_FIRST_PULSE";
        simCfg.isar.postprocess.cropWindowMode = "MOVING_VELOCITY";
        simCfg.isar.postprocess.rcmcSearchRadiusBins = 80;
    end
    if benchWaveform == "rcs10"
        simCfg.scatterer.modelTypes = "rcs_cone";
        simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
        simCfg.isar.postprocess.phaseCompensationMode = "MODEL_CA";
    end
    fprintf('CH1 台架模式 %s，波形 %s。\n',benchMode,benchWaveform);
end
hilCfg = hil_default_config(struct('simCfg',simCfg));
hilCfg.tx.waveformType = "composite_rf";
hilCfg.rx.compositeSliceMode = string(channelMode) + "_only";
hilCfg.dso.channel = dsoCapture.channel;
% 采样率由示波器 XINC 取倒数得到，配置使用对应的名义采样率。
hilCfg.dso.sampleRateHz = round(dsoCapture.sampleRateHz);
scene = rv_isar_build_scene(hilCfg.simCfg);
scene.switches.rvLfmSpectrumMode = rvSpectrumMode;
if scene.isarSettings.phaseCompensationMode == "MODEL_CA"
    [plan,source] = hil_plan_waveforms(scene,hilCfg);
    isarScene = source.atEpoch("isar",plan.rvDurationSec + hilCfg.tx.rvIsarGapSec);
    scene.cfgISAR.priorAccelerationMps2 = isarScene.truth.a_radial;
end
fprintf('加载 %s，场景共 %d 个目标。\n',inspectMatPath,scene.nTargets);

%% 3. 绘制示波器原始时域波形与单边功率谱
mustBeTextScalar(figVisible);
mustBeMember(string(figVisible),["on","off"]);
fsHz = dsoCapture.sampleRateHz;
sampleCount = numel(dsoCapture.voltageV);
timeUs = (dsoCapture.timeOriginSec + (0:sampleCount-1).' / fsHz) * 1e6;
% 整条实信号做矩形窗周期图。power 返回每个频点的功率，单位 V²。
voltageV = double(dsoCapture.voltageV);
[powerV2,freqHz] = periodogram(voltageV-mean(voltageV),[],sampleCount,fsHz,'onesided','power');
powerDb = 10*log10(max(powerV2,eps(max(powerV2))));
figRaw = figure('Name','UXR 原始采集','Color','w','Visible',figVisible, ...
    'WindowStyle','normal','Position',[80 80 1050 660]);
rawLayout = tiledlayout(figRaw,2,1,'TileSpacing','compact','Padding','compact');
title(rawLayout,sprintf('UXR CH%d   |   %.6g MSa/s   |   %d 点',dsoCapture.channel,fsHz/1e6,sampleCount));
axRaw = nexttile(rawLayout);
plot(axRaw,timeUs,dsoCapture.voltageV);
grid(axRaw,'on');
axis(axRaw,'tight');
xlabel(axRaw,'相对触发时间 (μs)');
ylabel(axRaw,'电压 (V)');
axSpectrum = nexttile(rawLayout);
plot(axSpectrum,freqHz/1e6,powerDb);
grid(axSpectrum,'on');
axis(axSpectrum,'tight');
title(axSpectrum,'去直流单边功率谱');
xlabel(axSpectrum,'频率 (MHz)');
ylabel(axSpectrum,'功率 (dB re 1 V²)');

%% 4. 执行链路处理并绘制关键中间量
validateattributes(doStandardAssess,{'logical','numeric'},{'scalar','binary'});
validateattributes(doStandardPlot,{'logical','numeric'},{'scalar','binary'});
if strcmp(channelMode,'rv')
    validateattributes(plotPulseIndex,{'numeric'},{'scalar','integer','positive','<=',scene.cfgRV.Na});
else
    validateattributes(isarTargetIndex,{'numeric'},{'scalar','integer','positive','<=',scene.nTargets});
end
% 复用标准入口的复合帧分流。RV 段偏移为 0，CH1 从 RV 时长加间隔处取窗，
% 同时将真值推进至该历元。两路都要扣除示波器首样本相对触发沿的时刻。
rxChain = string(channelMode);
useTimeOrigin = true;
captureStartsAtFrame = true;
priorMotion = [];
doAssess = doStandardAssess;
% 标准入口会关闭不可见的标准图。此处仅处理和评估，图窗统一留到第 5 节导出。
doPlot = false;
inspectInputPath = captureMatPath;
inspectSave = enableSave;
inspectFailure = [];
try
    % 仅暂时移除这两个已暂存的输入，标准脚本默认使用 dsoCapture 并关闭落盘。
    clear captureMatPath enableSave
    hil_run_process_assess;
catch inspectError
    inspectFailure = inspectError;
end
captureMatPath = inspectInputPath;
enableSave = inspectSave;
if ~isempty(inspectFailure), rethrow(inspectFailure); end

if result.ranRV
    rvRes = result.rv;
    pc = rvRes.pulseCompression;
    cfar = rvRes.cfar;
    meas = rvRes.measurement;
    rangeKm = pc.fastTimeSec * scene.constants.c / 2e3;
    figRvPc = figure('Name',sprintf('CH%d 六段脉压',dsoCapture.channel),'Color','w','Visible',figVisible, ...
        'WindowStyle','normal','Position',[110 60 1160 780]);
    pcLayout = tiledlayout(figRvPc,3,2,'TileSpacing','compact','Padding','compact');
    title(pcLayout,sprintf('CH%d   |   脉冲 %d   |   %s   |   红圈为 CFAR 峰', ...
        dsoCapture.channel,plotPulseIndex,pc.localOscillatorMode));
    for segIdx = 1:6
        axPc = nexttile(pcLayout);
        envelopeDb = max(-120,fpga.compare.safe_db(pc.compressed{segIdx}(plotPulseIndex,:)));
        plot(axPc,rangeKm,envelopeDb);
        hold(axPc,'on');
        % refinedPeaks 为一基分数索引，保留拟合后的距离，纵坐标插值到包络上。
        peakBins = cfar.refinedPeaks{segIdx}{plotPulseIndex};
        if ~isempty(peakBins)
            peakKm = (peakBins-1) / rvRes.cfg.fs * scene.constants.c / 2e3;
            plot(axPc,peakKm,interp1(envelopeDb,peakBins),'ro','LineWidth',1.2);
        end
        grid(axPc,'on');
        xlim(axPc,rangeKm([1 end]));
        ylim(axPc,[-120 5]);
        title(axPc,sprintf('%s  ·  %d 峰',pc.segmentNames(segIdx),numel(peakBins)));
    end
    xlabel(pcLayout,'距离 (km)');
    ylabel(pcLayout,'归一化包络 (dB)');

    % 与台架汇总保持一致，统计校准前的有符号误差，漏检项为 NaN。
    matchedCount = meas.matchedCount(plotPulseIndex);
    detectedCount = matchedCount + meas.falseEstimateCount(plotPulseIndex);
    rangeErrM = meas.rawRangeErrorM(plotPulseIndex,:);
    velocityErrMps = meas.rawVelocityErrorMps(plotPulseIndex,:);
    fprintf('CH%d 检出 %d，匹配 %d/%d (%.1f%%)\n',dsoCapture.channel,detectedCount,matchedCount, ...
        scene.nTargets,100*matchedCount/scene.nTargets);
    fprintf('原始误差（实测减真值） 距离均值 %+.4f m，RMS %.4f m，速度均值 %+.4f m/s，RMS %.4f m/s\n', ...
        mean(rangeErrM,'omitnan'),sqrt(mean(rangeErrM.^2,'omitnan')), ...
        mean(velocityErrMps,'omitnan'),sqrt(mean(velocityErrMps.^2,'omitnan')));
    inspectFigures = [figRaw,figRvPc];
    inspectNames = ["raw","rv_pc_p"+plotPulseIndex];
else
    isarRes = result.isar;
    alignedHrrp = isarRes.post.hrrfAligned{isarTargetIndex};
    focusedImage = isarRes.post.image{isarTargetIndex};
    figIsar = figure('Name','CH1 距离像与成像','Color','w','Visible',figVisible, ...
        'WindowStyle','normal','Position',[110 110 1120 490]);
    isarLayout = tiledlayout(figIsar,1,2,'TileSpacing','compact','Padding','compact');
    title(isarLayout,sprintf('CH1   |   目标 %d   |   先验距离 %.2f m', ...
        isarTargetIndex,isarRes.scene.priorRangeM(isarTargetIndex)));
    axHrrp = nexttile(isarLayout);
    imagesc(axHrrp,fpga.compare.safe_db(alignedHrrp),[-40 0]);
    xlabel(axHrrp,'距离 bin');
    ylabel(axHrrp,'脉冲序号');
    title(axHrrp,'对齐后 HRRP');
    axIsar = nexttile(isarLayout);
    imagesc(axIsar,isarRes.post.rangeAxisM{isarTargetIndex},isarRes.post.crossAxisM{isarTargetIndex}, ...
        fpga.compare.safe_db(focusedImage),[-40 0]);
    xlabel(axIsar,'距离偏移 (m)');
    ylabel(axIsar,'方位 (m)');
    title(axIsar,'方位聚焦 ISAR');
    colormap(figIsar,'turbo');
    for inspectAxes = [axHrrp axIsar]
        axis(inspectAxes,'xy');
        scaleBar = colorbar(inspectAxes);
        scaleBar.Label.String = '归一化幅度 (dB)';
    end
    inspectFigures = [figRaw,figIsar];
    inspectNames = ["raw","isar_t"+isarTargetIndex];
end

if doStandardPlot
    plotOptions = struct('visible',figVisible,'c',scene.constants.c);
    if result.ranRV
        hilFigures(1) = plot_rv_time_frequency(rvRes,plotOptions);
        hilFigures(2) = plot_rv_pulse_compression(rvRes,plotOptions);
        inspectNames = [inspectNames,"rv_time_frequency","rv_pulse_compression"];
    else
        hilFigures(1) = plot_isar_hrrp_matrix(isarRes,plotOptions);
        hilFigures(2) = plot_isar_images(isarRes,plotOptions);
        inspectNames = [inspectNames,"isar_hrrp_matrix","isar_images"];
    end
    inspectFigures = [inspectFigures,hilFigures];
end

%% 5. （可选）导出图像到独立子目录
validateattributes(enableSave,{'logical','numeric'},{'scalar','binary'});
if enableSave
    mustBeTextScalar(saveSubdir);
    assert(~contains(string(saveSubdir),["/","\",":"]) && ...
        ~ismember(strip(string(saveSubdir)),["",".",".."]), ...
        'hil:SaveSubdir','saveSubdir 须为 uxr 下的单个子目录名。');
    saveDir = fullfile(uxrDir,saveSubdir);
    inspectSaveOpts = struct('enable',true,'dir',saveDir,'format','png','dpi',150);
    pngPaths = strings(size(inspectFigures));
    for figIdx = 1:numel(inspectFigures)
        pngPaths(figIdx) = save_output_artifact(inspectFigures(figIdx),"figure", ...
            inspectSaveOpts,captureStem+"_"+inspectNames(figIdx));
    end
    fprintf('已导出 %d 张 PNG 到 %s。\n',numel(pngPaths),saveDir);
end
