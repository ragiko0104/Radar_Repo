function stream = hil_stream_isar_rf(scene, hilCfg, options)
%HIL_STREAM_ISAR_RF 构造宽带 ISAR 实射频回波的内存分块流。
%
% 功能说明：
%   按各散射体的回波包络定位有效窗，只在当前块交集内查询低速率
%   状态节点。斜距采用三次样条，复权重线性插值。stopAndGo 使用脉首
%   状态。逐点的双程时延、闭区间脉宽门和 LFM 相位由公共库计算。
%   FEKO 目标在 RV 子段发射时刻或 ISAR 脉首查询复散射表，按 AWG
%   采样率合成稀疏实射频脉冲，按有符号支撑叠加卷积和时间缩放尾迹。
%   exactScan 扫描各有效窗的并集，marginEstimate 使用相干幅度上界。
%
% 输入参数：
%   scene   - 1×1 struct，rv_isar_build_scene 返回的通用场景。
%   hilCfg  - 1×1 struct，hil_default_config 返回的 HIL 配置。
%   options - 可选 1×1 struct。priorMotion 为距离 (m)、径向速度 (m/s)
%             先验，默认 []。sceneOptions 透传给 isarpath_build_scene，
%             默认空结构。targetAmplitude 为目标数×Na 或目标数×1 的
%             相干幅度（无量纲），默认全 1。fixedPeakScale 默认 []，传正有限
%             标量时直接用作归一化除数，不扫描峰值。scanProgressFcn 默认 []，
%             非空时在每个扫描块前调用无参函数，可用于检查取消请求。
%             rcsCacheCapacityBytes 为可选正有限数值标量（字节），优先于
%             环境变量 HIL_RCS_CACHE_MIB（MiB）。默认按 Windows 可用物理
%             内存的 15% 取整至 MiB，限制在 512 MiB 至 12 GiB，其他平台
%             或查询失败时使用 512 MiB。
%
% 输出参数：
%   stream - 1×1 struct，含 plan、isarScene、peakScale、numChunks。
%            [x,offset,len] = stream.getChunk(k)，k 从 1 起，x 为 len×1
%            归一化实数 double，offset 为 64 GSa/s 域零基偏移（点）。
%            含 RCS 时 getRcsCacheStats() 返回命中、未命中次数及缓存字节数。
%            零观测转角场景仍有物理回波，此时横向米制坐标为空。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
if isfield(options,'fixedPeakScale') && ~isempty(options.fixedPeakScale)
    validateattributes(options.fixedPeakScale,{'numeric'},{'scalar','real','finite','positive'});
end
% RV 和复合入口只传扫频参数，共用下方的调度和分块合成器。
if isfield(scene, 'lfmSequence')
    stream = build_rf_stream(scene.lfmSequence, hilCfg.tx, options);
    return
end
hilCfg.tx.waveformType = "isar_rf";
if ~isfield(options, 'priorMotion'), options.priorMotion = []; end
if ~isfield(options, 'sceneOptions'), options.sceneOptions = struct(); end
noMotion = isfield(scene.cfgISAR,'bodyRotationMode') && strcmpi(scene.cfgISAR.bodyRotationMode,'none');
if noMotion
    scene.cfgISAR.bodyRotationMode = "constantBodyRate";
    scene.cfgISAR.omegaBody_B = [0 0 0];
end
try
    isarScene = isarpath_build_scene(scene, options.priorMotion, options.sceneOptions);
catch err
    if ~strcmp(err.identifier, 'RadarProject:ISARMotion:UnobservableAspect'), rethrow(err), end
    isarScene = acquisition_without_cross_range(scene, options);
end
if noMotion
    isarScene.cfg.bodyRotationMode = "none";
    isarScene.microMotion.mode = "none";
end
if isfield(options,'sceneOnly') && options.sceneOnly
    stream = struct('isarScene',isarScene);
    return
