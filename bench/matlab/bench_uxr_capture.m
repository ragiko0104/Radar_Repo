function result = bench_uxr_capture(cfg)
%BENCH_UXR_CAPTURE 按顺序采集 UXR 通道，保存原始波形及可选脉冲统计。
%
% 功能说明：
%   CH2 负沿 0.4 V 触发，CH1 采 33.3 ms，CH3 采 1.3 ms，均为 200 MSa/s。
%   两通道各留 0.1 ms 触发余量。单段缺失不超过 64 点且覆盖至少 99% 时按实测段评估。
%   CH1 从静默窗后逐 PRI 估计谱峰相对噪声底的 SNR，CH3 统计整段 RV。
%
% 输入参数：
%   cfg - JSON 路径或标量 struct。sessionDir 为会话目录，channels 默认
%         ["CH1","CH3"]，doAssess 默认 false，ipAddress 默认 192.168.1.100。
%         mockWaveforms 可按通道名提供电压向量 (V) 或驱动的模拟波形结构。
%         mode 和 waveform 为记录标签，默认 A 和 zxt4。
%
% 输出参数：
%   result - 标量 struct，含通道记录、MAT 路径和 JSON 摘要路径。
%            assessment 中 snrDb 为逐段估计值 (dB)，覆盖不足的段标记为空值。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeNonzeroLengthText(cfg.sessionDir);
if ~isfield(cfg,'channels'), cfg.channels = ["CH1","CH3"]; end
if ~isfield(cfg,'doAssess'), cfg.doAssess = false; end
if ~isfield(cfg,'ipAddress'), cfg.ipAddress = '192.168.1.100'; end
if ~isfield(cfg,'mode'), cfg.mode = 'A'; end
if ~isfield(cfg,'waveform'), cfg.waveform = 'zxt4'; end
channels = upper(strip(string(cfg.channels)));
if isscalar(channels), channels = strip(split(channels,',')); end
mustBeMember(channels,["CH1","CH3"]);
assert(~isempty(channels) && numel(unique(channels)) == numel(channels), ...
    'bench:Channels','通道列表为空或重复。');
validateattributes(cfg.doAssess,{'logical','numeric'},{'scalar','binary'});
mustBeMember(upper(string(cfg.mode)),["A","B"]);
mustBeMember(lower(string(cfg.waveform)),["zxt4","rcs10"]);

h = hil_default_config();
h.simCfg = rv_isar_default_config();
h.simCfg.isar.bodyRotationMode = "coneSpin";
h.tx.waveformType = "composite_rf";
h.dso.ipAddress = string(cfg.ipAddress);
h.dso.sampleRateHz = 200e6;
h.dso.triggerSource = "CHAN2";
h.dso.triggerSlope = "NEG";
h.dso.triggerLevelV = 0.4;
h.dso.useMock = isfield(cfg,'mockWaveforms');
outDir = fullfile(string(cfg.sessionDir),"uxr");
if ~isfolder(outDir), mkdir(outDir); end
[~,key] = fileparts(tempname(outDir));
stem = fullfile(outDir,"uxr_" + string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) + "_" + key);
records = repmat(struct('channel',"",'matPath',"",'sampleRateHz',0,'samples',0, ...
    'durationSec',0,'assessment',[]),1,numel(channels));
for k = 1:numel(channels)
    channel = channels(k);
    h.dso.channel = str2double(extractAfter(channel,"CH"));
    h.dso.captureDurationSec = 1.3e-3 + (channel == "CH1") * 32e-3;
    wave = [];
    if h.dso.useMock
        if iscell(cfg.mockWaveforms)
            wave = cfg.mockWaveforms{k};
        else
            wave = cfg.mockWaveforms.(channel);
        end
        if isnumeric(wave), wave = struct('voltageV',wave); end
        assert(isstruct(wave) && isscalar(wave) && isfield(wave,'voltageV') && ...
            ~isempty(wave.voltageV),'bench:Mock','模拟通道缺少 voltageV。');
    end
    matPath = stem + "_" + lower(channel) + ".mat";
    assert(~isfile(matPath),'bench:Output','拒绝覆盖已有采集文件。');
    capture = capture_one(h,wave,matPath);
    records(k).channel = channel;
    records(k).matPath = matPath;
    records(k).sampleRateHz = capture.sampleRateHz;
    records(k).samples = numel(capture.voltageV);
    records(k).durationSec = numel(capture.voltageV)/capture.sampleRateHz;
    if cfg.doAssess
        a = assess_segments(capture);
        records(k).assessment = a;
        fprintf('%s %d/%d segments >= 25 dB, min SNR %.2f dB\n', ...
            channel,a.complete,a.expected,a.minSnrDb);
    end
end
result = struct('mode',cfg.mode,'waveform',cfg.waveform,'channels',records, ...
    'triggerSource',h.dso.triggerSource,'triggerSlope',h.dso.triggerSlope, ...
    'triggerLevelV',h.dso.triggerLevelV,'jsonPath',stem + ".json");
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid >= 0,'bench:Output','%s',msg);
closeFile = onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(result));
fprintf('UXR_CAPTURE_DONE %s\n',result.jsonPath);
end

function capture = capture_one(h,wave,matPath)
conn = hil_dso_connect(h,wave);
release = onCleanup(@() conn.close());
% 驱动仅在自动时长下设置左触发点。显式时长也需要从触发时刻采满一帧。
conn.writeLine(':TIMebase:REFerence LEFT');
conn.writeLine(':TIMebase:POSition 0');
capture = hil_dso_capture(conn,h,struct('saveMatPath',matPath));
end

function a = assess_segments(capture)
fs = capture.sampleRateHz;
if capture.channel == 1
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
