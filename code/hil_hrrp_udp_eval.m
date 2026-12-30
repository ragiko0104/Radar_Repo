%% 1. 数据来源、会话路径与工程初始化
% Ctrl+Enter 逐节执行。选中赋值语句按 F9 改参，同帧重跑第 3、4 节，换观察目标只跑第 4 节。
% 批处理可预置 binFile 或 sessionDir、figVisible = 'off'、enableSaveOutputs = true，再 run 本脚本。
if ~exist('captureSource','var'),     captureSource = 'file'; end % file / workspace（hrrpIq，可选 hrrpMeta）
if ~exist('sessionDir','var'),        sessionDir = ''; end % 绝对路径或 results 下短会话名
if ~exist('binFile','var'),           binFile = ''; end % 显式 .bin 优先
if ~exist('binFrameIndex','var'),     binFrameIndex = 'last'; end % 按写入时间升序的完整帧序号，从 1 开始
if ~exist('fpgaRoot','var'),          fpgaRoot = ''; end % 含 repo/script/read_hrrp.m 的工程根目录
if ~exist('targetsJson','var'),       targetsJson = ''; end % 缺省读会话真值，再回退到工程 10 目标
if ~exist('mode','var'),              mode = ''; end % A / B，缺省按 session_meta.json 或 A
if ~exist('figVisible','var'),        figVisible = 'on'; end
if ~exist('enableSaveOutputs','var'), enableSaveOutputs = false; end
if ~exist('saveDir','var'),           saveDir = ''; end

% 编辑器分节执行时 mfilename 可能指向临时脚本，F9 时还可能为空。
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

%% 2. 加载一帧 HRRP-UDP 矩阵，按实测槽序建立场景和物理坐标轴
mustBeTextScalar(captureSource);
mustBeMember(string(captureSource),["file","workspace"]);
mustBeTextScalar(sessionDir);
mustBeTextScalar(targetsJson);
mustBeTextScalar(mode);
inspectSessionDir = string(sessionDir);
truthPath = string(targetsJson);
sessionMeta = struct();
evalParent = fullfile(inspectRoot,'results','hrrp_eval');
if inspectSessionDir ~= ""
    if fileparts(inspectSessionDir) == ""
        inspectSessionDir = fullfile(inspectRoot,'results',inspectSessionDir);
    end
    assert(isfolder(inspectSessionDir),'hil:MissingSession','会话目录不存在：%s。',inspectSessionDir);
    evalParent = fullfile(inspectSessionDir,'hrrp_eval');
    metaPath = fullfile(inspectSessionDir,'session_meta.json');
    if isfile(metaPath)
        metaText = fileread(metaPath,'Encoding','UTF-8');
        if ~isempty(metaText) && metaText(1) == char(65279), metaText = metaText(2:end); end
        sessionMeta = jsondecode(metaText);
        validateattributes(sessionMeta,{'struct'},{'scalar'});
    end
    if truthPath == "" && isfile(fullfile(inspectSessionDir,'targets_truth.json'))
        truthPath = fullfile(inspectSessionDir,'targets_truth.json');
    end
end
benchMode = upper(string(mode));
if benchMode == "" && isfield(sessionMeta,'mode'), benchMode = upper(string(sessionMeta.mode)); end
if benchMode == "", benchMode = "A"; end
mustBeTextScalar(benchMode);
mustBeMember(benchMode,["A","B"]);