end
cfg = isarScene.cfg;
mustBeMember(cfg.echoMode, ["fastTimeExact","stopAndGo"]);
plan = hil_plan_waveforms(scene,hilCfg);
rf = struct('plan',plan,'targets',isarScene.targetsISAR,'radarState',isarScene.radarState, ...
    'isarScene',isarScene,'c',cfg.propagationSpeed);
stream = build_rf_stream(rf, hilCfg.tx, options);
stream.isarScene = isarScene;
end

function s = acquisition_without_cross_range(scene, options)
% 成像参考入口要求非零观测转角。静止标定物只需采集与去斜所用的状态，
% 保留实际姿态、相干权重和先验，不为其构造横向距离标尺。
cfg = scene.cfgISAR;
s.cfg = cfg;
s.sharedParameters = scene.isarSettings;
s.nTargets = numel(scene.targets);
s.fsHighHz = cfg.fs;
s.fsScopeHz = cfg.fs_scope;
s.NHigh = round(cfg.T*cfg.fs);
s.NScope = round(cfg.T*cfg.fs_scope);
s.fastTimeSec = (0:s.NHigh-1)/cfg.fs;
s.slowTimeRelativeSec = (0:cfg.Na-1).' * cfg.Ta;
s.pulseTimeSec = cfg.startTimeSec + s.slowTimeRelativeSec;
s.radarState = scene.radarState;
s.radarState.carrierFrequencyHz = cfg.fc;
s.radarState.wavelengthM = cfg.lambda;
s.priorRangeM = scene.truth.R0(:);
s.priorVelocityMps = scene.truth.v_radial0(:);
s.priorSource = "truth";
if ~isempty(options.priorMotion)
    s.priorRangeM = options.priorMotion.rangeM(:);
    s.priorVelocityMps = options.priorMotion.velocityMps(:);
    s.priorSource = "supplied";
end
s.freqBiasHz = cfg.frequencyBiasHz(:);
s.timeBiasSec = s.freqBiasHz/cfg.kr;
s.referenceStartTimeSec = 2*s.priorRangeM/cfg.propagationSpeed - s.timeBiasSec;
opts = options.sceneOptions;
s.tauTxSec = 0;
if isfield(opts,'tauTxSec') && ~isempty(opts.tauTxSec), s.tauTxSec = opts.tauTxSec; end
s.tauRefSec = s.tauTxSec;
if isfield(opts,'tauRefSec') && ~isempty(opts.tauRefSec), s.tauRefSec = opts.tauRefSec; end
s.dechirpOptions = struct('Mode', "ANALYTIC_IF");
if isfield(opts,'dechirpChainMode') && ~isempty(opts.dechirpChainMode)
    s.dechirpOptions.Mode = opts.dechirpChainMode;
end
[s.targetsISAR, s.microMotion] = isar_apply_micro_motion(scene.targets, cfg);
s.scattererState = cell(s.nTargets,1);
for j = 1:s.nTargets
    s.scattererState{j} = scatterermodel.evaluateTarget(s.targetsISAR(j), s.radarState, s.pulseTimeSec);
end
s.crossRangeGeometry = [];
s.crossAxisM = cell(s.nTargets,1);
end

function stream = build_rf_stream(rf, tx, options)
plan = rf.plan;
fs = plan.fsAwgHz;
nTarget = numel(rf.targets);
nPulse = height(plan.pulses);
if isfield(rf,'rvWf') || isfield(rf,'isarScene')
    rf = expand_sequence(rf);
end
% 一行对应一个扫频分量。单链 RV 的六个分量可映射到同一记录。
if ~isfield(rf,'pulseIndex'), rf.pulseIndex = (1:nPulse).'; end
nChirps = numel(rf.pulseIndex);
if ~isfield(rf,'originSec'), rf.originSec = plan.pulses.startTimeSec(rf.pulseIndex); end
for name = ["f0Hz","f1Hz","deltaSec","widthSec","recordSec","epochSec","frozen","radarState"]
    value = rf.(name);
    if isscalar(value)
        rf.(name) = repmat(value,nChirps,1);
    elseif ~isvector(value) || numel(value) ~= nChirps
        error('hil:RfSequenceLength','%s 必须是标量或逐扫频分量向量。',name);
    else
        rf.(name) = value(:);
    end
