%% 1. 示波器参数、先验路径与工程初始化
% 首次按 Ctrl+Enter 逐节运行。工作区已有值优先，选中赋值语句按 F9 调参。
% 仅第 2 节 live 连接示波器。同一帧可反复运行第 3、4 节。
% SSH -batch 示例（工程根目录）：captureSource='file'; sessionDir='会话名';
% figVisible='off'; enableSaveOutputs=true; run('code/hil_lo_live_debug.m')
if ~exist('dsoIp','var'),                  dsoIp = '192.168.1.2'; end
if ~exist('dsoChannel','var'),             dsoChannel = 2; end              % CH1..2，CH2 临时接衰减后的合路本振
if ~exist('dsoSampleRateHz','var'),        dsoSampleRateHz = 40e9; end     % [40 50 64 80 128 160] GSa/s
if ~exist('dsoCaptureDurationSec','var'),  dsoCaptureDurationSec = 1e-3; end % 1 PRI，40 GSa/s 时 4000 万点
if ~exist('dsoTimebasePositionSec','var'), dsoTimebasePositionSec = 1.2e-3; end % 跳过静默窗，单次突发设 0
if ~exist('dsoTriggerSource','var'),       dsoTriggerSource = 'AUX'; end % AUX / EXT / CHAN2 / IMMEDIATE
if ~exist('dsoTriggerSlope','var'),        dsoTriggerSlope = 'NEG'; end    % POS / NEG / EITH
if ~exist('dsoTriggerLevelV','var'),       dsoTriggerLevelV = 0.4; end
if ~exist('dsoUseMock','var'),             dsoUseMock = false; end
if ~exist('mockWaveform','var'),           mockWaveform = []; end % 实电压向量 (V) 或模拟器结构体

if ~exist('captureSource','var'),     captureSource = 'live'; end % live / file / workspace
if ~exist('enableSaveCapture','var'), enableSaveCapture = false; end % 仅 live，40M single 约 160 MB
if ~exist('sessionDir','var'),        sessionDir = ''; end % 绝对路径或 results 下短会话名
if ~exist('pushedTableJson','var'),   pushedTableJson = ''; end % 已下发的量化起点优先
if ~exist('targetsJson','var'),       targetsJson = ''; end % 无量化表时用目标真值，缺省用默认 10 目标
if ~exist('captureMatPath','var'),    captureMatPath = ''; end % file 留空时优先 lo_debug，历史 CH4 可指定完整路径
if ~exist('figVisible','var'),        figVisible = 'on'; end
if ~exist('enableSaveOutputs','var'), enableSaveOutputs = false; end
if ~exist('saveDir','var'),           saveDir = ''; end % 默认每帧一个时间戳目录

% Ctrl+Enter 可能在临时脚本内执行，F9 时 mfilename 也可能为空。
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