hrrpBinPath = "";
if string(captureSource) == "file"
    mustBeTextScalar(binFile);
    mustBeTextScalar(fpgaRoot);
    hrrpBinPath = string(binFile);
    if hrrpBinPath == ""
        assert(inspectSessionDir ~= "",'hil:MissingSession','file 模式请指定 binFile 或 sessionDir。');
        useLastFrame = (isStringScalar(binFrameIndex) || ischar(binFrameIndex)) && strcmpi(binFrameIndex,'last');
        assert(useLastFrame || (isnumeric(binFrameIndex) && isscalar(binFrameIndex) && isreal(binFrameIndex) && ...
            isfinite(binFrameIndex) && binFrameIndex >= 1 && binFrameIndex == fix(binFrameIndex)), ...
            'hil:BinFrameIndex','binFrameIndex 须为 ''last'' 或正整数。');
    else
        assert(isfile(hrrpBinPath) && endsWith(hrrpBinPath,".bin",'IgnoreCase',true), ...
            'hil:MissingCapture','请选择有效的 HRRP BIN 文件：%s。',hrrpBinPath);
    end

    % 显式根目录优先。自动查找时不执行 PowerShell 配置，只提取 FpgaRoot 字面量。
    resolvedFpgaRoot = string(fpgaRoot);
    hrrpReader = which('read_hrrp');
    if resolvedFpgaRoot == "" && isempty(hrrpReader)
        fpgaRoots = strings(0,1);
        profilePath = fullfile(inspectRoot,'bench','profiles','amd495_default.psd1');
        if isfile(profilePath)
            rootToken = regexpi(fileread(profilePath,'Encoding','UTF-8'), ...
                '^\s*FpgaRoot\s*=\s*[''"]([^''"]+)[''"]','lineanchors','tokens','once');
            if ~isempty(rootToken), fpgaRoots(end+1,1) = string(rootToken{1}); end
        end
        for parentDir = [string(fileparts(inspectRoot)),string(fileparts(fileparts(inspectRoot)))]
            fpgaRoots(end+1,1) = fullfile(parentDir,'FPGAProj','47DR_ISAR_HRRP_UDP');
            fpgaRoots(end+1,1) = fullfile(parentDir,'47DR_ISAR_HRRP_UDP');
        end
        readerIdx = find(isfile(fullfile(fpgaRoots,'repo','script','read_hrrp.m')),1);
        assert(~isempty(readerIdx),'hil:HrrpReader','未找到 read_hrrp.m，请设置 fpgaRoot。');
        resolvedFpgaRoot = fpgaRoots(readerIdx);
    end
    if resolvedFpgaRoot ~= ""
        scriptDir = fullfile(resolvedFpgaRoot,'repo','script');
        [readerFound,readerFile] = fileattrib(fullfile(scriptDir,'read_hrrp.m'));
        assert(readerFound && isscalar(readerFile),'hil:HrrpReader','%s 内未找到 read_hrrp.m。',scriptDir);
        addpath(scriptDir);
        assert(strcmpi(which('read_hrrp'),readerFile.Name),'hil:HrrpReader', ...
            '当前 read_hrrp 与指定 FPGA 工程不匹配。');
    else
        resolvedFpgaRoot = string(fileparts(fileparts(fileparts(hrrpReader))));
    end

    if hrrpBinPath ~= ""
        [hrrpIq,hrrpMeta] = read_hrrp(hrrpBinPath);
    else
        % 与 bench_eval_single_frame 一致，长度初筛后仅计入通过协议校验的帧。
        bins = dir(fullfile(inspectSessionDir,'cpi_*.bin'));
        counts = 1:10;
        lengths = 8*ceil((16+12*counts)/8) + 32*1024*8*counts;
        bins = bins(~[bins.isdir] & ismember([bins.bytes],lengths));
        [~,frameOrder] = sort([bins.datenum]);
        if useLastFrame
            frameOrder = flip(frameOrder);
            wantedFrame = 1;
        else
            wantedFrame = double(binFrameIndex);
        end
        completeCount = 0;
        for frameIdx = frameOrder(:).'
            hrrpBinPath = string(fullfile(bins(frameIdx).folder,bins(frameIdx).name));
            try
                [hrrpIq,hrrpMeta] = read_hrrp(hrrpBinPath);
            catch cause
                if ~startsWith(cause.identifier,'HRRP:') || strcmp(cause.identifier,'HRRP:Open')
                    rethrow(cause);
                end
                continue
            end
            completeCount = completeCount + 1;
            if completeCount == wantedFrame, break; end
        end
        assert(completeCount == wantedFrame,'hil:NoFrame','未找到指定的完整 CPI 帧。');
    end
    fprintf('HRRP-UDP 文件 %s\n',hrrpBinPath);
