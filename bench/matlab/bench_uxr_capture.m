function result = bench_uxr_capture(cfg)
%BENCH_UXR_CAPTURE 采集 DSOZ592A 通道，按需评估脉冲、测量距速和生成 ISAR 图像。
%
% 功能说明：
%   默认背侧 AUX 负沿 0.4 V 触发，CH1 采 33.3 ms，CH2 采 1.3 ms，均为 200 MSa/s。
%   两通道各留 0.1 ms 触发余量。单段缺失不超过 64 点且覆盖至少 99% 时按实测段评估。
%   CH1 从静默窗后逐 PRI 估计谱峰相对噪声底的 SNR，CH2 统计整段 RV。
%   全周期归档按单通道依次采集，仅保存原码。DSOZ592A (OPT 050) 每路
%   上限 50 Mpts。CH1 连续记录，自动取可用最高档 200、100 或 50 MSa/s；
%   方案 2（-CycleEcho）的 CH2 RV 采用循环单发 RTIM，每帧 1.3 ms、200 MSa/s，
%   绕开 DSOZ592A 固件 06.70.00001 在 SEGM 模式查询 TTAG 时的崩溃问题。
%
% 输入参数：
%   cfg - JSON 路径或标量 struct。sessionDir 为会话目录，channels 默认
%         ["CH1","CH2"]，doAssess 默认 false，dsoIp 默认 "192.168.1.2"（兼容 ipAddress）。
%         triggerSource、triggerSlope 默认 "AUX"、"NEG"，triggerLevelV 默认 0.4 V。
%         mockWaveforms 可按通道名提供电压向量 (V) 或驱动的模拟波形结构。
%         cycleEcho 为逻辑标量或 0/1，默认 false。cycleFrames 为 1..100
%         的整数标量，默认 20。cycleIsarDurationSec 为正实数标量 (s)，
%         默认 [] 按 (cycleFrames+1)×33.2 ms 向上取整至毫秒，
%         CH1 最长 1 s（默认 20 帧为 0.698 s、50 MSa/s、34.9 Mpts）。
%         processMode 默认 none，可选 rv（CH2）、isar（CH1）或 both。
%         targetsJson 为可选真值路径，默认 10 目标。mode 默认 A，可选 B；
%         waveform 默认 zxt4，可选 rcs10、rv_rf。noPlots 默认 false。
%
% 输出参数：
%   result - 标量 struct，含通道记录、*_ch1.mat / *_ch2.mat 路径和 JSON 摘要路径。
%            assessment 中 snrDb 为逐段估计值 (dB)，覆盖不足的段标记为空值。
%            processing.rv 统计匹配率及未校准距速误差 (m、m/s)；
%            processing.isar 含逐目标质量指标及可选预览图路径。
%            全周期 channels 记录实际文件字节数、段数、时间戳 (s)、总点数
%            和累计采样时长 (s，不含段间间隔)，另列每段点数和时长。
%            CH2 多帧时间戳为主机观察到的完成时刻相对首帧的间隔，帧间可能跳过触发。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeNonzeroLengthText(cfg.sessionDir);
if ~isfield(cfg,'channels'), cfg.channels = ["CH1","CH2"]; end
if ~isfield(cfg,'doAssess'), cfg.doAssess = false; end
if ~isfield(cfg,'dsoIp')
    cfg.dsoIp = "192.168.1.2";
    if isfield(cfg,'ipAddress'), cfg.dsoIp = cfg.ipAddress; end
end
if ~isfield(cfg,'triggerSource'), cfg.triggerSource = "AUX"; end
if ~isfield(cfg,'triggerSlope'), cfg.triggerSlope = "NEG"; end
if ~isfield(cfg,'triggerLevelV'), cfg.triggerLevelV = 0.4; end
if ~isfield(cfg,'mode'), cfg.mode = 'A'; end
if ~isfield(cfg,'waveform'), cfg.waveform = 'zxt4'; end
if ~isfield(cfg,'processMode'), cfg.processMode = 'none'; end
if ~isfield(cfg,'noPlots'), cfg.noPlots = false; end
if ~isfield(cfg,'cycleEcho'), cfg.cycleEcho = false; end
if ~isfield(cfg,'cycleFrames'), cfg.cycleFrames = 20; end
if ~isfield(cfg,'cycleIsarDurationSec'), cfg.cycleIsarDurationSec = []; end
channels = upper(strip(string(cfg.channels)));
if isscalar(channels), channels = strip(split(channels,',')); end
assert(isvector(channels) && ~isempty(channels) && all(ismember(channels,["CH1","CH2"])) && ...
    numel(unique(channels)) == numel(channels),'bench:Channels','仅支持 CH1、CH2，通道列表不可为空或重复。');