end
amp = ones(nTarget, nPulse);
if isfield(options, 'targetAmplitude') && ~isempty(options.targetAmplitude)
    a = options.targetAmplitude;
    validateattributes(a, {'numeric'}, {'finite','2d'});
    if numel(a) == nTarget && isvector(a)
        a = repmat(a(:), 1, nPulse);
    end
    if ~isequal(size(a), [nTarget nPulse])
        error('hil:TargetAmplitude', 'targetAmplitude 必须为逐目标或逐目标逐脉冲幅度。');
    end
    amp = double(a);
end
validateattributes(rf.widthSec, {'double'}, {'real','positive','finite'});
validateattributes(rf.recordSec, {'double'}, {'real','positive','finite'});
validateattributes(rf.epochSec, {'double'}, {'real','finite'});
validateattributes(rf.deltaSec, {'double'}, {'real','finite'});
validateattributes(rf.c, {'double'}, {'scalar','positive','finite'});
if any(~isfinite([rf.f0Hz;rf.f1Hz]) | abs([rf.f0Hz;rf.f1Hz]) >= fs/2)
    error('hil:RfNyquist', '射频端点须位于 AWG 的第一奈奎斯特区。');
end
isRcs = arrayfun(@(t) isfield(t,'metadata') && isfield(t.metadata,'rcs') && ...
    isfield(t.metadata.rcs,'enabled') && t.metadata.rcs.enabled, rf.targets);
if any(~rf.frozen) && any(~[rf.targets(~isRcs).supportsFastTimeExact])
    error('hil:FastTimeModel', '所选目标不支持脉内连续状态查询。');
end
scanLength = 131072;
exactScan = strcmp(tx.normalizationMode, 'exactScan');
if any(isRcs)
    [rf.readRcs, getRcsCacheStats] = rcs_pulse_cache(options);
    if ~isfield(rf,'aspectEpochSec'), rf.aspectEpochSec = rf.epochSec; end
    % 每个连续交集内按目标扫描一次，避免长脉冲缓存淘汰后每 131072 点重算。
    scanLength = plan.chunkSamples;
end

blocks = cell(plan.numChunks, 1);
for j = 1:nChirps
    p = rf.pulseIndex(j);
    origin = rf.originSec(j) * fs;
    recordFirst = plan.pulses.offsetSamples(p);
    recordEnd = round((rf.originSec(j)+rf.recordSec(j))*fs);
    recordLast = min(plan.pulses.recordEndExclusiveSamples(p),recordEnd) - 1;
    for m = find(amp(:,p) ~= 0).'
        target = rf.targets(m);
        radarState = rf.radarState(j);
        w.rcs = [];
        w.bound = [];
        w.amplitude = amp(m,p);
        if isRcs(m)
            [w.rcs, txFirst] = rcs_request(rf, j, m, w.amplitude);
            w.amplitude = abs(w.amplitude);
            if exactScan
                % 调度只需支撑；首次合成推迟到扫描实际覆盖的块。
                support = rcs_pulse_support(w.rcs);
                w.rcs.expectedSupport = support;
            else
                [pulse, support] = rf.readRcs(w.rcs);
                % 单发峰值含时间缩放插值，重叠各发取和即为安全上界。
                w.bound = w.amplitude * double(max(abs(pulse)));
            end
            w.origin = txFirst + support.firstSample - 1;
            first = max(0, w.origin);
            last = min(plan.validSamplesAwg-1, txFirst + support.lastSample - 1);
        else
            edges = echo_edges(rf, j, target, radarState);
            % 外扩一个 AWG 点，最终门限由公共库逐点判定，含两端点。
            first = max(recordFirst, floor(origin + edges(1)*fs) - 1);
            last = min(recordLast, ceil(origin + edges(2)*fs) + 1);
            w.origin = origin;
        end
        if first > last, continue, end
        for k = floor(first/plan.chunkSamples)+1:floor(last/plan.chunkSamples)+1
            b = plan.chunks(k);
            w.first = max(first, b.offsetSamples);
            w.last = min(last, b.offsetSamples + b.lengthSamples - 1);
            w.target = m;
            w.segment = j;
            w.epochSec = rf.epochSec(j);
            w.f0Hz = rf.f0Hz(j);
            w.f1Hz = rf.f1Hz(j);
            w.echoOptions = struct('DeltaTauSec', rf.deltaSec(j), ...
                'PulseWidthSec', rf.widthSec(j), 'PropagationSpeed', rf.c, ...
                'FastTimeChunkSize', 16384, 'ScattererChunkSize', 16);
            if isempty(blocks{k})
                blocks{k} = w;
            else
                blocks{k}(end+1) = w;
            end
        end
    end