else
    assert(exist('hrrpIq','var') == 1,'hil:MissingCapture','workspace 模式需要工作区变量 hrrpIq。');
    if ~exist('hrrpMeta','var') || isempty(hrrpMeta), hrrpMeta = struct(); end
    fprintf('HRRP-UDP 来源 workspace\n');
end
assert(isnumeric(hrrpIq) && ~issparse(hrrpIq) && ndims(hrrpIq) <= 3 && ...
    size(hrrpIq,1) == 32 && size(hrrpIq,2) == 1024 && size(hrrpIq,3) >= 1 && ...
    size(hrrpIq,3) <= 10 && all(isfinite(hrrpIq(:))), ...
    'hil:HrrpIq','hrrpIq 须为有限数值矩阵 32×1024×N，N 为 1 至 10。');
nTargets = size(hrrpIq,3);
validateattributes(hrrpMeta,{'struct'},{'scalar'});
if ~isfield(hrrpMeta,'cpi'), hrrpMeta.cpi = NaN; end
if ~isfield(hrrpMeta,'targetId'), hrrpMeta.targetId = 0:nTargets-1; end
validateattributes(hrrpMeta.cpi,{'numeric'},{'scalar','real'});
if ~isnan(hrrpMeta.cpi)
    validateattributes(hrrpMeta.cpi,{'numeric'},{'finite','integer','nonnegative'});
end
validateattributes(hrrpMeta.targetId,{'numeric'},{'vector','numel',nTargets,'real','finite','integer','nonnegative'});
descriptorValues = nan(nTargets,2);
descriptorFields = {'rangeQ27_5','velocityQ27_5'};
for fieldIdx = 1:2
    if isfield(hrrpMeta,descriptorFields{fieldIdx})
        codes = hrrpMeta.(descriptorFields{fieldIdx});
        validateattributes(codes,{'numeric'},{'vector','numel',nTargets,'real','finite'});
        descriptorValues(:,fieldIdx) = double(codes(:))/32;
    end
end
hrrpDescriptorTable = table((1:nTargets).',double(hrrpMeta.targetId(:)),descriptorValues(:,1), ...
    descriptorValues(:,2),'VariableNames',{'Target','BinTargetId','RangeM','VelocityMps'});
fprintf('模式 %s，CPI %g，%d 个目标，矩阵 %d×%d×%d（脉冲×距离单元×目标）。\n', ...
    benchMode,hrrpMeta.cpi,nTargets,size(hrrpIq,1),size(hrrpIq,2),nTargets);
disp(hrrpDescriptorTable);

% 全检按距离秩消除共同偏差，漏检按最近初距匹配。只重排场景，保留原始 IQ 槽序。
[simCfg,truthSummary] = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',truthPath));
truthOrder = (1:nTargets).';
if nTargets > truthSummary.targetCount
    warning('hil:TruthCount','真值仅有 %d 个目标，改用工程默认前 %d 个目标定标。', ...
        truthSummary.targetCount,nTargets);
    [simCfg,truthSummary] = bench_apply_targets_config(rv_isar_default_config());
elseif isfield(hrrpMeta,'rangeQ27_5')
    truthRangesM = [truthSummary.targets.R0_m];
    if nTargets == truthSummary.targetCount
        [~,slots] = sort(hrrpDescriptorTable.RangeM);
        [~,byRange] = sort(truthRangesM);
        truthOrder(slots) = byRange;
    else
        [~,truthOrder] = min(abs(hrrpDescriptorTable.RangeM-truthRangesM),[],2);
        assert(numel(unique(truthOrder)) == nTargets,'bench:TargetMatch', ...
            '实测距离无法唯一对应真值，请用 targetsJson 指定本帧目标。');
    end
