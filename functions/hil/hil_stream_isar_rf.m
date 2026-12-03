function stream = hil_stream_isar_rf(scene, hilCfg, options)
%HIL_STREAM_ISAR_RF 构造宽带 ISAR 实射频回波的内存分块流。
%
% 功能说明：
%   按各散射体的回波包络定位有效窗，只在当前块交集内查询低速率
%   状态节点。斜距采用三次样条，复权重线性插值。stopAndGo 使用脉首
%   状态。逐点的双程时延、闭区间脉宽门和 LFM 相位由公共库计算。
%   exactScan 扫描各有效窗的并集，marginEstimate 使用相干幅度上界。
%
% 输入参数：
%   scene   - 1×1 struct，rv_isar_build_scene 返回的通用场景。
%   hilCfg  - 1×1 struct，hil_default_config 返回的 HIL 配置。
%   options - 可选 1×1 struct。priorMotion 为距离 (m)、径向速度 (m/s)
%             先验，默认 []。sceneOptions 透传给 isarpath_build_scene，
%             默认空结构。targetAmplitude 为目标数×Na 或目标数×1 的
%             相干幅度（无量纲），默认全 1。
%
% 输出参数：
%   stream - 1×1 struct，含 plan、isarScene、peakScale、numChunks。
%            [x,offset,len] = stream.getChunk(k)，k 从 1 起，x 为 len×1
%            归一化实数 double，offset 为 64 GSa/s 域零基偏移（点）。
%            零观测转角场景仍有物理回波，此时横向米制坐标为空。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
% RV 入口传入已展开的六段波形，复用本文件的稀疏调度和公共库算子。
if isfield(scene, 'lfmSequence')
    stream = build_rf_stream(scene.lfmSequence, hilCfg.tx, options);
    return
end
hilCfg.tx.waveformType = "isar_rf";
plan = hil_plan_waveforms(scene, hilCfg);
if ~isfield(options, 'priorMotion'), options.priorMotion = []; end
if ~isfield(options, 'sceneOptions'), options.sceneOptions = struct(); end
try
    isarScene = isarpath_build_scene(scene, options.priorMotion, options.sceneOptions);
catch err
    if ~strcmp(err.identifier, 'RadarProject:ISARMotion:UnobservableAspect'), rethrow(err), end
    isarScene = acquisition_without_cross_range(scene, options);
end
cfg = isarScene.cfg;
mustBeMember(cfg.echoMode, ["fastTimeExact","stopAndGo"]);
rf = struct('plan', plan, 'targets', isarScene.targetsISAR, 'radarState', isarScene.radarState, ...
    'f0Hz', cfg.fL, 'f1Hz', cfg.fH, 'deltaSec', isarScene.tauTxSec, ...
    'widthSec', cfg.Tr, 'recordSec', cfg.T, 'epochSec', isarScene.pulseTimeSec, ...
    'c', cfg.propagationSpeed, 'frozen', strcmp(cfg.echoMode, 'stopAndGo'));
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
validateattributes(rf.widthSec, {'double'}, {'scalar','positive','finite'});
validateattributes(rf.c, {'double'}, {'scalar','positive','finite'});
if any(abs([rf.f0Hz rf.f1Hz]) >= fs/2)
    error('hil:RfNyquist', '射频端点须位于 AWG 的第一奈奎斯特区。');
end
if ~rf.frozen && any(~[rf.targets.supportsFastTimeExact])
    error('hil:FastTimeModel', '所选目标不支持脉内连续状态查询。');
end

blocks = cell(plan.numChunks, 1);
for p = 1:nPulse
    origin = plan.pulses.startTimeSec(p) * fs;
    recordFirst = plan.pulses.offsetSamples(p);
    recordLast = plan.pulses.recordEndExclusiveSamples(p) - 1;
    for j = 1:numel(rf.deltaSec)
        for m = find(amp(:,p) ~= 0).'
            target = rf.targets(m);
            radarState = rf.radarState(j);
            edges = echo_edges(rf, p, j, target, radarState);
            % 外扩一个 AWG 点，最终门限由公共库逐点判定，含两端点。
            first = max(recordFirst, floor(origin + edges(1)*fs) - 1);
            last = min(recordLast, ceil(origin + edges(2)*fs) + 1);
            if first > last, continue, end
            for k = floor(first/plan.chunkSamples)+1:floor(last/plan.chunkSamples)+1
                b = plan.chunks(k);
                w.first = max(first, b.offsetSamples);
                w.last = min(last, b.offsetSamples + b.lengthSamples - 1);
                w.origin = origin;
                w.target = m;
                w.segment = j;
                w.epochSec = rf.epochSec(p);
                w.amplitude = amp(m,p);
                w.f0Hz = rf.f0Hz(j);
                w.f1Hz = rf.f1Hz(j);
                w.echoOptions = struct('DeltaTauSec', rf.deltaSec(j), ...
                    'PulseWidthSec', rf.widthSec, 'PropagationSpeed', rf.c, ...
                    'FastTimeChunkSize', 16384, 'ScattererChunkSize', 16);
                if isempty(blocks{k})
                    blocks{k} = w;
                else
                    blocks{k}(end+1) = w;
                end
            end
        end
    end
end

peak = 0;
for k = 1:numel(blocks)
    windows = sample_windows(blocks{k}, rf, tx.rfInterpSampleRateHz);
    if isempty(windows), continue, end
    first = [windows.first].';
    last = [windows.last].';
    if strcmp(tx.normalizationMode, 'marginEstimate')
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
            for offset = starts(r):131072:stops(r)
                x = render_windows(windows, offset, min(131072, stops(r)-offset+1), fs);
                peak = max(peak, max(abs(x)));
            end
        end
    end
end
scale = peak * tx.peakHeadroom;
if ~isfinite(scale), error('hil:NormalizationOverflow', '归一化峰值超出 double 范围。'); end
if scale == 0, scale = 1; end
stream = struct('plan', plan, 'peakScale', scale, 'numChunks', plan.numChunks, ...
    'getChunk', @(k) read_chunk(k, rf, blocks, tx.rfInterpSampleRateHz, scale));
end

function edges = echo_edges(rf, p, j, target, radarState)
% 对低速目标，t - 2R(t)/c 严格递增。用接收时刻更新包络两端，
% 避免以脉首距离截断靠近/远离目标的首尾。查询限制在记录窗内。
query = 0;
for iter = 1:8
    state = scatterermodel.evaluateTarget(target, radarState, rf.epochSec(p)+query);
    range = [min(state.rangeM(:,1)), max(state.rangeM(:,end))];
    edges = rf.deltaSec(j) + 2*range/rf.c + [0 rf.widthSec];
    next = min(rf.recordSec, max(0, edges));
    if rf.frozen || max(abs(next-query))*rf.plan.fsAwgHz < 0.25, return, end
    query = next;
end
% 极端情况下保留整段记录，由算子的逐散射点门控确定支持区间。
edges = [0 rf.recordSec];
end

function windows = sample_windows(windows, rf, interpRateHz)
fs = rf.plan.fsAwgHz;
for j = 1:numel(windows)
    w = windows(j);
    t0 = (w.first-w.origin)/fs;
    t1 = (w.last-w.origin)/fs;
    if rf.frozen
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
x = render_windows(windows, offset, len, plan.fsAwgHz) ./ scale;
end

function x = render_windows(windows, offset, len, fs)
x = zeros(len, 1);
for j = 1:numel(windows)
    w = windows(j);
    if w.bound == 0, continue, end
    a = max(offset, w.first);
    b = min(offset+len-1, w.last);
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