end

if isfield(options,'fixedPeakScale') && ~isempty(options.fixedPeakScale)
    scale = double(options.fixedPeakScale);
else
    scale = scan_scale(blocks,rf,tx,exactScan,scanLength,options);
end
stream = struct('plan', plan, 'peakScale', scale, 'numChunks', plan.numChunks, ...
    'getChunk', @(k) read_chunk(k, rf, blocks, tx.rfInterpSampleRateHz, scale));
if any(isRcs), stream.getRcsCacheStats = getRcsCacheStats; end
end

function scale = scan_scale(blocks,rf,tx,exactScan,scanLength,options)
%SCAN_SCALE 扫描有效窗并应用归一化余量。
% 功能说明：按配置选择精确扫描或相干上界估计。
% 输入参数：blocks 为逐块窗元胞，rf、tx、options 为标量配置结构，
%   exactScan 为逻辑标量，scanLength 为每次渲染的最大采样点数。
% 输出参数：scale 为正有限 double 标量，归一化除数。
peak = 0;
for k = 1:numel(blocks)
    if isfield(options,'scanProgressFcn') && ~isempty(options.scanProgressFcn)
        options.scanProgressFcn();
    end
    windows = sample_windows(blocks{k}, rf, tx.rfInterpSampleRateHz);
    if isempty(windows), continue, end
    first = [windows.first].';
    last = [windows.last].';
    if ~exactScan
        bound = [windows.bound].';
        % 活跃窗权重上界之和只可能在窗首增大。
        for at = unique(first).'
            peak = max(peak, sum(bound(first <= at & last >= at)));
        end
    else
        % 扫描并集内的真实 AWG 样点，重叠窗先相干叠加再取峰值。
        [first, order] = sort(first);
        ends = cummax(last(order));
        newRun = [true; first(2:end) > ends(1:end-1)+1];
        starts = first(newRun);
        stops = ends([newRun(2:end); true]);
        for r = 1:numel(starts)
            for offset = starts(r):scanLength:stops(r)
                x = render_windows(windows, offset, min(scanLength, stops(r)-offset+1), rf);
                peak = max(peak, max(abs(x)));
            end
        end
    end
end
scale = peak * tx.peakHeadroom;
if ~isfinite(scale), error('hil:NormalizationOverflow', '归一化峰值超出 double 范围。'); end
if scale == 0, scale = 1; end
if exactScan
    fprintf('RF exactScan complete: %d chunks, peak=%.6g, scale=%.6g\n',numel(blocks),peak,scale);
end
end

function rf = expand_sequence(rf)
plan = rf.plan;
pulses = plan.pulses;
composite = plan.waveformType == "composite_rf";
if ismember('segmentKind',pulses.Properties.VariableNames)
    rvRows = pulses.segmentKind == "rv";
else
    rvRows = repmat(isfield(rf,'rvWf'),height(pulses),1);
