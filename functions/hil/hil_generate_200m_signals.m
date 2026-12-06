function sig200 = hil_generate_200m_signals(scene, hilCfg, options)
%HIL_GENERATE_200M_SIGNALS 生成同源 200 MSa/s 基带、拍频和链路参考结果。
%
% 功能说明：
%   从完整 RV/ISAR 链路提取复信号，每个脉冲的实部从其 PRI 首点起
%   排列，记录结束至下个 PRI 的空闲区填零。全部输出保存在内存中。
%
% 输入参数：
%   scene   - 1×1 struct，rv_isar_build_scene 返回的通用场景。
%   hilCfg  - 1×1 struct，hil_default_config 返回的 HIL 配置。
%   options - 可选 1×1 struct。which 取 "rv"、"isar"、"both"、"composite"，默认按
%             tx.waveformType 选链。priorMotion 为 ISAR 距速先验，默认
%             []（场景真值）。includeStream 为逻辑标量，默认 false；
%             true 时同时构造 hil_stream_resample_to_awg 句柄。
%             applySharedLo（默认 false）让原单链参考使用发射入口的共享本振配置。
%
% 输出参数：
%   sig200 - 1×1 struct，按所选链含 rv 和/或 isar 字段。rv.complexSignal
%            为 Na×N 复基带，isar.complexBeatTotal 为 Na×NBeat 复拍频。
%            各链含对应的 rvResult 或 isarResult、fsHz (Hz)、realSignal
%            （Na·round(Ta·fsHz)×1 实数 double）和可选的 stream。
%            composite.realSignal 是含间隙的连续实数列向量。frames 为逐帧
%            结构数组，含 epochSec、truth、isarTruth 及所选链路的参考结果。
%            无可观测转角时 isarResult 保留回波与拍频，post.valid 为 false。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
hilCfg = hil_default_config(hilCfg);
which = extractBefore(string(hilCfg.tx.waveformType), "_");
if isfield(options, 'which') && ~isempty(options.which), which = string(options.which); end
mustBeTextScalar(which);
mustBeMember(which, ["rv","isar","both","composite"]);
if ~isfield(options, 'priorMotion'), options.priorMotion = []; end
if ~isfield(options, 'includeStream'), options.includeStream = false; end
validateattributes(options.includeStream, {'logical'}, {'scalar'});
fs = hilCfg.tx.fsBasebandHz;
sig200 = struct();
if which == "composite" || ~isequal(hilCfg.tx.frameEpochsSec,0)
    chains = which;
    if which == "both", chains = ["rv","isar"]; end
    for chain = chains
        sig200.(chain) = generate_frames(scene,hilCfg,options,chain);
    end
    return
end
if which == "rv" || which == "both"
    check_rate(scene.cfgRV.fs, fs);
    rv = rvpath_run(scene);
    entry = pack_pris(rv.echoBaseband, scene.cfgRV, fs);
    entry.complexSignal = rv.echoBaseband;
    entry.rvResult = rv;
    if options.includeStream
        entry.stream = resampled_stream(entry.realSignal, scene, hilCfg, "rv_bb_200m");
    end
    sig200.rv = entry;
end
if which == "isar" || which == "both"
    check_rate(scene.cfgISAR.fs_scope, fs);
    if isfield(options,'applySharedLo') && options.applySharedLo && hilCfg.rx.loMode == "shared_lo"
        scene = shared_lo(scene,hilCfg.rx,options.priorMotion);
    end
    isar = isar_reference(scene,hilCfg,options.priorMotion);
    check_rate(isar.beat.sampleRateHz, fs);
    entry = pack_pris(isar.beat.total, scene.cfgISAR, fs);
    entry.complexBeatTotal = isar.beat.total;
    entry.isarResult = isar;
    if options.includeStream
        entry.stream = resampled_stream(entry.realSignal, scene, hilCfg, "isar_if_200m");
    end
    sig200.isar = entry;
end
end

function entry = generate_frames(scene,cfg,opts,chain)
composite = chain == "composite";
hasRv = composite || chain == "rv";
hasIsar = composite || chain == "isar";
if composite
    cfg.tx.waveformType = "composite_200m";
elseif hasRv
    cfg.tx.waveformType = "rv_bb_200m";
else
    cfg.tx.waveformType = "isar_if_200m";
end
[plan,source] = hil_plan_waveforms(scene,cfg);
fs = plan.fsBasebandHz;
if hasRv, check_rate(scene.cfgRV.fs,fs); end
if hasIsar, check_rate(scene.cfgISAR.fs_scope,fs); end
signal = zeros(plan.inputSamplesBaseband,1);
epochs = plan.frames.epochSec;
for k = 1:numel(epochs)
    epoch = epochs(k);
    one = struct('frameIndex',k,'epochSec',epoch);
    if hasRv
        rvScene = source.atEpoch("rv",epoch);
        one.truth = rvScene.truth;
        one.rvResult = rvpath_run(rvScene);
        write_records(one.rvResult.echoBaseband,"rv",k);
    end
    if hasIsar
        segmentStart = plan.rvDurationSec + composite*cfg.tx.rvIsarGapSec;
        isarEpoch = epoch + segmentStart;
        if ~composite, isarEpoch = epoch + scene.cfgISAR.startTimeSec; end
        input = source.atEpoch("isar",isarEpoch);
        one.isarTruth = input.truth;
        if ~hasRv, one.truth = one.isarTruth; end
        if cfg.rx.loMode == "shared_lo"
            input = shared_lo(input,cfg.rx,opts.priorMotion);
        end
        result = isar_reference(input,cfg,opts.priorMotion);
        result.cfg.bodyRotationMode = scene.cfgISAR.bodyRotationMode;
        result.cfg.omegaBody_B = scene.cfgISAR.omegaBody_B;
        result.scene.cfg = result.cfg;
        result.scene.targetsISAR = source.targets;
        result.targetsISAR = source.targets;
        result.motion = source.motion;
        result.scene.microMotion = source.motion;
        result.post.microMotion = source.motion;
        one.isarResult = result;
        check_rate(result.beat.sampleRateHz,fs);
        write_records(result.beat.total,"isar",k);
    end
    if k == 1, frames = repmat(one,numel(epochs),1); end
    frames(k) = one;