validateattributes(cfg.doAssess,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.noPlots,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.cycleEcho,{'logical','numeric'},{'scalar','binary'});
validateattributes(cfg.cycleFrames,{'numeric'},{'scalar','integer','>=',1,'<=',100});
cfg.cycleFrames = double(cfg.cycleFrames);
if ~isempty(cfg.cycleIsarDurationSec)
    validateattributes(cfg.cycleIsarDurationSec,{'numeric'},{'scalar','real','finite','positive'});
end
mustBeTextScalar(cfg.mode);
mustBeTextScalar(cfg.waveform);
mustBeTextScalar(cfg.processMode);
mustBeMember(upper(string(cfg.mode)),["A","B"]);
mustBeMember(lower(string(cfg.waveform)),["zxt4","rcs10","rv_rf"]);
processMode = lower(string(cfg.processMode));
if cfg.cycleEcho && (cfg.doAssess || processMode ~= "none")
    error('bench:CycleEchoMode','cycleEcho 专用于原始全周期回波归档，请保持 processMode=''none'' 且关闭 doAssess。');
end
mustBeMember(processMode,["none","rv","isar","both"]);
doRv = ismember(processMode,["rv","both"]) && any(channels == "CH2");
doIsar = ismember(processMode,["isar","both"]) && any(channels == "CH1");

% 在连接任何通道之前检查连续记录的深度，CH2 单独归档不受 CH1 窗长限制。
if cfg.cycleEcho && any(channels == "CH1")
    isarDurationSec = double(cfg.cycleIsarDurationSec);
    if isempty(isarDurationSec)
        isarDurationSec = ceil((cfg.cycleFrames+1)*33.2)/1000;
    end
    ratesHz = [200e6 100e6 50e6];
    points = ceil(isarDurationSec*ratesHz);
    rateIndex = find(points<=50e6,1);
    assert(~isempty(rateIndex),'bench:DsoMemory', ...
        ['CH1 采集 %.9g s 在最低 50 MSa/s 下仍需 %.0f 点，超过 DSOZ592A ' ...
         '(OPT 050) 每通道 50 Mpts 上限。请将连续采集时间缩短至 1 s 以内。'], ...
        isarDurationSec,points(end));
    isarRateHz = ratesHz(rateIndex);
end

dso = struct('ipAddress',string(cfg.dsoIp),'sampleRateHz',200e6,'timebasePositionSec',0, ...
    'triggerSource',upper(string(cfg.triggerSource)),'triggerSlope',upper(string(cfg.triggerSlope)), ...
    'triggerLevelV',cfg.triggerLevelV,'useMock',isfield(cfg,'mockWaveforms'), ...
    'singleChannelOnly',logical(cfg.cycleEcho));
h = hil_default_config(struct('dso',dso));
h.simCfg = rv_isar_default_config();
h.simCfg.isar.bodyRotationMode = "coneSpin";
h.tx.waveformType = "composite_rf";
processing = struct();
if doRv || doIsar
    [h.simCfg,truth] = bench_apply_targets_config(h.simCfg,cfg);
    h.simCfg.switches.runMode = processMode;
    if doIsar
        p = h.simCfg.isar.postprocess;
        p.timeWindowMode = "MOVING_PULSE";
        if strcmpi(cfg.mode,'A')
            p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
            p.cropWindowMode = "FIXED_FIRST_PULSE";
            p.rcmcSearchRadiusBins = 250;
        else
            p.loTrackingMode = "FIXED_FIRST_PULSE";
            p.cropWindowMode = "MOVING_VELOCITY";
            p.rcmcSearchRadiusBins = 80;
        end
        if strcmpi(cfg.waveform,'rcs10')
            h.simCfg.scatterer.modelTypes = "rcs_cone";
            h.simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
            p.phaseCompensationMode = "MODEL_CA";
        end
        h.simCfg.isar.postprocess = p;
    end
    scene = rv_isar_build_scene(h.simCfg);
end
outDir = fullfile(string(cfg.sessionDir),"uxr");
if ~isfolder(outDir), mkdir(outDir); end
[~,key] = fileparts(tempname(outDir));
stem = fullfile(outDir,"uxr_" + string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) + "_" + key);
records = repmat(struct('channel',"",'matPath',"",'sampleRateHz',0,'samples',0, ...
    'durationSec',0,'assessment',[]),1,numel(channels));