end
simCfg.targets.targetIndices = truthOrder;
simCfg.switches.runMode = "isar";
simCfg.isar.bodyRotationMode = "coneSpin";
simCfg.isar.Na = size(hrrpIq,1);
simCfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
% 方位定标只用运动几何。沿用台架 rcs10 的初始姿态，无需加载回波合成用的复增益表。
if isfield(sessionMeta,'waveform') && strcmpi(sessionMeta.waveform,'rcs10')
    simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
end
if benchMode == "A"
    simCfg.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
    simCfg.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
    simCfg.isar.postprocess.rcmcSearchRadiusBins = 250;
else
    simCfg.isar.postprocess.loTrackingMode = "FIXED_FIRST_PULSE";
    simCfg.isar.postprocess.cropWindowMode = "MOVING_VELOCITY";
    simCfg.isar.postprocess.rcmcSearchRadiusBins = 80;
end
hrrpScene = rv_isar_build_scene(simCfg);
isarScene = isarpath_build_scene(hrrpScene);

%% 3. 特显点相位补偿、方位 FFT 成像与聚焦评估（同帧可反复执行）
if ~exist('phaseCompMode','var'),             phaseCompMode = 'VARIANCE_UNIT'; end % VARIANCE_UNIT / NONE
if ~exist('phaseThreshold','var'),            phaseThreshold = 0.12; end % radar.phase_cmp 超门限仍补偿
if ~exist('phaseMinPowerDb','var'),          phaseMinPowerDb = []; end % [] 沿用场景，非正 dB
if ~exist('windowType','var'),                windowType = 'NO'; end % NO / HAMMING / HANN(ING) / BLACKMAN
if ~exist('slowTimeZeroPaddingFactor','var'), slowTimeZeroPaddingFactor = 8; end % 32 × 8 = 256 点
if ~exist('plotTargetIndex','var'),           plotTargetIndex = 1; end % 1 / 1:10 / [1 3 5] / 'all'
% 距离半宽 (m)：[] 时单目标全轴、多目标各自主峰 ±3 m，Inf 强制全轴，正数指定半宽。
if ~exist('plotRangeHalfWidthM','var'),       plotRangeHalfWidthM = []; end

mustBeTextScalar(phaseCompMode);
phaseMode = upper(string(phaseCompMode));
assert(ismember(phaseMode,["VARIANCE_UNIT","NONE"]),'hil:PhaseCompMode', ...
    'phaseCompMode 须为 VARIANCE_UNIT 或 NONE。');
assert(isnumeric(phaseThreshold) && isreal(phaseThreshold) && isscalar(phaseThreshold) && ...
    isfinite(phaseThreshold) && phaseThreshold > 0,'hil:PhaseThreshold','phaseThreshold 须为有限正实标量。');
mustBeTextScalar(windowType);
slowWindow = upper(string(windowType));
if slowWindow == "HANN", slowWindow = "HANNING"; end % radar.ISAR_imaging 仅识别 HANNING
assert(ismember(slowWindow,["NO","HAMMING","HANNING","BLACKMAN"]),'hil:WindowType', ...
    'windowType 须为 NO、HAMMING、HANN（HANNING）或 BLACKMAN。');
assert(isnumeric(slowTimeZeroPaddingFactor) && isreal(slowTimeZeroPaddingFactor) && ...
    isscalar(slowTimeZeroPaddingFactor) && isfinite(slowTimeZeroPaddingFactor) && ...
    slowTimeZeroPaddingFactor > 0 && slowTimeZeroPaddingFactor == fix(slowTimeZeroPaddingFactor), ...
    'hil:PaddingFactor','slowTimeZeroPaddingFactor 须为正整数。');