end
entry = struct('fsHz',fs,'frames',frames,'realSignal',signal);
if ~composite && hasRv
    entry.rvResult = vertcat(frames.rvResult);
    entry.complexSignal = vertcat(entry.rvResult.echoBaseband);
elseif ~composite
    entry.isarResult = vertcat(frames.isarResult);
    beats = vertcat(entry.isarResult.beat);
    entry.complexBeatTotal = vertcat(beats.total);
end
if opts.includeStream, entry.stream = hil_stream_resample_to_awg(signal,plan,cfg); end

    function write_records(matrix,kind,frameIndex)
        % 从同一脉冲表投影到 200 MSa/s；一条 RV 参考记录已包含六段扫频。
        pulses = plan.pulses;
        rows = (1:height(pulses)).';
        if ismember('frameIndex',pulses.Properties.VariableNames)
            rows = rows(pulses.frameIndex == frameIndex & pulses.segmentKind == kind);
        end
        if composite && kind == "rv", rows = rows(1:6:end); end
        assert(numel(rows)==size(matrix,1),'hil:ReferenceDimensions','参考信号与规划的记录数不一致。');
        starts = round(pulses.offsetSamples(rows)/plan.ratio);
        stops = min(numel(signal),round(pulses.priEndExclusiveSamples(rows)/plan.ratio));
        for p = 1:numel(rows)
            count = min(size(matrix,2),stops(p)-starts(p));
            signal(starts(p)+(1:count)) = real(matrix(p,1:count));
        end
    end
end

function scene = shared_lo(scene,rx,prior)
range = scene.truth.R0;
if ~isempty(prior), range = prior.rangeM(:); end
tau = 2*range/scene.cfgISAR.propagationSpeed;
start = rx.sharedLoStartSec;
if isempty(start)
    bias = rx.sharedBeatOffsetHz;
    if isempty(bias), bias = scene.cfgISAR.frequencyBiasHz(1); end
    validateattributes(bias,{'numeric'},{'scalar','finite','real'});
    start = tau(1)-bias/scene.cfgISAR.kr;
end
validateattributes(start,{'numeric'},{'scalar','finite','real'});
offsets = scene.cfgISAR.kr*(tau-start);
if any(abs(offsets) >= scene.cfgISAR.fs_scope/2)
    error('hil:BeatOutsideNyquist','共享本振的有效拍频超出 200 MSa/s 可采带宽。');
end
scene.cfgISAR.frequencyBiasHz = offsets;
scene.cfgISAR.frequencyBiasPatternHz = offsets.';
scene.cfgISAR.timeBiasSec = tau-start;
end

function isar = isar_reference(scene,cfg,prior)
try
    isar = isarpath_run(scene,prior);
catch err
    if ~strcmp(err.identifier,'RadarProject:ISARMotion:UnobservableAspect'), rethrow(err), end
    % 静止标定物仍有回波和拍频，可直接使用采集场景。
    cfg.tx.frameEpochsSec = 0;
    cfg.tx.normalizationMode = "marginEstimate";
    rf = hil_stream_isar_rf(scene,cfg,struct('priorMotion',prior,'sceneOnly',true));
    s = rf.isarScene;
    [echo,echoInfo] = isarpath_generate_echo(s);
    [beat,beatInfo] = isarpath_dechirp(echo,s);
    post = struct('valid',false(s.nTargets,1),'image',{cell(s.nTargets,1)});
    isar = struct('scene',s,'cfg',s.cfg,'sharedParameters',s.sharedParameters, ...
        'targetsISAR',s.targetsISAR,'motion',s.microMotion, ...
        'crossRangeGeometry',[],'scattererState',{s.scattererState}, ...
        'echo',echo,'echoInfo',echoInfo,'beat',beat,'beatInfo',beatInfo,'post',post);
end
end

function check_rate(actual, expected)
if ~isequal(actual, expected)
    error('hil:ReferenceSampleRate', '所选链输出须为 %.12g Hz，实际为 %.12g Hz。', expected, actual);
end
end

function entry = pack_pris(signal, timing, fs)
pri = round(timing.Ta*fs);
record = round(timing.T*fs);
% resample 按 ceil 取整。保留实际返回的尾点，只在与下一 PRI 重合时裁切。
if size(signal,1) ~= timing.Na || abs(size(signal,2)-record) > 1 || pri < 1
    error('hil:ReferenceDimensions', '参考信号维度与脉冲数或记录时长不一致。');
end
count = min(pri, size(signal,2));
frame = zeros(pri, timing.Na);
frame(1:count,:) = real(signal(:,1:count)).';
entry = struct('fsHz', fs, 'realSignal', frame(:));
end

function stream = resampled_stream(x, scene, cfg, kind)
cfg.tx.waveformType = kind;
plan = hil_plan_waveforms(scene, cfg);
stream = hil_stream_resample_to_awg(x, plan, cfg);
end