%% 2. 采集或复用一帧合路射频本振，构造 PRI 0 理想起始时延先验
mustBeTextScalar(captureSource);
mustBeMember(string(captureSource),["live","file","workspace"]);
mustBeTextScalar(sessionDir);
mustBeTextScalar(pushedTableJson);
mustBeTextScalar(targetsJson);
mustBeTextScalar(captureMatPath);
mustBeTextScalar(saveDir);
validateattributes(enableSaveCapture,{'logical','numeric'},{'scalar','binary'});
validateattributes(dsoUseMock,{'logical','numeric'},{'scalar','binary'});
validateattributes(dsoChannel,{'numeric'},{'scalar','integer','>=',1,'<=',2});
validateattributes(dsoSampleRateHz,{'numeric'},{'scalar','real','finite'});
mustBeMember(dsoSampleRateHz,[40 50 64 80 128 160]*1e9);
validateattributes(dsoCaptureDurationSec,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(dsoTimebasePositionSec,{'numeric'},{'scalar','real','finite'});

inspectSessionDir = string(sessionDir);
loTablePath = string(pushedTableJson);
loTruthPath = string(targetsJson);
debugParent = fullfile(inspectRoot,'results','lo_debug');
if inspectSessionDir ~= ""
    if fileparts(inspectSessionDir) == ""
        inspectSessionDir = fullfile(inspectRoot,'results',inspectSessionDir);
    end
    assert(isfolder(inspectSessionDir),'hil:MissingSession','会话目录不存在：%s。',inspectSessionDir);
    debugParent = fullfile(inspectSessionDir,'uxr','lo_debug');
    if loTablePath == "" && isfile(fullfile(inspectSessionDir,'lo_pushed_table.json'))
        loTablePath = fullfile(inspectSessionDir,'lo_pushed_table.json');
    end
    if loTruthPath == "" && isfile(fullfile(inspectSessionDir,'targets_truth.json'))
        loTruthPath = fullfile(inspectSessionDir,'targets_truth.json');
    end
end

% 先校验先验，再开仪器。与 bench_lo_eval 一致，量化表中仅前 n 个槽有效。
simCfg = rv_isar_default_config();
if loTablePath ~= ""
    loTable = jsondecode(fileread(loTablePath,'Encoding','UTF-8'));
    assert(isstruct(loTable) && isscalar(loTable) && isfield(loTable,'lo_quantized_delays_us'), ...
        'bench:LoTable','缺少 lo_quantized_delays_us。');
    loActive = 10;
    if isfield(loTable,'lo_active_targets'), loActive = loTable.lo_active_targets; end
    validateattributes(loActive,{'numeric'},{'scalar','integer','>=',1,'<=',10});
    loDelaysUs = loTable.lo_quantized_delays_us;
    assert(isnumeric(loDelaysUs) && isvector(loDelaysUs) && numel(loDelaysUs)>=loActive && numel(loDelaysUs)<=10, ...
        'bench:LoTable','量化时延表与活动槽数不符。');
    loDelaysUs = loDelaysUs(1:loActive);
    validateattributes(loDelaysUs,{'numeric'},{'real','finite','nonnegative','<',simCfg.isar.T*1e6});
    loPrior = struct('targetRangeM',loDelaysUs(:)*1e-6*(simCfg.constants.c/2), ...
        'frequencyBiasHz',0,'biasMode',"none");
    fprintf('采用已下发的量化时延表 %s\n',loTablePath);
else
    simCfg = bench_apply_targets_config(simCfg,struct('targetsJson',loTruthPath));
    loPrior = struct('targetRangeM',simCfg.targets.R0, ...
        'frequencyBiasHz',simCfg.isar.frequencyBiasHz,'biasMode',"isar");
    if loTruthPath ~= "", fprintf('采用目标真值 %s\n',loTruthPath); end
end

inspectStamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
inspectFrameDir = string(saveDir);
if inspectFrameDir == "", inspectFrameDir = fullfile(debugParent,inspectStamp); end
inspectSaveDir = inspectFrameDir;
inspectMatPath = "";
switch string(captureSource)
    case "live"
        mustBeNonzeroLengthText(dsoIp);
        mustBeTextScalar(dsoTriggerSource);
        mustBeTextScalar(dsoTriggerSlope);
        mustBeMember(upper(string(dsoTriggerSlope)),["POS","NEG","EITH","POSITIVE","NEGATIVE","EITHER"]);
        validateattributes(dsoTriggerLevelV,{'numeric'},{'scalar','real','finite'});
        dsoCfg = struct('ipAddress',string(dsoIp),'channel',dsoChannel, ...
            'singleChannelOnly',double(dsoSampleRateHz) >= 80e9 && dsoChannel <= 2, ...
            'sampleRateHz',double(dsoSampleRateHz),'captureDurationSec',double(dsoCaptureDurationSec), ...
            'timebasePositionSec',double(dsoTimebasePositionSec),'triggerSource',upper(string(dsoTriggerSource)), ...
            'triggerSlope',upper(string(dsoTriggerSlope)),'triggerLevelV',dsoTriggerLevelV,'useMock',dsoUseMock);
        hilCfg = hil_default_config(struct('dso',dsoCfg));
        loWave = mockWaveform;
        if ~isempty(loWave)
            assert(logical(dsoUseMock),'hil:MockMode','提供了 mockWaveform，请设 dsoUseMock=true 或清空模拟波形。');
            if isnumeric(loWave), loWave = struct('voltageV',loWave); end
            assert(isstruct(loWave) && isscalar(loWave) && isfield(loWave,'voltageV'), ...
                'hil:MockWaveform','模拟记录须含 voltageV。');
        end
        conn = hil_dso_connect(hilCfg,loWave);
        try
            dsoCapture = hil_dso_capture(conn,hilCfg);
        catch cause
            conn.close();
            rethrow(cause);
        end
        conn.close();
        if enableSaveCapture
            if ~isfolder(inspectSaveDir), mkdir(inspectSaveDir); end
            inspectMatPath = fullfile(inspectSaveDir,"lo_debug_ch"+dsoChannel+"_"+inspectStamp+".mat");
            assert(~isfile(inspectMatPath),'hil:CaptureExists','拒绝覆盖已有采集文件 %s。',inspectMatPath);
            % MAT 内仍命名为 capture，避免覆盖工作区中已有的同名变量。
            loArchive = struct('capture',dsoCapture);
            save(inspectMatPath,'-struct','loArchive','capture','-v7.3');
            clear loArchive
        end
    case "file"
        inspectMatPath = string(captureMatPath);
        if inspectMatPath == ""
            assert(inspectSessionDir ~= "",'hil:MissingSession','请指定 captureMatPath 或 sessionDir。');
            % 包含会话根目录、uxr 和历次调试的时间戳子目录。
            records = dir(fullfile(inspectSessionDir,'**','*.mat'));
            records = records(~[records.isdir]);
            [~,loOrder] = sort([records.datenum],'descend');
            records = records(loOrder);
            loNames = lower(string({records.name}));
            loChannelTag = "ch"+dsoChannel;
            % 先找本振直采，再检查其他同通道记录。CH2 的 200 MSa/s RV 不能作射频输入。
            loDebug = startsWith(loNames,"lo_debug_"+loChannelTag+"_");
            loMatch = contains("_"+loNames,"_"+loChannelTag+"_") | endsWith("_"+loNames,"_"+loChannelTag+".mat");
            loOther = loMatch & ~startsWith(loNames,["lo_debug_","rv_debug_","isar_debug_"]);
            for loIndex = [find(loDebug(:)); find(loOther(:))].'
                loCandidate = hil_load_dso_waveform(fullfile(records(loIndex).folder,records(loIndex).name));
                if loCandidate.sampleRateHz > 36e9
                    inspectMatPath = loCandidate.sourcePath;
                    dsoCapture = loCandidate;
                    break
                end
            end
            clear loCandidate
            assert(inspectMatPath ~= "",'hil:MissingCapture', ...
                '会话内没有采样率高于 36 GSa/s 的 CH%d 本振记录，请指定 captureMatPath。',dsoChannel);
            if isfield(dsoCapture,'channel')
                assert(isequal(dsoCapture.channel,dsoChannel),'hil:CaptureChannel','记录通道与文件名不符。');
            end
        else
            assert(isfile(inspectMatPath) && endsWith(inspectMatPath,".mat",'IgnoreCase',true), ...
                'hil:MissingCapture','请选择有效的示波器 MAT 文件：%s。',inspectMatPath);
            dsoCapture = hil_load_dso_waveform(inspectMatPath);
            assert(dsoCapture.sampleRateHz > 36e9,'hil:LoNyquist','本振实射频采样率必须高于 36 GSa/s。');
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
fprintf('UXR 实际 %d 点，%.9g GSa/s，原始首点 %.12g s，先验 %d 个目标。\n', ...
    numel(dsoCapture.voltageV),dsoCapture.sampleRateHz/1e9,dsoCapture.timeOriginSec,numel(loPrior.targetRangeM));

%% 3. 可调脉压评测、理想时延对比与双频段功率分析（可反复只跑第 3、4 节）
if ~exist('loWindowType','var'),       loWindowType = 'hamming'; end % hamming / hann / rect
if ~exist('loAbsToleranceUs','var'),   loAbsToleranceUs = 0.5; end
if ~exist('loRelToleranceUs','var'),   loRelToleranceUs = 0.05; end
if ~exist('loHardwareDelaySec','var'), loHardwareDelaySec = 0; end % 已知硬件时延，计入期望时刻
if ~exist('loMinSnrDb','var'),         loMinSnrDb = 15; end
if ~exist('loDynamicRangeDb','var'),   loDynamicRangeDb = 25; end
if ~exist('loMinPeakSepNs','var'),     loMinPeakSepNs = 50; end
if ~exist('loStartHz','var'),          loStartHz = 12e9; end
if ~exist('loStopHz','var'),           loStopHz = 18e9; end
if ~exist('loSeamHz','var'),           loSeamHz = 14.8e9; end
if ~exist('loPulseWidthSec','var'),    loPulseWidthSec = 100e-6; end
if ~exist('stftStartUs','var'),        stftStartUs = 50; end % 相对 PRI 0
if ~exist('stftDurationUs','var'),     stftDurationUs = 200; end

mustBeTextScalar(loWindowType);
mustBeMember(string(loWindowType),["hamming","hann","rect"]);
validateattributes(loAbsToleranceUs,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(loRelToleranceUs,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(loMinPeakSepNs,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(loStartHz,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(loStopHz,{'numeric'},{'scalar','real','finite','>',loStartHz});
validateattributes(loSeamHz,{'numeric'},{'scalar','real','finite','>',loStartHz,'<',loStopHz});
validateattributes(stftStartUs,{'numeric'},{'scalar','real','finite'});
validateattributes(stftDurationUs,{'numeric'},{'scalar','real','finite','positive'});

% 每次均从原始首点换算，保留实测时基偏差。首点为 0 的模拟或文件记录已按 PRI 0 截取。
loCapture = dsoCapture;
if (string(captureSource) ~= "file" && ~dsoUseMock) || double(loCapture.timeOriginSec) ~= 0
    loCapture.timeOriginSec = double(loCapture.timeOriginSec) - double(dsoTimebasePositionSec);
end
loEvalCfg = loPrior;
loEvalCfg.numPulses = 1;
loEvalCfg.enablePlot = false;
loEvalCfg.windowType = loWindowType;
loEvalCfg.absToleranceSec = double(loAbsToleranceUs)*1e-6;
loEvalCfg.relToleranceSec = double(loRelToleranceUs)*1e-6;
loEvalCfg.hardwareDelaySec = loHardwareDelaySec;
loEvalCfg.minSnrDb = loMinSnrDb;
loEvalCfg.dynamicRangeDb = loDynamicRangeDb;
loEvalCfg.minPeakSeparationSec = double(loMinPeakSepNs)*1e-9;
loEvalCfg.fStartHz = loStartHz;
loEvalCfg.fStopHz = loStopHz;
loEvalCfg.pulseWidthSec = loPulseWidthSec;
loReport = hil_eval_lo_delays(loCapture,loEvalCfg);
loPulse = loReport.perPulse(1);
loTargets = loPulse.targetTable;
loDelayTable = table(loTargets.targetIndex,loTargets.expectedStartSec*1e6,loTargets.measuredStartSec*1e6, ...
    loTargets.absErrorSec*1e9,loTargets.relErrorSec*1e9,loTargets.peakAmpV,loTargets.snrDb,loTargets.status, ...
    'VariableNames',{'TargetIndex','ExpectedUs','MeasuredUs','AbsErrNs','RelErrNs','PeakAmpV','SnrDb','Status'});
loMaxAbsErrNs = max(abs(loDelayTable.AbsErrNs),[],'omitnan');
loMaxRelErrNs = loPulse.maxAbsRelErrorSec*1e9;
loRmsRelErrNs = sqrt(mean(loDelayTable.RelErrNs.^2,'omitnan'));
disp(loDelayTable);
fprintf('PRI 0  %s  匹配 %d/%d，漏检 %d，多余 %d，公共偏置 %+.6g ns\n', ...
    loReport.verdict,loPulse.matchedCount,height(loDelayTable),loPulse.missingCount, ...
    loPulse.extraCount,loPulse.commonOffsetSec*1e9);
fprintf('最大绝对误差 %.6g ns，最大相对误差 %.6g ns，RMS 相对误差 %.6g ns\n', ...
    loMaxAbsErrNs,loMaxRelErrNs,loRmsRelErrNs);

% 采用实测采样率。用零基半开区间裁窗，避免为整个 PRI 建立 double 时间轴。
loFsHz = double(loCapture.sampleRateHz);
loCount = numel(loCapture.voltageV);
loOriginSec = double(loCapture.timeOriginSec);
loBoundsSec = (double(stftStartUs)+[0 double(stftDurationUs)])*1e-6;
loBounds = (loBoundsSec-loOriginSec)*loFsHz;
loBounds = ceil(loBounds-4*eps(abs(loBounds)));
loFirst = max(0,loBounds(1));
loAfter = min(loCount,loBounds(2));
assert(loCount>=2,'hil:LoShortRecord','功率谱分析至少需要两个采样点。');
if loAfter-loFirst < 2
    % 过短的模拟记录可能完全落在默认窗之前，此时从记录首点取至多一个窗长。
    loFirst = 0;
    loAfter = min(loCount,max(2,ceil(double(stftDurationUs)*1e-6*loFsHz)));
    fprintf('指定窗口内不足两点，改从记录首点取窗。\n');
end
loWindowV = single(loCapture.voltageV(loFirst+1:loAfter));
loWindowV = loWindowV(:);
loWindowCount = numel(loWindowV);
loWindowUs = (loOriginSec+[loFirst loAfter]/loFsHz)*1e6;
loPsdNfft = min(16384,loWindowCount);
[loPsdV2PerHz,loFreqHz] = pwelch(loWindowV,hamming(loPsdNfft),floor(loPsdNfft/2),loPsdNfft,loFsHz,'onesided');
loFreqHz = double(loFreqHz);
loPsdV2PerHz = double(loPsdV2PerHz);

% 每个频点按其频格与频段的交集宽度积分，接缝处不重复计数。功率为整个局部窗的平均值。
loBandsHz = [double(loStartHz) double(loSeamHz); double(loSeamHz) double(loStopHz); ...
    (10:19).'*1e9 (11:20).'*1e9];
loBinHz = loFsHz/loPsdNfft;
loWidthsHz = max(0,min(loFreqHz+loBinHz/2,loBandsHz(:,2).')-max(loFreqHz-loBinHz/2,loBandsHz(:,1).'));
% 偶数点单边谱的奈奎斯特频点未加倍，半个频格应包含该点的全部功率。
if mod(loPsdNfft,2)==0, loWidthsHz(end,:) = 2*loWidthsHz(end,:); end
loPowerDbm = 10*log10((loWidthsHz.'*loPsdV2PerHz)*1e3/50);
loPowerDbm(loBandsHz(:,2)>loFsHz/2) = NaN;
loDac1Dbm = loPowerDbm(1);
loDac0Dbm = loPowerDbm(2);
loBandDiffDb = loDac1Dbm-loDac0Dbm;
loBandTable = table(loBandsHz(3:end,1)/1e9,loBandsHz(3:end,2)/1e9,loPowerDbm(3:end), ...
    'VariableNames',{'StartGHz','StopGHz','PowerDbm'});
fprintf('PRI 0 窗口 [%.9g, %.9g) µs，50 Ω 平均功率\n',loWindowUs);
fprintf('DAC1 第二奈奎斯特区 %.4g–%.4g GHz  %.3f dBm\n',loStartHz/1e9,loSeamHz/1e9,loDac1Dbm);
fprintf('DAC0 第一奈奎斯特区 %.4g–%.4g GHz  %.3f dBm，DAC1 − DAC0 = %+.3f dB\n', ...
    loSeamHz/1e9,loStopHz/1e9,loDac0Dbm,loBandDiffDb);
disp(loBandTable);

%% 4. 局部时域、时频与功率谱，脉压和逐目标误差，可选导出
mustBeTextScalar(figVisible);
mustBeMember(lower(string(figVisible)),["on","off"]);
validateattributes(enableSaveOutputs,{'logical','numeric'},{'scalar','binary'});

% 仅对显示列做 STFT。每批最多 64 个独立 Hann 窗，整幅只保留 10–20 GHz、至多 1600 列。
loTfLength = min(2^nextpow2(loFsHz*64e-9),max(2,floor(loWindowCount/4)));
loTfNfft = max(256,2^nextpow2(loTfLength));
loTfColumns = min(1600,1+ceil(2*(loWindowCount-loTfLength)/loTfLength));
loTfStarts = round(linspace(0,loWindowCount-loTfLength,loTfColumns));
loTfTimeUs = loWindowUs(1)+(loTfStarts+(loTfLength-1)/2)*(1e6/loFsHz);
loTfFreqGHz = (0:loTfNfft/2).'*(loFsHz/loTfNfft/1e9);
loTfBins = loTfFreqGHz>=10 & loTfFreqGHz<=20;
loTfAmp = zeros(nnz(loTfBins),loTfColumns,'single');
loTfWindow = single(hann(loTfLength,'periodic'));
for loCol = 1:64:loTfColumns
    loCols = loCol:min(loCol+63,loTfColumns);
    loFrames = loWindowV((1:loTfLength).'+loTfStarts(loCols));
    % 逐列拼接后以零重叠处理，窗与窗之间不会混入未选中的采样点。
    loBlock = spectrogram(loFrames(:),loTfWindow,0,loTfNfft,loFsHz);
    loTfAmp(:,loCols) = abs(loBlock(loTfBins,:));
end
loTfPeak = max(max(loTfAmp,[],'all'),realmin('single'));
loTfDb = 20*log10(max(loTfAmp/loTfPeak,realmin('single')));
loEdgesGHz = [loStartHz loSeamHz loStopHz]/1e9;

figLoTfSpec = figure('Name','合路本振时域、时频与功率谱','NumberTitle','off','Color','w', ...
    'Visible',lower(string(figVisible)),'WindowStyle','normal','Position',[50 50 1120 870]);
loTfLayout = tiledlayout(figLoTfSpec,3,1,'TileSpacing','compact','Padding','compact');
axLoTime = nexttile(loTfLayout);
loStride = max(1,ceil(loWindowCount/50000));
loPlotIdx = 1:loStride:loWindowCount;
plot(axLoTime,loWindowUs(1)+(loPlotIdx-1)*(1e6/loFsHz),loWindowV(loPlotIdx));
grid(axLoTime,'on');
xlim(axLoTime,loWindowUs);
xlabel(axLoTime,'相对 PRI 0 时间 (µs)');
ylabel(axLoTime,'电压 (V)');
title(axLoTime,sprintf('合路本振   %.6g GSa/s   |   局部 %d 点   |   显示步长 %d 点', ...
    loFsHz/1e9,loWindowCount,loStride));

axLoTf = nexttile(loTfLayout);
imagesc(axLoTf,loTfTimeUs([1 end]),loTfFreqGHz(loTfBins),loTfDb,[-65 0]);
axis(axLoTf,'xy');
xlim(axLoTf,loWindowUs);
ylim(axLoTf,[10 20]);
colormap(axLoTf,turbo(256));
loColorbar = colorbar(axLoTf);
loColorbar.Label.String = '相对幅度 (dB)';
yline(axLoTf,loEdgesGHz,'--w');
xlabel(axLoTf,'相对 PRI 0 时间 (µs)');
ylabel(axLoTf,'频率 (GHz)');
title(axLoTf,sprintf('STFT   |   虚线 %.4g / %.4g / %.4g GHz',loEdgesGHz));

axLoPsd = nexttile(loTfLayout);
loInBand = loFreqHz>=8e9 & loFreqHz<=22e9;
plot(axLoPsd,loFreqHz(loInBand)/1e9,10*log10(max(loPsdV2PerHz(loInBand),realmin('single'))));
grid(axLoPsd,'on');
xlim(axLoPsd,[8 22]);
loEdgeLabels = compose("%.4g GHz",loEdgesGHz(:));
loEdgeLabels(2) = loEdgeLabels(2)+" (DAC1/DAC0)";
xline(axLoPsd,loEdgesGHz,'--',loEdgeLabels,'LabelVerticalAlignment','bottom');
if loFsHz/2 < 22e9
    xline(axLoPsd,loFsHz/2e9,':','采样上限','LabelHorizontalAlignment','right');
end
xlabel(axLoPsd,'频率 (GHz)');
ylabel(axLoPsd,'PSD (dB V²/Hz)');
title(axLoPsd,sprintf('50 Ω   |   DAC1 %.2f dBm   |   DAC0 %.2f dBm   |   DAC1 − DAC0 %+.2f dB', ...
    loDac1Dbm,loDac0Dbm,loBandDiffDb));

figLoEval = figure('Name','合路 LFM 本振时延评测','NumberTitle','off','Color','w', ...
    'Visible',lower(string(figVisible)),'WindowStyle','normal','Position',[90 90 1180 730]);
loEvalLayout = tiledlayout(figLoEval,2,2,'TileSpacing','compact','Padding','compact');
title(loEvalLayout,sprintf('PRI 0   %s   |   匹配 %d/%d   漏检 %d   多余 %d   |   公共偏置 %+.4g ns', ...
    loReport.verdict,loPulse.matchedCount,height(loDelayTable),loPulse.missingCount, ...
    loPulse.extraCount,loPulse.commonOffsetSec*1e9));
axLoPc = nexttile(loEvalLayout);
plot(axLoPc,loPulse.compressedTimeSec*1e6,20*log10(max(loPulse.compressedEnvelopeV,realmin('single'))));
hold(axLoPc,'on');
xline(axLoPc,loDelayTable.ExpectedUs,'--','Color',[0.35 0.35 0.35]);
scatter(axLoPc,loDelayTable.MeasuredUs,20*log10(loDelayTable.PeakAmpV),46,'o','LineWidth',1.4);
loExtra = loPulse.extraPeaksTable;
scatter(axLoPc,loExtra.measuredStartSec*1e6,20*log10(loExtra.peakAmpV),48,'rx','LineWidth',1.4);
grid(axLoPc,'on');
xlabel(axLoPc,'相对 PRI 0 起始时刻 (µs)');
ylabel(axLoPc,'脉压峰幅 (dBV)');
title(axLoPc,'脉压包络、理想时刻 (虚线)、匹配峰 (○) 与多余峰 (×)');

axLoAbs = nexttile(loEvalLayout);
plot(axLoAbs,loDelayTable.TargetIndex,loDelayTable.AbsErrNs,'o-');
ylabel(axLoAbs,'绝对时延误差 (ns)');
title(axLoAbs,'实测减期望，含公共偏置');
axLoRel = nexttile(loEvalLayout);
plot(axLoRel,loDelayTable.TargetIndex,loDelayTable.RelErrNs,'o-');
yline(axLoRel,[-1 1]*loReport.config.relToleranceSec*1e9,'--r');
ylabel(axLoRel,'相对时延误差 (ns)');
title(axLoRel,'扣除公共偏置后的误差与容差');
axLoAmp = nexttile(loEvalLayout);
yyaxis(axLoAmp,'left');
plot(axLoAmp,loDelayTable.TargetIndex,loTargets.relAmpDb,'o-');
ylabel(axLoAmp,'相对峰幅 (dB)');
yyaxis(axLoAmp,'right');
plot(axLoAmp,loDelayTable.TargetIndex,loDelayTable.SnrDb,'.--','MarkerSize',14);
ylabel(axLoAmp,'SNR (dB)');
title(axLoAmp,'逐目标峰幅与信噪比');
for loAx = [axLoAbs axLoRel axLoAmp]
    grid(loAx,'on');
    xlim(loAx,[0.5 height(loDelayTable)+0.5]);
    xticks(loAx,loDelayTable.TargetIndex);
    xlabel(loAx,'目标编号');
end

% 第 4 节可单独重复导出。任一同名文件已存在时，将本次四份结果一起放入新目录。
inspectSaveDir = inspectFrameDir;
if enableSaveOutputs
    loFiles = ["lo_tf_spectrum.png","lo_pulse_compression_eval.png","lo_delay_table.csv","lo_band_power.csv"];
    if any(isfile(fullfile(inspectSaveDir,loFiles)))
        inspectSaveDir = fullfile(inspectFrameDir,string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
        assert(~isfolder(inspectSaveDir),'hil:OutputExists','拒绝覆盖历史目录 %s。',inspectSaveDir);
    end
    saveOpts = struct('enable',true,'dir',inspectSaveDir,'dpi',150);
    save_output_artifact(figLoTfSpec,"figure",saveOpts,'lo_tf_spectrum');
    save_output_artifact(figLoEval,"figure",saveOpts,'lo_pulse_compression_eval');
    save_output_artifact(loDelayTable,"table",saveOpts,'lo_delay_table');
    save_output_artifact(loBandTable,"table",saveOpts,'lo_band_power');
    fprintf('已导出两张 PNG 和两份 CSV 到 %s。\n',inspectSaveDir);
end
% 无头运行保留句柄，检查后可执行 close([figLoTfSpec figLoEval])。