% 由工程统一解析后处理参数。零填充倍率改变时重建方位轴，不重读 BIN 或生成仿真回波。
hrrpScene.cfgISAR.postprocess.phaseCompensationMode = phaseMode;
hrrpScene.cfgISAR.postprocess.phaseThreshold = double(phaseThreshold);
if ~isempty(phaseMinPowerDb), hrrpScene.cfgISAR.postprocess.phaseMinPowerDb = phaseMinPowerDb; end
hrrpScene.cfgISAR.postprocess.windowType = slowWindow;
hrrpScene.cfgISAR.postprocess.slowTimeZeroPaddingFactor = double(slowTimeZeroPaddingFactor);
hrrpPostCfg = isarpath_settings(hrrpScene.cfgISAR);
hrrpScene.isarSettings = hrrpPostCfg;
if isarScene.sharedParameters.slowTimeZeroPaddingFactor ~= hrrpPostCfg.slowTimeZeroPaddingFactor
    isarScene = isarpath_build_scene(hrrpScene);
else
    isarScene.cfg = hrrpScene.cfgISAR;
    isarScene.sharedParameters = hrrpPostCfg;
end

hrrpPost = struct();
hrrpPost.rangeAxisM = repmat({isarScene.commonRangeAxisM},nTargets,1);
hrrpPost.crossAxisM = isarScene.crossAxisM;
hrrpPost.hrrfAligned = cell(nTargets,1);
hrrpPost.phaseCompensatedHrrf = cell(nTargets,1);
hrrpPost.phaseCorrection = cell(nTargets,1);
hrrpPost.phaseReferenceMode = strings(nTargets,1);
hrrpPost.phaseReferenceDiagnostics = cell(nTargets,1);
hrrpPost.image = cell(nTargets,1);
hrrpPost.valid = false(nTargets,1);
hrrpPeakBin = nan(nTargets,1);
hrrpSnrDb = nan(nTargets,1);
dominantBin = nan(nTargets,1);
minNormVar = nan(nTargets,1);
for k = 1:nTargets
    h = double(hrrpIq(:,:,k));
    % 用各距离单元的慢时间平均功率定位峰值，以这些功率的中位数估计背景噪声底。
    magnitude = abs(h);
    binPower = mean(magnitude.^2,1);
    [peakPower,peakBin] = max(binPower);
    if peakPower > 0
        hrrpPeakBin(k) = peakBin;
        hrrpSnrDb(k) = 10*log10(peakPower/max(median(binPower),eps(peakPower)));
    end
    [phased,correction,phaseInfo] = isarpath_phase_compensate(h,hrrpPostCfg);
    if phaseInfo.mode == "VARIANCE_UNIT"
        dominantBin(k) = phaseInfo.referenceBin;
        minNormVar(k) = phaseInfo.minNormVar;
    end
    [hrrpPost.image{k},hrrpPost.valid(k)] = isarpath_azimuth_fft(phased,hrrpPostCfg);
    hrrpPost.hrrfAligned{k} = h;
    hrrpPost.phaseCompensatedHrrf{k} = phased;
    hrrpPost.phaseCorrection{k} = correction;
    hrrpPost.phaseReferenceMode(k) = phaseInfo.mode;
    hrrpPost.phaseReferenceDiagnostics{k} = phaseInfo;
end
hrrpIsarRes = struct('scene',isarScene,'cfg',isarScene.cfg,'sharedParameters',hrrpPostCfg,'post',hrrpPost);
[hrrpAssessDetail,hrrpMetricsTable] = assess_isar_image(hrrpIsarRes,struct('printSummary',true));
hrrpEvalTable = hrrpDescriptorTable;
hrrpEvalTable.HrrpPeakBin = hrrpPeakBin;
hrrpEvalTable.HrrpSnrDb = hrrpSnrDb;
hrrpEvalTable.DominantBin = dominantBin;
hrrpEvalTable.MinNormVar = minNormVar;
hrrpEvalTable.PhaseMode = hrrpPost.phaseReferenceMode;
hrrpEvalTable.ImageEntropy = hrrpMetricsTable.ImageEntropy;
hrrpEvalTable.ImageEntropyNormalized = hrrpMetricsTable.ImageEntropyNormalized;
hrrpEvalTable.ImagePslr2dDb = hrrpMetricsTable.ImagePslr2dDb;
hrrpEvalTable.Range3dBWidthM = [hrrpAssessDetail.range3dBWidth].';
hrrpEvalTable.CrossRange3dBWidthM = [hrrpAssessDetail.crossRange3dBWidth].';
hrrpEvalTable.ImageEnergyRatio3dB = hrrpMetricsTable.ImageEnergyRatio3dB;
hrrpEvalTable.Valid = hrrpPost.valid & [hrrpAssessDetail.valid].';
fprintf('HRRP-UDP 逐目标评估，方位窗 %s，FFT %d 点。\n',slowWindow,numel(isarScene.slowTimeDopplerAxisHz));
disp(hrrpEvalTable);

