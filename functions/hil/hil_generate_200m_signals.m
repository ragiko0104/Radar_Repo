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
%   options - 可选 1×1 struct。which 取 "rv"、"isar"、"both"，默认按
%             tx.waveformType 选链。priorMotion 为 ISAR 距速先验，默认
%             []（场景真值）。includeStream 为逻辑标量，默认 false；
%             true 时同时构造 hil_stream_resample_to_awg 句柄。
%
% 输出参数：
%   sig200 - 1×1 struct，按所选链含 rv 和/或 isar 字段。rv.complexSignal
%            为 Na×N 复基带，isar.complexBeatTotal 为 Na×NBeat 复拍频。
%            各链含对应的 rvResult 或 isarResult、fsHz (Hz)、realSignal
%            （Na·round(Ta·fsHz)×1 实数 double）和可选的 stream。
%            无可观测转角时 isarResult 保留回波与拍频，post.valid 为 false。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
hilCfg = hil_default_config(hilCfg);
which = extractBefore(string(hilCfg.tx.waveformType), "_");
if isfield(options, 'which') && ~isempty(options.which), which = string(options.which); end
mustBeTextScalar(which);
mustBeMember(which, ["rv","isar","both"]);
if ~isfield(options, 'priorMotion'), options.priorMotion = []; end
if ~isfield(options, 'includeStream'), options.includeStream = false; end
validateattributes(options.includeStream, {'logical'}, {'scalar'});
fs = hilCfg.tx.fsBasebandHz;
sig200 = struct();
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
    try
        isar = isarpath_run(scene, options.priorMotion);
    catch err
        if ~strcmp(err.identifier, 'RadarProject:ISARMotion:UnobservableAspect'), rethrow(err), end
        % 空间横向轴退化，仍通过同一回波和去斜算子返回采集参考。
        rfCfg = hilCfg;
        rfCfg.tx.normalizationMode = "marginEstimate";
        rf = hil_stream_isar_rf(scene, rfCfg, struct('priorMotion', options.priorMotion));
        s = rf.isarScene;
        [echo,echoInfo] = isarpath_generate_echo(s);
        [beat,beatInfo] = isarpath_dechirp(echo, s);
        post = struct('valid', false(s.nTargets,1), 'image', {cell(s.nTargets,1)});
        isar = struct('scene', s, 'cfg', s.cfg, 'sharedParameters', s.sharedParameters, ...
            'targetsISAR', s.targetsISAR, 'motion', s.microMotion, ...
            'crossRangeGeometry', [], 'scattererState', {s.scattererState}, ...
            'echo', echo, 'echoInfo', echoInfo, 'beat', beat, 'beatInfo', beatInfo, 'post', post);
    end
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
