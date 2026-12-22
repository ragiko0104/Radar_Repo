%% 1. 示波器参数、会话真值与路径初始化
% 首次用 Ctrl+Enter 顺序执行。已有工作区变量优先，选中赋值语句按 F9 可改值。
% 仅第 2 节的 live 分支连接仪器。采完后只运行第 3、4 节即可比较同一帧。
if ~exist('dsoIp','var'),                  dsoIp = '192.168.1.2'; end
if ~exist('dsoChannel','var'),             dsoChannel = 2; end       % 1..2，CH2 为 .3 RV 中频抽头
if ~exist('dsoSampleRateHz','var'),        dsoSampleRateHz = 200e6; end % 200e6 或 [1 40 50 64 80 128 160] 中一档 × 1e9
if ~exist('dsoNumSamples','var'),          dsoNumSamples = 260000; end % 200 MSa/s 下 1.2 ms + 0.1 ms 余量
if ~exist('dsoTriggerSource','var'),       dsoTriggerSource = 'AUX'; end % AUX / EXT / CHAN2 / IMMEDIATE
if ~exist('dsoTriggerSlope','var'),        dsoTriggerSlope = 'NEG'; end    % POS / NEG / EITH
if ~exist('dsoTriggerLevelV','var'),       dsoTriggerLevelV = 0.4; end
if ~exist('dsoTimebasePositionSec','var'), dsoTimebasePositionSec = 0; end % 记录左端相对触发沿的时刻 (s)
if ~exist('dsoUseMock','var'),             dsoUseMock = false; end
if ~exist('mockWaveform','var'),           mockWaveform = []; end   % 模拟器结构体，含实电压向量 voltageV

if ~exist('captureSource','var'),     captureSource = 'live'; end  % live / file / workspace
if ~exist('enableSaveCapture','var'), enableSaveCapture = true; end % 仅 live，保留原始 MAT
if ~exist('sessionDir','var'),        sessionDir = ''; end         % 绝对路径或 results 下的会话名
if ~exist('targetsJson','var'),       targetsJson = ''; end        % 优先于会话真值，均缺省时用默认 10 目标
if ~exist('captureMatPath','var'),    captureMatPath = ''; end     % file 时留空选会话内本通道最新记录
if ~exist('figVisible','var'),        figVisible = 'on'; end       % SSH 可设为 'off' 并打开导出
if ~exist('enableSaveOutputs','var'), enableSaveOutputs = false; end
if ~exist('saveDir','var'),           saveDir = ''; end            % 为空时每帧使用独立的时间戳目录

% 分节执行时 mfilename 可能指向临时脚本，F9 时还可能为空。
inspectRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(inspectRoot) || ~isfile(fullfile(inspectRoot,'startup_project.m'))
    try
        inspectEditorRoot = fileparts(fileparts(matlab.desktop.editor.getActiveFilename));
    catch
        inspectEditorRoot = '';
    end
    inspectRoots = {inspectEditorRoot,pwd,fileparts(pwd)};
    inspectRoots = inspectRoots(~cellfun('isempty',inspectRoots));
    inspectIdx = find(isfile(fullfile(inspectRoots,'startup_project.m')),1);
    assert(~isempty(inspectIdx),'hil:MissingStartup', ...
        '未找到 startup_project.m，请在 RV_ISAR_Path 根目录或 code 目录执行第 1 节。');
    inspectRoot = inspectRoots{inspectIdx};
end
run(fullfile(inspectRoot,'startup_project.m'));
addpath(fullfile(inspectRoot,'bench','matlab'));