baseDso = h.dso;
for k = 1:numel(channels)
    channel = channels(k);
    h.dso = baseDso;
    h.dso.channel = str2double(extractAfter(channel,"CH"));
    switch channel
        case "CH1"
            role = "isar";
            if cfg.cycleEcho
                h.dso.segmentCount = 1;
                h.dso.captureDurationSec = isarDurationSec;
                h.dso.sampleRateHz = isarRateHz;
            else
                % 33.3 ms × 200 MSa/s 浮点乘积略大于 6660000，避免驱动 ceil 多取一点。
                h.dso.captureDurationSec = 33.3e-3 - eps(33.3e-3);
            end
        case "CH2"
            role = "rv";
            h.dso.captureDurationSec = 1.3e-3;
            if cfg.cycleEcho
                h.dso.segmentCount = cfg.cycleFrames;
                h.dso.multiFrameMode = "rtim_loop";
                h.dso.sampleRateHz = 200e6;
            end
    end
    wave = [];
    if h.dso.useMock
        if iscell(cfg.mockWaveforms)
            wave = cfg.mockWaveforms{k};
        else
            wave = cfg.mockWaveforms.(channel);
        end
        if isnumeric(wave), wave = struct('voltageV',wave); end
        assert(isstruct(wave) && isscalar(wave) && ...
            ((isfield(wave,'voltageV') && ~isempty(wave.voltageV)) || ...
             (isfield(wave,'segments') && ~isempty(wave.segments))), ...
            'bench:Mock','模拟通道缺少 voltageV 或 segments。');
    end
    suffix = lower(channel);
    if cfg.cycleEcho, suffix = suffix + "_" + role + "_cycle"; end
    matPath = stem + "_" + suffix + ".mat";
    assert(~isfile(matPath),'bench:Output','拒绝覆盖已有采集文件。');
    capture = capture_one(h,wave,matPath,logical(cfg.cycleEcho));
    records(k).channel = channel;
    records(k).matPath = matPath;
    records(k).sampleRateHz = capture.sampleRateHz;
    if cfg.cycleEcho
        info = dir(matPath);
        records(k).cycleEcho = true;
        records(k).cycleFrames = cfg.cycleFrames;
        records(k).rawOutput = true;
        records(k).segmentCount = capture.segmentCount;
        records(k).segmentTimestampsSec = capture.segmentTimestampsSec;
        records(k).samples = numel(capture.rawWord);
        records(k).samplesPerSegment = size(capture.rawWord,1);
        records(k).segmentDurationSec = records(k).samplesPerSegment/capture.sampleRateHz;
        records(k).bytes = info.bytes;
    else
        records(k).samples = numel(capture.voltageV);
    end
    records(k).durationSec = records(k).samples/capture.sampleRateHz;
    if cfg.doAssess
        a = assess_segments(capture,role);
        records(k).assessment = a;
        fprintf('%s %d/%d segments >= 25 dB, min SNR %.2f dB\n', ...
            channel,a.complete,a.expected,a.minSnrDb);
    end
    if doRv && role == "rv"
        processing.rv = process_rv(capture,scene,h);
    elseif doIsar && role == "isar"
        processing.isar = process_isar(capture,scene,h,truth.targets,stem,cfg.noPlots);
    end
end
result = struct('mode',cfg.mode,'waveform',cfg.waveform,'channels',records, ...
    'processMode',processMode,'processing',processing, ...
    'triggerSource',h.dso.triggerSource,'triggerSlope',h.dso.triggerSlope, ...
    'triggerLevelV',h.dso.triggerLevelV,'jsonPath',stem + ".json");
if cfg.cycleEcho
    result.cycleEcho = true;
    result.cycleFrames = cfg.cycleFrames;
    result.rawOutput = true;
end
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid >= 0,'bench:Output','%s',msg);
closeFile = onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(result));
fprintf('UXR_CAPTURE_DONE %s\n',result.jsonPath);
end

function capture = capture_one(h,wave,matPath,rawOutput)
%CAPTURE_ONE 采集并保存单通道记录。
% 功能说明：每次使用独立连接，保存成功或异常退出均释放连接。
% 输入参数：h 为 1×1 HIL 配置，wave 为模拟结构或 []，matPath 为路径字符串，
%           rawOutput 为是否保留原始码的逻辑标量。
% 输出参数：capture 为含波形及定标数据的 1×1 struct。
conn = hil_dso_connect(h,wave);
release = onCleanup(@() conn.close());
capture = hil_dso_capture(conn,h,struct('saveMatPath',matPath,'rawOutput',rawOutput));
end

