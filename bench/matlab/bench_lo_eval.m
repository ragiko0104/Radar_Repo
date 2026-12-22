function [result,scpiLog] = bench_lo_eval(cfg)
%BENCH_LO_EVAL 直采或回放一个 PRI 的合路本振，脉压评估各路起始时延。
%
% 功能说明：
%   读取已下发的量化起点，缺省按目标初距和交替拍频偏置生成先验。
%   将 UXR 首点从触发时间轴移到 PRI 0 时间轴，用 hil_eval_lo_delays
%   盲检和一对一配对。绝对误差保留公共偏置，相对误差扣除该偏置。
%
% 输入参数：
%   cfg - JSON 路径或 1×1 struct。必填 sessionDir 为会话目录。
%     可选 pushedTableJson 优先于 targetsJson 路径，两者均空时用默认 10 目标。
%     dsoIp 默认 192.168.1.2，channel 默认 2，在线支持 1..2。
%     sampleRateHz 默认 40e9 Hz，另支持 50/64/80/128/160 GSa/s。
%     在线采样率达到 80 GSa/s 时关闭未用于采集或边沿触发的另一通道。
%     captureDurationSec 默认 1 ms（40 GSa/s 时采集 4000 万点），
%     timebasePositionSec 默认 1.2 ms（无静默窗设 0）。triggerSource 默认
%     AUX，triggerSlope 默认 NEG，triggerLevelV 默认 0.4 V。
%     absToleranceUs / relToleranceUs 默认 0.5 / 0.05 µs。
%     useMock / noPlots 默认 false。mockWaveform 可为实电压向量 (V)
%     或 hil_dso_connect 模拟记录。captureMatPath 非空则仅读取离线 MAT。
%     模拟或离线记录首点为 0 时，视为已从 PRI 0 起点截取。
%
% 输出参数：
%   result - 1×1 struct，channel 优先取文件记录的实际通道（兼容历史 CH4）。
%            另含匹配、漏检、多检计数，误差 (µs)、逐槽状态、
%            passed、jsonPath 及可选 pngPath。漏检的数值在 JSON 中为 null。
%   scpiLog - N×1 string，可选的示波器命令记录，离线回放时为空。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeNonzeroLengthText(cfg.sessionDir);
defaults = struct('pushedTableJson',"",'targetsJson',"",'captureMatPath',"", ...
    'dsoIp',"192.168.1.2",'channel',2,'sampleRateHz',40e9, ...
    'captureDurationSec',1e-3,'timebasePositionSec',1.2e-3, ...
    'triggerSource',"AUX",'triggerSlope',"NEG",'triggerLevelV',0.4, ...
    'absToleranceUs',0.5,'relToleranceUs',0.05,'noPlots',false, ...
    'useMock',false,'mockWaveform',[]);
for key = string(fieldnames(defaults)).'
    if ~isfield(cfg,key) || isempty(cfg.(key)), cfg.(key) = defaults.(key); end
end
for key = ["pushedTableJson","targetsJson","captureMatPath"]
    mustBeTextScalar(cfg.(key));
    cfg.(key) = string(cfg.(key));