%% 4. HRRP-慢时间矩阵与 ISAR 图像可视化，按需防覆盖导出
mustBeTextScalar(figVisible);
mustBeMember(lower(string(figVisible)),["on","off"]);
validateattributes(enableSaveOutputs,{'logical','numeric'},{'scalar','binary'});
if isStringScalar(plotTargetIndex) || (ischar(plotTargetIndex) && isrow(plotTargetIndex))
    assert(strcmpi(plotTargetIndex,'all'),'hil:PlotTargetIndex','plotTargetIndex 的文本值仅支持 ''all''。');
    plotTargets = 1:nTargets;
else
    assert(isnumeric(plotTargetIndex) && isreal(plotTargetIndex) && isvector(plotTargetIndex) && ...
        ~isempty(plotTargetIndex) && all(plotTargetIndex >= 1 & plotTargetIndex <= nTargets & ...
        plotTargetIndex == fix(plotTargetIndex)),'hil:PlotTargetIndex', ...
        'plotTargetIndex 须为 1 至 %d 的整数标量、非空整数向量或 ''all''。',nTargets);
    plotTargets = unique(double(plotTargetIndex(:)).','stable');
end
assert(isnumeric(plotRangeHalfWidthM) && (isempty(plotRangeHalfWidthM) || ...
    (isscalar(plotRangeHalfWidthM) && isreal(plotRangeHalfWidthM) && plotRangeHalfWidthM > 0)), ...
    'hil:PlotRangeHalfWidthM','plotRangeHalfWidthM 须为 [] 或正实标量（含 Inf）。');
mustBeTextScalar(saveDir);

halfWidthM = double(plotRangeHalfWidthM);
if isscalar(plotTargets)
    nRows = 2;
    nCols = 2;
    profileCols = 1;
    figureSize = [1160 760];
else
    nCols = min(numel(plotTargets),5);
    nRows = ceil(numel(plotTargets)/nCols);
    profileCols = nCols;
    figureSize = [min(1750,325*nCols+110) 345*nRows+120];
    if isempty(halfWidthM), halfWidthM = 3; end
end
figOpts = {'NumberTitle','off','Color','w','Visible',lower(string(figVisible)),'WindowStyle','normal'};
figHrrpProfile = figure(figOpts{:},'Name','HRRP-UDP 距离像','Position',[45 45 figureSize]);
profileLayout = tiledlayout(figHrrpProfile,nRows,profileCols,'TileSpacing','compact','Padding','compact');
title(profileLayout,sprintf('HRRP-慢时间幅度   |   CPI %g   |   模式 %s',hrrpMeta.cpi,benchMode));
figHrrpIsar = figure(figOpts{:},'Name','HRRP-UDP 成像与聚焦评估','Position',[80 80 figureSize]);
imageLayout = tiledlayout(figHrrpIsar,nRows,nCols,'TileSpacing','compact','Padding','compact');
phaseLabel = strjoin(unique(hrrpEvalTable.PhaseMode(plotTargets),'stable'),'/');
title(imageLayout,sprintf('ISAR   |   CPI %g   |   相位 %s   |   窗 %s   |   方位 FFT %d 点', ...
    hrrpMeta.cpi,phaseLabel,hrrpPostCfg.windowType,numel(isarScene.slowTimeDopplerAxisHz)),'Interpreter','none');

pulseIndex = (1:numel(isarScene.pulseTimeSec)).';
axHrrpProfile = gobjects(size(plotTargets));
axIsarImage = gobjects(size(plotTargets));
tileTitles = strings(size(plotTargets));
for plotIdx = 1:numel(plotTargets)
    targetIdx = plotTargets(plotIdx);
    rangeM = hrrpPost.rangeAxisM{targetIdx};
    hrrpAmp = abs(hrrpPost.hrrfAligned{targetIdx});
    hrrpScale = max(max(hrrpAmp(:)),realmin);
    hrrpDb = 20*log10(max(hrrpAmp/hrrpScale,1e-4));
    axHrrpProfile(plotIdx) = nexttile(profileLayout);
    axProfile = axHrrpProfile(plotIdx);
    imagesc(axProfile,rangeM,pulseIndex,hrrpDb,[-50 0]);
    axis(axProfile,'xy');
    colormap(axProfile,turbo(256));
    xlabel(axProfile,'距离偏移 (m)');
    ylabel(axProfile,'脉冲号');
    title(axProfile,sprintf('T%d | 峰值 bin %g | SNR %.1f dB', ...
        targetIdx,hrrpEvalTable.HrrpPeakBin(targetIdx),hrrpEvalTable.HrrpSnrDb(targetIdx)));
    axIsarImage(plotIdx) = nexttile(imageLayout);
    quality = hrrpAssessDetail(targetIdx);
    if quality.valid
        tileTitles(plotIdx) = sprintf('T%d | 熵 %.2f | PSLR %.1f dB',targetIdx,quality.entropy,quality.pslr2dDb);
    else
        tileTitles(plotIdx) = sprintf('T%d | 无效',targetIdx);
    end
end
% 方位维已在成像时 fftshift，直接使用各目标的物理坐标。
plotting.draw_isar_img(hrrpPost.image(plotTargets),hrrpPost.rangeAxisM(plotTargets), ...
    hrrpPost.crossAxisM(plotTargets),'Axes',axIsarImage,'ApplyFftshiftDim1',false, ...
    'CLimDb',[-45 0],'Colormap',turbo(256),'Titles',tileTitles,'ShowColorbar',false, ...
    'XLabel','距离偏移 (m)','YLabel','方位 (m)');
profileBar = colorbar(axHrrpProfile(end));
imageBar = colorbar(axIsarImage(end));
profileBar.Label.String = '相对幅度 (dB)';
imageBar.Label.String = '相对幅度 (dB)';
if isscalar(plotTargets)
    % 两条距离像共用整帧峰值归一化，在幅度域求慢时间均值。
    if isfinite(hrrpEvalTable.DominantBin(targetIdx))
        refBin = hrrpEvalTable.DominantBin(targetIdx);
        xline(axProfile,rangeM(refBin),'--w',sprintf('特显点 %d',refBin), ...
            'LineWidth',1.3,'Tag','HrrpDominantBin');
    end
    axRangeProfile = nexttile(profileLayout);
    meanProfileDb = 20*log10(max(mean(hrrpAmp,1)/hrrpScale,1e-4));
    plot(axRangeProfile,rangeM,hrrpDb(1,:),rangeM,meanProfileDb,'LineWidth',1);
    xlim(axRangeProfile,axProfile.XLim);
    grid(axRangeProfile,'on');
    legend(axRangeProfile,{'第 1 脉冲','慢时间均值'},'Location','best');
    xlabel(axRangeProfile,'距离偏移 (m)');
    ylabel(axRangeProfile,'相对幅度 (dB)');
    title(axRangeProfile,'一维距离像');

    axIsarCut = nexttile(imageLayout);
    if quality.valid
        crossM = hrrpPost.crossAxisM{targetIdx};
        imageDb = 20*log10(max(hrrpPost.image{targetIdx},1e-4));
        plot(axIsarCut,rangeM-quality.peakRange,imageDb(quality.peakRow,:), ...
            crossM-quality.peakCrossRange,imageDb(:,quality.peakColumn),'LineWidth',1.1);
        yline(axIsarCut,-3,':k','-3 dB','HandleVisibility','off');
        ylim(axIsarCut,[-65 2]);
        legend(axIsarCut,{'距离向','方位向'},'Location','best');
        grid(axIsarCut,'on');
        xlabel(axIsarCut,'相对主峰偏移 (m)');
        ylabel(axIsarCut,'相对幅度 (dB)');
    else
        text(axIsarCut,0.5,0.5,'无有效图像峰值','HorizontalAlignment','center');
    end
    title(axIsarCut,'过二维主峰的剖面');

    axCompare = nexttile(imageLayout);
    yyaxis(axCompare,'left');
    bar(axCompare,hrrpEvalTable.Target,hrrpEvalTable.ImagePslr2dDb,0.6);
    ylabel(axCompare,'2D PSLR (dB)');
    yyaxis(axCompare,'right');
    plot(axCompare,hrrpEvalTable.Target,hrrpEvalTable.ImageEntropy,'o-','LineWidth',1.5);
    ylabel(axCompare,'图像熵');
    xlim(axCompare,[0.5 nTargets+0.5]);
    xticks(axCompare,1:nTargets);
    grid(axCompare,'on');
    xlabel(axCompare,'目标编号');
    title(axCompare,'各目标聚焦质量');

    axPhase = nexttile(imageLayout);
    plot(axPhase,pulseIndex,unwrap(angle(hrrpPost.phaseCorrection{targetIdx})),'o-','MarkerSize',4);
    grid(axPhase,'on');
    xlim(axPhase,[1 numel(pulseIndex)]);
    xlabel(axPhase,'脉冲号');
    ylabel(axPhase,'校正相位 (rad)');
    title(axPhase,sprintf('T%d | 逐脉冲相位补偿 | %s',targetIdx,phaseLabel),'Interpreter','none');
else
    profileBar.Layout.Tile = 'east';
    imageBar.Layout.Tile = 'east';
end

% 只缩放二维 ISAR 像。无效图像和 Inf 保留全轴，边缘主峰裁到实际距离范围。
for plotIdx = 1:numel(plotTargets)
    targetIdx = plotTargets(plotIdx);
    rangeM = hrrpPost.rangeAxisM{targetIdx};
    quality = hrrpAssessDetail(targetIdx);
    if quality.valid && ~isempty(halfWidthM) && isfinite(halfWidthM)
        peakM = quality.peakRange;
        widthM = max(halfWidthM,eps(peakM));
        xlim(axIsarImage(plotIdx),[max(rangeM(1),peakM-widthM) min(rangeM(end),peakM+widthM)]);
    elseif ~isscalar(plotTargets)
        xlim(axIsarImage(plotIdx),rangeM([1 end]));
    end
end

% 任一同名产物存在时整组改存到时间戳子目录，毫秒时间戳冲突时追加序号。
inspectSaveDir = string(saveDir);
outputStamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
if inspectSaveDir == "", inspectSaveDir = fullfile(evalParent,outputStamp); end
if enableSaveOutputs
    outputFiles = ["hrrp_profile.png","hrrp_isar_eval.png","hrrp_isar_metrics.csv"];
    if any(isfile(fullfile(inspectSaveDir,outputFiles)))
        outputParent = inspectSaveDir;
        inspectSaveDir = fullfile(outputParent,outputStamp);
        suffix = 0;
        while isfolder(inspectSaveDir) || isfile(inspectSaveDir)
            suffix = suffix+1;
            inspectSaveDir = fullfile(outputParent,outputStamp+"_"+suffix);
        end
    end
    saveOpts = struct('enable',true,'dir',inspectSaveDir,'dpi',150);
    save_output_artifact(figHrrpProfile,"figure",saveOpts,'hrrp_profile');
    save_output_artifact(figHrrpIsar,"figure",saveOpts,'hrrp_isar_eval');
    save_output_artifact(hrrpEvalTable,"table",saveOpts,'hrrp_isar_metrics');
    fprintf('已导出两张 PNG 和一份 CSV 到 %s。\n',inspectSaveDir);
end