function summary = process_rv(capture,scene,h)
%PROCESS_RV 评估 CH2 六段回波。
% 功能说明：只对已匹配目标统计原始误差，无匹配时均值和 RMS 为 NaN。
% 输入参数：capture、scene、h 分别为标量采集、场景及 HIL 结构体。
% 输出参数：summary 为含检测数、匹配率和距速误差 (m、m/s) 的标量结构体。
rv = hil_process_rv_capture(capture,scene,h,struct('useTimeOrigin',true));
[detail,rows] = assess_rv_measurement(rv);
dr = rows.RawRangeM - rows.TruthRangeM;
dv = rows.RawVelocityMps - rows.TruthVelocityMps;
summary = struct('expectedCount',height(rows),'detectedCount',detail.matchedCount+detail.falseEstimateCount, ...
    'matchedCount',detail.matchedCount,'missedTargetCount',detail.missedTargetCount, ...
    'falseEstimateCount',detail.falseEstimateCount,'matchRate',detail.matchedCount/height(rows), ...
    'rangeMeanErrM',mean(dr,'omitnan'),'rangeRmsErrM',sqrt(mean(dr.^2,'omitnan')), ...
    'velocityMeanErrMps',mean(dv,'omitnan'),'velocityRmsErrMps',sqrt(mean(dv.^2,'omitnan')), ...
    'paddedSamples',rv.hilPreprocess.paddedSamples);
fprintf('UXR RV matched %d/%d, RMS %.4f m, %.4f m/s\n',summary.matchedCount, ...
    summary.expectedCount,summary.rangeRmsErrM,summary.velocityRmsErrMps);
end

function summary = process_isar(capture,scene,h,targets,stem,noPlots)
%PROCESS_ISAR 从 CH1 复合帧截取拍频段并成像。
% 功能说明：与发射端共用历元和段偏移，逐目标评估图像并可选绘制预览。
% 输入参数：capture、scene、h 为标量结构体，targets 为 N 个真值，stem 为
%           输出文件名前缀，noPlots 为是否关闭绘图的逻辑标量。
% 输出参数：summary 为含 N 个图像质量指标和预览图路径的标量结构体。
[plan,source] = hil_plan_waveforms(scene,h);
offsetSec = plan.rvDurationSec + h.tx.rvIsarGapSec;
isarScene = source.atEpoch("isar",offsetSec);
p = isarScene.isarSettings;
if p.phaseCompensationMode == "MODEL_CA"
    isarScene.cfgISAR.priorAccelerationMps2 = isarScene.truth.a_radial;
end
opts = struct('useTimeOrigin',true,'segmentOffsetSec',offsetSec);
isar = hil_process_isar_capture(capture,isarScene,[],h,opts);
metrics = assess_isar_image(isar);
[metrics.targetId] = targets.id;
pngPaths = strings(0,1);
if ~noPlots
    fig = plot_isar_images(isar,struct('visible','off'));
    cleanup = onCleanup(@() close(fig));
    pngPaths(1,1) = stem + "_isar.png";
    exportgraphics(fig,pngPaths(1),'Resolution',150);
end
summary = struct('targetCount',numel(metrics),'validCount',nnz([metrics.valid]), ...
    'metrics',metrics,'pngPaths',pngPaths,'segmentOffsetSec',offsetSec, ...
    'loTrackingMode',p.loTrackingMode,'cropWindowMode',p.cropWindowMode, ...
    'rcmcRadius',p.rcmcSearchRadiusBins,'paddedSamples',isar.hilPreprocess.paddedSamples);
fprintf('UXR ISAR valid %d/%d\n',summary.validCount,summary.targetCount);
end

function a = assess_segments(capture,role)
%ASSESS_SEGMENTS 按采集用途统计有效段数和谱峰。
% 功能说明：ISAR 逐 PRI 评估，RV 整段评估。
% 输入参数：capture 为采集结构体，role 为 "isar" 或 "rv" 字符串标量。
% 输出参数：a 为含段数、信噪比 (dB) 和峰值频率 (Hz) 的标量结构体。
fs = capture.sampleRateHz;
if role == "isar"
    n = 32;
    durationSec = 1e-3;
    startSec = 1.2e-3;
else
    n = 1;
    durationSec = 1.2e-3;
    startSec = 0;
end
width = round(fs*durationSec);
assert(width >= 4,'bench:Sampling','采样率不足。');
snrDb = nan(1,n);
peakHz = nan(1,n);
for k = 1:n
    first = round((startSec+(k-1)*durationSec-capture.timeOriginSec)*fs)+1;
    last = min(first+width-1,numel(capture.voltageV));
    first = max(1,first);
    count = last-first+1;
    if width-count > 64 || count < 0.99*width, continue; end
    x = double(capture.voltageV(first:last));
    power = abs(fft(x-mean(x))).^2;
    power = power(2:floor(count/2)+1);
    [peak,bin] = max(power);
    if peak > 0
        % 指数分布噪声功率的中位数为均值的 ln(2) 倍。
        floorPower = max(median(power)/log(2),eps(peak));
        snrDb(k) = 10*log10(peak/floorPower);
        peakHz(k) = bin*fs/count;
    end
end
a = struct('expected',n,'complete',nnz(snrDb >= 25),'snrDb',snrDb, ...
    'minSnrDb',min(snrDb,[],'omitnan'),'peakHz',peakHz,'passed',all(snrDb >= 25));
end