end
maxChannel = 2;
if cfg.captureMatPath ~= "", maxChannel = 4; end
validateattributes(cfg.channel,{'numeric'},{'scalar','integer','>=',1,'<=',maxChannel});
validateattributes(cfg.sampleRateHz,{'numeric'},{'scalar','real','finite'});
mustBeMember(cfg.sampleRateHz,[40e9 50e9 64e9 80e9 128e9 160e9]);
validateattributes(cfg.captureDurationSec,{'numeric'},{'scalar','real','positive','finite'});
validateattributes(cfg.timebasePositionSec,{'numeric'},{'scalar','real','finite'});
validateattributes(cfg.absToleranceUs,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(cfg.relToleranceUs,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(cfg.useMock,{'numeric','logical'},{'scalar','binary'});
validateattributes(cfg.noPlots,{'numeric','logical'},{'scalar','binary'});
cfg.useMock = cfg.useMock || ~isempty(cfg.mockWaveform);

evalCfg = delay_prior(cfg);
evalCfg.numPulses = 1;
evalCfg.absToleranceSec = cfg.absToleranceUs*1e-6;
evalCfg.relToleranceSec = cfg.relToleranceUs*1e-6;
evalCfg.enablePlot = ~cfg.noPlots;
if cfg.captureMatPath ~= ""
    capture = hil_load_dso_waveform(cfg.captureMatPath);
    if isfield(capture,'channel') && ~isempty(capture.channel)
        validateattributes(capture.channel,{'numeric'},{'scalar','integer','>=',1,'<=',4});
        cfg.channel = capture.channel;
    end
    scpiLog = strings(0,1);
else
    capture = read_scope(cfg);
    scpiLog = capture.scpiLog;
end
originSec = capture.timeOriginSec;
% 保留实测首点与设定位置的偏差，避免以记录首点代替真实触发基准。
if (cfg.captureMatPath == "" && ~cfg.useMock) || originSec ~= 0
    capture.timeOriginSec = originSec - cfg.timebasePositionSec;
end
report = hil_eval_lo_delays(capture,evalCfg);
p = report.perPulse;
t = p.targetTable;
outDir = string(cfg.sessionDir);
if ~isfolder(outDir), mkdir(outDir); end
stem = fullfile(outDir,"lo_eval_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
result = struct('expectedCount',height(t),'matchedCount',p.matchedCount, ...
    'missingCount',p.missingCount,'extraCount',p.extraCount, ...
    'maxAbsErrUs',max(abs(t.absErrorSec),[],'omitnan')*1e6, ...
    'maxRelErrUs',p.maxAbsRelErrorSec*1e6, ...
    'rmsRelErrUs',sqrt(mean(t.relErrorSec.^2,'omitnan'))*1e6, ...
    'commonOffsetUs',p.commonOffsetSec*1e6,'passed',report.passed, ...
    'absToleranceUs',cfg.absToleranceUs,'relToleranceUs',cfg.relToleranceUs, ...
    'channel',cfg.channel,'sampleRateHz',capture.sampleRateHz,'samples',numel(capture.voltageV), ...
    'timeOriginSec',originSec,'timebasePositionSec',cfg.timebasePositionSec, ...
    'analysisOriginSec',capture.timeOriginSec,'captureMatPath',cfg.captureMatPath, ...
    'pushedTableJson',cfg.pushedTableJson,'targetsJson',cfg.targetsJson, ...
    'expectedDelaysUs',t.expectedStartSec*1e6,'measuredDelaysUs',t.measuredStartSec*1e6, ...
    'status',t.status,'jsonPath',stem+".json",'pngPath',"");
if ~isempty(report.figureHandle)
    closeFigure = onCleanup(@() close(report.figureHandle));
    result.pngPath = stem+".png";
    exportgraphics(report.figureHandle,result.pngPath,'Resolution',160);
end
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid >= 0,'bench:Output','%s',msg);
closeFile = onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(result));
fprintf(['LO_EVAL_%s matched=%d/%d missing=%d extra=%d maxAbsErrUs=%.6g ' ...
    'maxRelErrUs=%.6g rmsRelErrUs=%.6g %s\n'],report.verdict, ...
    result.matchedCount,result.expectedCount,result.missingCount,result.extraCount, ...
    result.maxAbsErrUs,result.maxRelErrUs,result.rmsRelErrUs,result.jsonPath);
end

function prior = delay_prior(cfg)
%DELAY_PRIOR 构造一个 PRI 的本振时延先验。
% 功能说明：优先读取下发表中活动槽的量化起点，无表时使用场景初距。
% 输入参数：cfg 为含可选 pushedTableJson 和 targetsJson 的标量结构体。
% 输出参数：prior 为 hil_eval_lo_delays 的先验结构体，距离单位 m，频偏单位 Hz。
sim = rv_isar_default_config();
if cfg.pushedTableJson == ""
    sim = bench_apply_targets_config(sim,struct('targetsJson',cfg.targetsJson));
    prior = struct('targetRangeM',sim.targets.R0,'frequencyBiasHz',sim.isar.frequencyBiasHz);
    return
end
tab = jsondecode(fileread(cfg.pushedTableJson,'Encoding','UTF-8'));
assert(isstruct(tab) && isscalar(tab) && isfield(tab,'lo_quantized_delays_us'), ...
    'bench:LoTable','缺少 lo_quantized_delays_us。');
n = 10;
if isfield(tab,'lo_active_targets'), n = tab.lo_active_targets; end
validateattributes(n,{'numeric'},{'scalar','integer','>=',1,'<=',10});
delays = tab.lo_quantized_delays_us;
assert(isnumeric(delays) && isvector(delays) && numel(delays)>=n && numel(delays)<=10, ...
    'bench:LoTable','量化时延表与活动槽数不符。');
delays = delays(1:n);
validateattributes(delays,{'numeric'},{'real','finite','nonnegative','<',sim.isar.T*1e6});
% 量化起点已含拍频和公共偏移，只换算为等效斜距，不再叠加频偏。
prior = struct('targetRangeM',delays(:)*1e-6*(sim.constants.c/2), ...
    'frequencyBiasHz',0,'biasMode',"none");
end

function capture = read_scope(cfg)
%READ_SCOPE 从示波器或模拟连接读取实射频。
% 功能说明：按指定的触发、采样率和时基定位采集，退出时释放连接。
% 输入参数：cfg 为已填充采集默认值的标量结构体，时间单位 s，采样率单位 Hz。
% 输出参数：capture 为标量结构体，含 N×1 实电压 (V) 与实测时间轴。
dso = struct('ipAddress',string(cfg.dsoIp),'channel',cfg.channel, ...
    'singleChannelOnly',cfg.sampleRateHz >= 80e9 && cfg.channel <= 2, ...
    'sampleRateHz',cfg.sampleRateHz,'captureDurationSec',cfg.captureDurationSec, ...
    'timebasePositionSec',cfg.timebasePositionSec,'triggerSource',upper(string(cfg.triggerSource)), ...
    'triggerSlope',cfg.triggerSlope,'triggerLevelV',cfg.triggerLevelV,'useMock',cfg.useMock);
h = hil_default_config(struct('dso',dso));
wave = cfg.mockWaveform;
if isnumeric(wave) && ~isempty(wave), wave = struct('voltageV',wave); end
conn = hil_dso_connect(h,wave);
release = onCleanup(conn.close);
capture = hil_dso_capture(conn,h);
end