%% 2. 获取一帧测速测距回波（实采 / 加载文件 / 复用内存）
mustBeTextScalar(captureSource);
mustBeMember(string(captureSource),["live","file","workspace"]);
mustBeTextScalar(sessionDir);
mustBeTextScalar(targetsJson);
mustBeTextScalar(saveDir);
validateattributes(enableSaveCapture,{'logical','numeric'},{'scalar','binary'});
validateattributes(dsoChannel,{'numeric'},{'scalar','integer','>=',1,'<=',2});
validateattributes(dsoNumSamples,{'numeric'},{'scalar','real','finite','integer','positive','<=',flintmax});
validateattributes(dsoSampleRateHz,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(dsoTimebasePositionSec,{'numeric'},{'scalar','real','finite'});
captureDurationSec = double(dsoNumSamples) / double(dsoSampleRateHz);
% 驱动按 ceil(时长 × 采样率) 下发点数，消除除法往返舍入导致的多一点。
if captureDurationSec * double(dsoSampleRateHz) > double(dsoNumSamples)
    captureDurationSec = captureDurationSec - eps(captureDurationSec);
end

inspectSessionDir = string(sessionDir);
truthPath = string(targetsJson);
debugParent = fullfile(inspectRoot,'results','rv_debug');
if inspectSessionDir ~= ""
    if ~isfolder(inspectSessionDir) && isfolder(fullfile(inspectRoot,'results',inspectSessionDir))
        inspectSessionDir = fullfile(inspectRoot,'results',inspectSessionDir);
    end
    assert(isfolder(inspectSessionDir),'hil:MissingSession','会话目录不存在：%s。',inspectSessionDir);
    debugParent = fullfile(inspectSessionDir,'uxr','rv_debug');
    if truthPath == "" && isfile(fullfile(inspectSessionDir,'targets_truth.json'))
        truthPath = fullfile(inspectSessionDir,'targets_truth.json');
    end
end
simCfg = rv_isar_default_config();
if truthPath ~= ""
    simCfg = bench_apply_targets_config(simCfg,struct('targetsJson',truthPath));
end
simCfg.switches.runMode = "rv";
% hil_dso_capture 在 :SINGle 前根据 timebasePositionSec 发送
% :TIMebase:REFerence LEFT 和 :TIMebase:POSition <sec>，两条命令均记入 scpiLog。
dsoCfg = struct('ipAddress',string(dsoIp),'channel',dsoChannel, ...
    'sampleRateHz',double(dsoSampleRateHz),'captureDurationSec',captureDurationSec, ...
    'triggerSource',upper(string(dsoTriggerSource)),'triggerSlope',upper(string(dsoTriggerSlope)), ...
    'triggerLevelV',dsoTriggerLevelV,'timebasePositionSec',dsoTimebasePositionSec,'useMock',dsoUseMock);
hilCfg = hil_default_config(struct('simCfg',simCfg,'dso',dsoCfg));
hilCfg.tx.waveformType = "composite_rf";
hilCfg.rx.compositeSliceMode = "rv_only";
scene = rv_isar_build_scene(hilCfg.simCfg);

inspectStamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
inspectSaveDir = string(saveDir);
if inspectSaveDir == ""
    inspectSaveDir = fullfile(debugParent,inspectStamp);
end
inspectMatPath = "";
switch string(captureSource)
    case "live"
        captureSavePath = "";
        if enableSaveCapture
            if ~isfolder(inspectSaveDir), mkdir(inspectSaveDir); end
            captureSavePath = fullfile(inspectSaveDir,"rv_debug_ch"+dsoChannel+"_"+inspectStamp+".mat");
            assert(~isfile(captureSavePath),'hil:CaptureExists','拒绝覆盖已有采集文件 %s。',captureSavePath);
        end
        % 复用采集入口内的 read_frame，hil_dso_connect、onCleanup(conn.close)
        % 和 hil_dso_capture 均在函数作用域内执行，F9 分节执行也能及时释放连接。
        hil_run_dso_rx;
        inspectMatPath = captureSavePath;
    case "file"
        mustBeTextScalar(captureMatPath);
        inspectMatPath = string(captureMatPath);
        if inspectMatPath == ""
            assert(inspectSessionDir ~= "",'hil:MissingSession','请指定 captureMatPath 或 sessionDir。');
            % 调试原始记录可位于时间戳子目录。CH2 也用于 LO，绝不自动选入本振文件。
            records = dir(fullfile(inspectSessionDir,'**','*.mat'));
            records = records(~[records.isdir]);
            rvNames = lower(string({records.name}));
            rvChannel = dsoChannel;
            rvSuffix = endsWith(rvNames,"_ch"+rvChannel+".mat") & ~startsWith(rvNames,"lo_debug_");
            rvMatch = startsWith(rvNames,"rv_debug_ch"+rvChannel+"_") | (startsWith(rvNames,"uxr_") & rvSuffix);
            if ~any(rvMatch), rvMatch = rvSuffix; end
            if ~any(rvMatch) && dsoChannel == 2
                rvChannel = 3;
                rvMatch = endsWith(rvNames,"_ch3.mat") & ~startsWith(rvNames,"lo_debug_");
            end
            records = records(rvMatch);
            assert(~isempty(records),'hil:MissingCapture','会话内没有 CH%d 的 RV 记录，请指定 captureMatPath。',dsoChannel);
            newest = find([records.datenum] == max([records.datenum]),1,'last');
            inspectMatPath = string(fullfile(records(newest).folder,records(newest).name));
        end
        assert(isfile(inspectMatPath) && endsWith(inspectMatPath,".mat",'IgnoreCase',true), ...
            'hil:MissingCapture','请选择有效的示波器 MAT 文件：%s。',inspectMatPath);
        dsoCapture = hil_load_dso_waveform(inspectMatPath);
        if string(captureMatPath) == "" && isfield(dsoCapture,'channel')
            assert(isequal(dsoCapture.channel,rvChannel),'hil:CaptureChannel', ...
                '记录通道与文件名不符，请检查 %s。',inspectMatPath);
        end
    case "workspace"
        assert(exist('dsoCapture','var') && isstruct(dsoCapture) && isscalar(dsoCapture) && ...
            all(isfield(dsoCapture,{'voltageV','sampleRateHz','timeOriginSec'})), ...
            'hil:MissingCapture','工作区需有含 voltageV、sampleRateHz 和 timeOriginSec 的 dsoCapture。');
        validateattributes(dsoCapture.voltageV,{'numeric'},{'vector','nonempty','real','finite','nonsparse'});
        validateattributes(dsoCapture.sampleRateHz,{'numeric'},{'scalar','real','finite','positive'});
        validateattributes(dsoCapture.timeOriginSec,{'numeric'},{'scalar','real','finite'});
end
if inspectMatPath ~= "", fprintf('采集文件 %s\n',inspectMatPath); end
fprintf('UXR 实际 %d 点，%.9g MSa/s，timeOriginSec = %.12g s，场景共 %d 个目标。\n', ...
    numel(dsoCapture.voltageV),dsoCapture.sampleRateHz/1e6,dsoCapture.timeOriginSec,scene.nTargets);

% 中频抽头的 200 MSa/s 和 1 GSa/s 记录由 RV 预处理直接接收。
% 更高采样率的中频记录只在换帧时抗混叠降采样一次，保留原始记录供绘图。
inputRateHz = double(dsoCapture.sampleRateHz);
rvIfCapture = [];
if any(abs(inputRateHz-[40 50 64 80 128 160]*1e9) <= 16*eps(inputRateHz))
    rvDecimation = round(inputRateHz/scene.cfgRV.fs);
    rvIfCapture = struct('voltageV',resample(double(dsoCapture.voltageV(:)),1,rvDecimation), ...
        'sampleRateHz',scene.cfgRV.fs,'timeOriginSec',dsoCapture.timeOriginSec);
end

%% 3. 测速测距链路可调参数与处理（改完参数可反复只跑第 3、4 节）
% floating 浮点频域本振，fixedPoint FPGA 定点量化本振，idealTime 理想时域本振。
if ~exist('rvSpectrumMode','var'),   rvSpectrumMode = 'floating'; end
if ~exist('useTimeOrigin','var'),    useTimeOrigin = true; end  % 按示波器首点时刻对齐触发沿
if ~exist('segmentOffsetSec','var'), segmentOffsetSec = 0; end % 相对触发沿的切片偏移 (s)，正值向后取窗
% 例如将 segmentOffsetSec 设为 5e-9，观察 rvAssessTable.RawRangeM 的变化。
if ~exist('cfarOverrides','var'), cfarOverrides = struct(); end
% 例：cfarOverrides = struct('trainingCellsPerSide',80,'falseAlarmProbability',1e-5);
% 以下为 rvpath_cfar_peaks 的全部可调字段与默认值。alpha 和最小峰间隔由算子计算。
rvCfarFields = { ...
    'trainingCellsPerSide',       ... % 64，每侧参考单元数
    'guardCellsByBand',           ... % [32 32 32]，三个频带各自的单侧保护单元数
    'trimLargestPerSide',         ... % 0，每侧剔除的最大值个数
    'falseAlarmProbability',      ... % 1e-4，虚警率
    'alphaDomain',                ... % 'P' 功率域 / 'A' 幅度域
    'cfarMethod',                 ... % 'MEAN'，另可选 'SO'、'GO'、'OS'
    'consecutiveDetectionLength', ... % 0，连续过门限长度
    'orderStatisticRank',         ... % 102，即 round(2*64*0.8)，OS 阶次
    'hardThresholdMode',          ... % 'NO'，'YES' 启用硬门限
    'hardThresholdPowerByBand',   ... % [0 0 0]，三个频带的硬功率门限
    'peakAverageMode',            ... % 'YES'，'NO' 关闭峰均值筛选
    'topKPeakCount',              ... % 16，参与均值的最强峰数
    'topKScale'};                     % 0.5，峰均值二次门限比例

% rvpath_solve_rv 的 solveOptions 只读取 printSummary，设为 false 可关闭解算汇总。
if ~exist('solveOptions','var'), solveOptions = struct('printSummary',true); end
% 解算一致性参数属于波形配置。以下为默认值，可选中单条赋值按 F9 调整。
% scene.cfgRV.rvConsistency.mode = 'snrPrecision';       % 或 'legacyResolution'
% scene.cfgRV.rvConsistency.sigmaMultiplier = 2;         % 标准差倍数
% scene.cfgRV.rvConsistency.snrFloorDb = 0;
% scene.cfgRV.rvConsistency.snrCeilingDb = 60;
% scene.cfgRV.rvConsistency.delayStdFloorBins = 0.05;    % 时延标准差下限 (采样点)
% scene.cfgRV.rvConsistency.noiseEstimator = 'localCfar'; % 或 'robustOffTarget'
% scene.cfgRV.rvConsistency.biasCorrection = 'rankMedian'; % 或 'none'
% scene.cfgRV.rvConsistency.maxPeakRankDifference = 0;
% scene.cfgRV.rvConsistency.enforceOneToOnePeakUse = true;
mustBeTextScalar(rvSpectrumMode);
mustBeMember(string(rvSpectrumMode),["floating","fixedPoint","idealTime"]);
validateattributes(solveOptions,{'struct'},{'scalar'});
mustBeMember(fieldnames(solveOptions),{'printSummary'});
rvOptions = struct('useTimeOrigin',useTimeOrigin,'segmentOffsetSec',segmentOffsetSec, ...
    'solveOptions',solveOptions);
if ~isempty(cfarOverrides)
    validateattributes(cfarOverrides,{'struct'},{'scalar'});
    mustBeMember(fieldnames(cfarOverrides),rvCfarFields);
    rvOptions.cfarOverrides = cfarOverrides;
end
scene.switches.rvLfmSpectrumMode = rvSpectrumMode;
if isempty(rvIfCapture)
    rvRes = hil_process_rv_capture(dsoCapture,scene,hilCfg,rvOptions);
else
    rvRes = hil_process_rv_capture(rvIfCapture,scene,hilCfg,rvOptions);
end
pc = rvRes.pulseCompression;
cfar = rvRes.cfar;
meas = rvRes.measurement;
[rvAssessDetail,rvAssessTable] = assess_rv_measurement(rvRes,struct('printSummary',true));

%% 4. 中间结果可视化（时域/频谱 + 时频图 + 6 段脉压与 CFAR）
mustBeTextScalar(figVisible);
mustBeMember(lower(string(figVisible)),["on","off"]);
validateattributes(enableSaveOutputs,{'logical','numeric'},{'scalar','binary'});
plotOpts = struct('visible',lower(string(figVisible)),'c',scene.constants.c,'pulseIndex',rvAssessDetail.pulseIndex);
% 与标准评估入口共用导出函数。改变开关后只需重跑本节即可同时导出表格和图。
saveOpts = struct('enable',enableSaveOutputs,'dir',inspectSaveDir,'dpi',150);
save_output_artifact(rvAssessTable,"table",saveOpts,"assess_rv_measurement_p"+plotOpts.pulseIndex);
fsHz = double(dsoCapture.sampleRateHz);
sampleCount = numel(dsoCapture.voltageV);
timeUs = (double(dsoCapture.timeOriginSec) + (0:sampleCount-1).'/fsHz)*1e6;
voltageV = double(dsoCapture.voltageV(:));
[powerV2,freqHz] = periodogram(voltageV-mean(voltageV),[],sampleCount,fsHz,'onesided','power');
powerDb = 10*log10(max(powerV2,eps(max(powerV2))));
figRvRaw = figure('Name','UXR 测速测距原始记录','Color','w','Visible',plotOpts.visible, ...
    'WindowStyle','normal','Position',[80 80 1050 660]);
rawLayout = tiledlayout(figRvRaw,2,1,'TileSpacing','compact','Padding','compact');
rawLabel = "UXR";
if isfield(dsoCapture,'channel'), rawLabel = rawLabel+" CH"+dsoCapture.channel; end
title(rawLayout,sprintf('%s   |   %.6g MSa/s   |   %d 点',rawLabel,fsHz/1e6,sampleCount));
axRaw = nexttile(rawLayout);
plot(axRaw,timeUs,voltageV);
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
save_output_artifact(figRvRaw,"figure",saveOpts,'rv_raw');
figRvTf = plot_rv_time_frequency(rvRes,plotOpts,saveOpts);
figRvPc = plot_rv_pulse_compression(rvRes,plotOpts,saveOpts);
if saveOpts.enable, fprintf('已导出三张 PNG 和评估 CSV 到 %s。\n',inspectSaveDir); end
% 无头运行也保留三个句柄，检查后可执行 close([figRvRaw figRvTf figRvPc])。