end
repeat = ones(height(pulses),1);
if ~composite, repeat(rvRows) = 6; end
p = reshape(repelem((1:height(pulses)).',repeat),[],1);
rv = rvRows(p);
n = numel(p);
epochs = plan.frames.epochSec;
if ismember('frameIndex',pulses.Properties.VariableNames)
    frame = pulses.frameIndex(p);
else
    frame = ones(n,1);
end
rf.pulseIndex = p;
rf.originSec = pulses.startTimeSec(p);
rf.epochSec = reshape(epochs(frame),[],1);
rf.f0Hz = zeros(n,1);
rf.f1Hz = zeros(n,1);
rf.deltaSec = zeros(n,1);
rf.widthSec = zeros(n,1);
rf.recordSec = zeros(n,1);
rf.frozen = false(n,1);
rf.radarState = repmat(rf.radarState,n,1);
if any(rv)
    wf = rf.rvWf;
    segment = repmat((1:6).',wf.Na*numel(epochs),1);
    rf.f0Hz(rv) = wf.fc + wf.f0_v(segment);
    rf.f1Hz(rv) = wf.fc + wf.f1_v(segment);
    rf.deltaSec(rv) = wf.delta_tau(segment);
    rf.widthSec(rv) = wf.Tr;
    rf.recordSec(rv) = wf.T;
    slowTime = reshape(repelem(wf.slowTimeSec,6),[],1);
    rf.epochSec(rv) = rf.epochSec(rv) + repmat(slowTime,numel(epochs),1);
    if composite
        % 一条记录内六个发射起点共享同一快时间原点和接收窗。
        origins = rf.originSec(rv);
        rf.originSec(rv) = reshape(repelem(origins(1:6:end),6),[],1);
    end
    carriers = num2cell(reshape(wf.fc_v(segment),[],1));
    wavelengths = num2cell(rf.c ./ reshape(wf.fc_v(segment),[],1));
    [rf.radarState(rv).carrierFrequencyHz] = carriers{:};
    [rf.radarState(rv).wavelengthM] = wavelengths{:};
end
if any(~rv)
    s = rf.isarScene;
    cfg = s.cfg;
    rf.f0Hz(~rv) = cfg.fL;
    rf.f1Hz(~rv) = cfg.fH;
    rf.deltaSec(~rv) = s.tauTxSec;
    rf.widthSec(~rv) = cfg.Tr;
    rf.recordSec(~rv) = cfg.T;
    rf.frozen(~rv) = strcmp(cfg.echoMode,'stopAndGo');
    first = cfg.startTimeSec;
    if composite, first = pulses.startTimeSec(find(~rvRows,1)); end
    rf.epochSec(~rv) = rf.epochSec(~rv) + repmat(first + s.slowTimeRelativeSec,numel(epochs),1);
end
rf.aspectEpochSec = rf.epochSec;
rf.aspectEpochSec(rv) = rf.epochSec(rv) + rf.deltaSec(rv);
end

function [req, txFirst] = rcs_request(rf, j, m, amplitude)
%RCS_REQUEST 在指定分量的物理历元建立可重放的 FEKO 合成请求。
% 功能说明：保留查表结果和运动量，重读时复用同一频响。
% 输入参数：rf 为展开的序列，j、m 为分量及目标的一基索引，amplitude 为非零相干幅度。
% 输出参数：req 为标量请求结构体，txFirst 为首个发射样点的 AWG 零基编号。
target = rf.targets(m);
cfg = target.metadata.rcs;
[gain, motion] = rcs_eval_aspect_gain(target, rf.radarState(j), rf.aspectEpochSec(j));
motion.cMps = rf.c;
fs = rf.plan.fsAwgHz;
start = (rf.originSec(j) + rf.deltaSec(j)) * fs;
% 秒数累加可能使整数样点多出几个 ulp，避免 ceil 跳过首点。
if abs(start-round(start)) <= 4*eps(max(1,abs(start))), start = round(start); end
txFirst = ceil(start);
model = cfg.intraPulseModel;
if rf.frozen(j), model = "FROZEN"; end
% 复幅度的相位作用于正频散射系数；模值留到 single 回波转为 double 后相乘。
req = struct('key',(j-1)*numel(rf.targets)+m, 'frequencyHz',cfg.dataset.frequencyHz, ...
    'gain',gain .* (amplitude/abs(amplitude)), 'motion',motion, 'offsetSamples',txFirst-start, ...
    'wave',struct('fsHz',fs,'pulseWidthSec',rf.widthSec(j), ...
        'f0Hz',rf.f0Hz(j),'f1Hz',rf.f1Hz(j)), ...
    'options',struct('IntraPulseModel',model,'TimeScaleOptions',cfg.timeScaleOptions, ...
        'ReturnSparsePulses',true,'CheckPriBounds',false));
if req.offsetSamples == 0
    % signal.LFM_wave 使用 0:dt:width-dt。保留冒号对近整数端点的容差。
    dt = 1 / fs;
    stop = rf.widthSec(j) - dt;
    k = round(stop / dt);
    excess = k * dt - stop;
    req.txCount = k + 1 - (excess > 0 && excess >= 2*eps*abs(stop));
else
    % 非整点发射时调度和实际合成共用半开区间内的样点数。
    req.txCount = ceil(rf.widthSec(j) * fs - req.offsetSamples);
end
assert(req.txCount > 0,'hil:RcsPulseWidth','脉宽内至少需要一个 AWG 发射样点。');
end

function support = rcs_pulse_support(req)
%RCS_PULSE_SUPPORT 按公共库的离散时间约定计算单发完整支撑。
% 功能说明：仅计算卷积和插值的端点，不生成时标、滤波器或回波。
% 输入参数：req - 1×1 struct，rcs_request 返回的单发请求。
% 输出参数：support - 1×1 struct，firstSample、lastSample 为有符号一基闭区间（点）。
fs = req.wave.fsHz;
df = req.frequencyHz(2) - req.frequencyHz(1);
tapCount = round(fs / df);
sourceOffset = -floor(tapCount / 2);
sourceCount = req.txCount + tapCount - 1;
c = req.motion.cMps;
v = req.motion.velocityMps;
assert(abs(v) < c,'hil:RcsVelocity','径向速度绝对值必须小于传播速度。');
delay = (2 * req.motion.rangeM / (c - v)) * fs;
frozen = strcmpi(req.options.IntraPulseModel,'FROZEN');
if v == 0 && ~frozen
    % 静止 TIME_SCALE 的分数时延已在频域施加，无插值尾迹。
    support.firstSample = 1 + round(delay) + sourceOffset;
    support.lastSample = support.firstSample + sourceCount - 1;
else
    scale = (c - v) / (c + v);
    if frozen, scale = 1; end
    opts = req.options.TimeScaleOptions;
    half = 32;
    if isfield(opts,'HalfWidth')
        validateattributes(opts.HalfWidth,{'numeric'},{'scalar','real','positive','integer','<',flintmax});
        half = double(opts.HalfWidth);
    end
    % 与 signal.time_scale_fractional_delay 的零基端点保持相同的运算次序。
    support.firstSample = ceil(delay + (sourceOffset - half) / scale) + 1;
    support.lastSample = floor(delay + (sourceOffset + sourceCount - 1 + half) / scale) + 1;
end
end

function capacityBytes = rcs_cache_capacity(options)
%RCS_CACHE_CAPACITY 确定单个 RCS 流的样点缓存预算。
% 功能说明：依次使用显式配置、有效环境变量和宿主可用物理内存。
% 输入参数：options - 1×1 struct，rcsCacheCapacityBytes 可选，单位为字节。
% 输出参数：capacityBytes - 1×1 double，正有限缓存容量（字节）。
if isfield(options,'rcsCacheCapacityBytes')
    validateattributes(options.rcsCacheCapacityBytes,{'numeric'}, ...
        {'real','scalar','finite','positive'},mfilename,'options.rcsCacheCapacityBytes');
    capacityBytes = double(options.rcsCacheCapacityBytes);
    return
end
capacityBytes = str2double(getenv('HIL_RCS_CACHE_MIB')) * 2^20;
if isreal(capacityBytes) && isfinite(capacityBytes) && capacityBytes > 0
    return
end
capacityBytes = 512 * 2^20;
if ispc
    try
        [~,systemView] = memory();
        availableBytes = double(systemView.PhysicalMemory.Available);
        validateattributes(availableBytes,{'double'},{'real','scalar','finite','nonnegative'});
        autoMiB = floor(0.15 * availableBytes / 2^20);
        capacityBytes = min(12*1024, max(512, autoMiB)) * 2^20;
    catch
        % 内存查询不可用时保留 512 MiB 的默认容量。
    end
end
end

function [read, getStats] = rcs_pulse_cache(options)
%RCS_PULSE_CACHE 创建流私有的稀疏脉冲读取器。
% 功能说明：按字节预算和条目数进行 FIFO 淘汰，单发超限时仅保留该发。
% 输入参数：options - 1×1 struct，缓存容量设置见 rcs_cache_capacity。
% 输出参数：read(req) 返回实射频样点及公共算子的有符号支撑，淘汰后按原请求重建。
%           getStats() 返回命中、未命中次数和样点缓存占用、上限（字节）。
keys = [];
entries = {};
sampleCount = 0;
capacityBytes = rcs_cache_capacity(options);
maxEntries = max(256, floor(capacityBytes / 2^20));
hits = 0;
misses = 0;
read = @get_pulse;
getStats = @get_stats;

    function stats = get_stats()
        %GET_STATS 返回本流的累计读取统计，不暴露缓存内容。
        % 功能说明：读取命中次数和 single 样点占用量。
        % 输入参数：无。
        % 输出参数：stats - 1×1 struct，hits、misses 为次数，bytes、capacityBytes 为字节数。
        stats = struct('hits',hits,'misses',misses,'bytes',4*sampleCount,'capacityBytes',capacityBytes);
    end

    function [pulse, info] = get_pulse(req)
        %GET_PULSE 读取请求对应的完整 single 列向量及一基支撑信息。
        hit = find(keys == req.key,1);
        if ~isempty(hit)
            hits = hits + 1;
            pulse = entries{hit}.pulse;
            info = entries{hit}.info;
            return
        end
        wave = req.wave;
        if req.offsetSamples ~= 0
            % 非整点发射时刻：在实际 AWG 网格上采样同一条局部 LFM。
            t = ((0:req.txCount-1).' + req.offsetSamples) ./ wave.fsHz;
            slope = (wave.f1Hz-wave.f0Hz)/wave.pulseWidthSec;
            wave.txPulse = cos(2*pi .* (wave.f0Hz.*t + 0.5*slope.*t.^2));
        end
        [echo, info] = radar.echo_generate_rcs_lfm(req.frequencyHz, req.gain, ...
            req.motion, wave, req.options);
        if isfield(req,'expectedSupport')
            assert(info.firstSample == req.expectedSupport.firstSample && ...
                info.lastSample == req.expectedSupport.lastSample, ...
                'hil:RcsSupportMismatch','解析支撑与公共库返回的回波首末样点不一致。');
        end
        misses = misses + 1;
        pulse = echo.pulses{1};
        while ~isempty(keys) && (numel(keys) >= maxEntries || 4*(sampleCount + numel(pulse)) > capacityBytes)
            sampleCount = sampleCount - numel(entries{1}.pulse);
            keys(1) = [];
            entries(1) = [];
        end
        keys(end+1) = req.key;
        entries{end+1} = struct('pulse',pulse,'info',info);
        sampleCount = sampleCount + numel(pulse);
    end
end

function edges = echo_edges(rf, j, target, radarState)
% 对低速目标，t - 2R(t)/c 严格递增。用接收时刻更新包络两端，
% 避免以脉首距离截断靠近/远离目标的首尾。查询限制在记录窗内。
query = 0;
for iter = 1:8
    state = scatterermodel.evaluateTarget(target, radarState, rf.epochSec(j)+query);
    range = [min(state.rangeM(:,1)), max(state.rangeM(:,end))];
    edges = rf.deltaSec(j) + 2*range/rf.c + [0 rf.widthSec(j)];
    next = min(rf.recordSec(j), max(0, edges));
    if rf.frozen(j) || max(abs(next-query))*rf.plan.fsAwgHz < 0.25, return, end
    query = next;
end
% 极端情况下保留整段记录，由算子的逐散射点门控确定支持区间。
edges = [0 rf.recordSec(j)];
end

function windows = sample_windows(windows, rf, interpRateHz)
fs = rf.plan.fsAwgHz;
for j = 1:numel(windows)
    w = windows(j);
    if ~isempty(w.rcs), continue, end
    t0 = (w.first-w.origin)/fs;
    t1 = (w.last-w.origin)/fs;
    if rf.frozen(w.segment)
        t = 0;
    else
        % 含交集首末样点，短窗也保留足够的三次插值节点。
        n = min(w.last-w.first+1, max(4, ceil((t1-t0)*interpRateHz)+1));
        t = linspace(t0, t1, n);
    end
    state = scatterermodel.evaluateTarget(rf.targets(w.target), rf.radarState(w.segment), w.epochSec+t);
    weight = state.alpha .* w.amplitude;
    % 线性插值复权重向量的 1-范数由两端较大者界定。
    windows(j).bound = max(sum(abs(weight), 1));
    if all(weight == weight(:,1), 'all'), weight = weight(:,1); end
    windows(j).weight = weight;
    windows(j).rangeM = state.rangeM;
    windows(j).timeSec = t;
end
end

function [x,offset,len] = read_chunk(k, rf, blocks, interpRateHz, scale)
plan = rf.plan;
validateattributes(k, {'numeric'}, {'scalar','integer','positive','<=',plan.numChunks});
offset = plan.chunks(k).offsetSamples;
len = plan.chunks(k).lengthSamples;
if isempty(blocks{k})
    x = zeros(len,1);
    return
end
windows = sample_windows(blocks{k}, rf, interpRateHz);
x = render_windows(windows, offset, len, rf) ./ scale;
end

function x = render_windows(windows, offset, len, rf)
fs = rf.plan.fsAwgHz;
x = zeros(len, 1);
for j = 1:numel(windows)
    w = windows(j);
    if ~isempty(w.bound) && w.bound == 0, continue, end
    a = max(offset, w.first);
    b = min(offset+len-1, w.last);
    if a > b, continue, end
    if ~isempty(w.rcs)
        pulse = rf.readRcs(w.rcs);
        for start = a:131072:b
            stop = min(start+131071,b);
            ii = (start-offset+1):(stop-offset+1);
            x(ii) = x(ii) + w.amplitude .* double(pulse(start-w.origin+1:stop-w.origin+1));
        end
        continue
    end
    for start = a:131072:b
        samples = start:min(start+131071, b);
        fastTime = (samples-w.origin)/fs;
        % 几何节点已在绝对时刻求值。回调的查询轴统一使用脉内秒数。
        echo = radar.echo_generate_stateFcn_lfm(@(t,s) sample_state(w,t,s), ...
            size(w.rangeM,1), fastTime, 0, w.f0Hz, w.f1Hz, w.echoOptions);
        ii = samples-offset+1;
        x(ii) = x(ii) + real(echo(:));
    end
end
end

function [rangeM, weight] = sample_state(w, t, idx)
if isscalar(w.timeSec)
    rangeM = repmat(w.rangeM(idx,1), 1, numel(t));
else
    rangeM = interp1(w.timeSec, w.rangeM(idx,:).', t(:), 'spline').';
end
if size(w.weight,2) == 1
    weight = repmat(w.weight(idx,1), 1, numel(t));
else
    weight = interp1(w.timeSec, w.weight(idx,:).', t(:), 'linear').';
end
end
