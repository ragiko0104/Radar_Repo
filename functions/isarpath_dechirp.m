function [isarBeat, isarBeatInfo] = isarpath_dechirp(isarEcho, isarScene, options)
%ISARPATH_DECHIRP 生成逐目标局部 LFM 本振并完成去斜、滤波与降采样，获得窄带拍频。
%
% 功能说明：
%   1. 同带宽固定本振沿用 radar.lfm_local_reference_beat。异带宽或移动本振
%      在同一快时间轴解析求值，用 radar.build_local_reference_dechirp 去斜；
%   2. 默认按 ANALYTIC_IF 模式完成镜像频率剔除、抗混叠低通滤波、交叠串扰隔离、
%      去直流及降采样至示波器/FPGA 侧采样率 fs_scope；
%   3. 校验输出的逐目标拍频维度与采样率一致性。
%
% 输入参数：
%   isarEcho  - 1×1 struct，由 isarpath_generate_echo 产出的高采样率回波
%               （要求包含 .perTarget(1..N).total，每项为 Na×NHigh complex）
%   isarScene - 1×1 struct，由 isarpath_build_scene 产出的 ISAR 场景结构体
%               （使用 cfg/fastTimeSec/referenceStartTimeSec/tauRefSec/fsScopeHz/dechirpOptions）
%   options   - (可选) 1×1 struct，用于覆盖 isarScene.dechirpOptions 中的字段
%               （如 Mode、RemoveMirrorFrequency、RemoveSamplingAlias、
%               RemoveTimeOverlapCrosstalk、RemoveDc 等）
%
% 输出参数：
%   isarBeat     - 1×1 struct，低采样率窄带拍频回波容器：
%     .total         Na×NBeat complex double，场景叠加拍频信号
%     .perTarget     N×1 struct，逐目标独立拍频（每项 .signal 为 Na×NBeat complex）
%     .sampleRateHz  1×1 double，输出采样率，应等于 fs_scope
%   isarBeatInfo - 1×1 struct，去斜与降采样元信息，loStartSecPerPulse
%                  为 Na×N 生效的本振起点 (s，含 tauRefSec)。

cfgISAR = isarScene.cfg;
nTarget = isarScene.nTargets;
Na_ISAR = cfgISAR.Na;

isarTargetEcho = {isarEcho.perTarget.total};

beatRequest = struct( ...
    'fastTimeSec',           isarScene.fastTimeSec, ...
    'referenceStartTimeSec', isarScene.referenceStartTimeSec, ...
    'f0Hz',                  cfgISAR.fL, ...
    'f1Hz',                  cfgISAR.fH, ...
    'pulseWidthSec',         cfgISAR.Tr, ...
    'referenceDelaySec',     isarScene.tauRefSec, ...
    'outputSampleRateHz',    isarScene.fsScopeHz);

beatOptions = isarScene.dechirpOptions;
if nargin >= 3 && ~isempty(options)
    if ~(isstruct(options) && isscalar(options))
        error('RV_ISAR_Path:InvalidDechirpOptions', 'options 必须是 1×1 结构体。');
    end
    overrideNames = fieldnames(options);
    for k = 1:numel(overrideNames)
        beatOptions.(overrideNames{k}) = options.(overrideNames{k});
    end
end

usePulseLo = isfield(isarScene,'sharedParameters') && isfield(isarScene.sharedParameters,'loTrackingMode') && ...
    isarScene.sharedParameters.loTrackingMode ~= "FIXED_FIRST_PULSE";
% 异带宽固定本振也按实际起点解析求值，避免半个高采样周期引入拍频偏移。
lo = cfgISAR;
if isfield(cfgISAR,'lo') && ~isempty(cfgISAR.lo)
    waveform = isarpath_resolve_waveform(cfgISAR);
    if waveform.isPartialBand
        usePulseLo = true;
        lo = waveform.lo;
    end
end
if usePulseLo
    starts = [isarScene.priors.loStartSecPerPulse] + isarScene.tauRefSec;
    [isarBeat, isarBeatInfo] = moving_beat(isarEcho.perTarget, isarScene, starts, beatOptions, lo);
elseif isfield(isarEcho.perTarget,'isRcsDeferred') && any([isarEcho.perTarget.isRcsDeferred])
    [isarBeat, isarBeatInfo] = dechirp_mixed(isarEcho.perTarget, isarScene, beatRequest, beatOptions);
else
    [isarBeat, isarBeatInfo] = radar.lfm_local_reference_beat( ...
        isarTargetEcho, beatRequest, beatOptions);
end
if ~usePulseLo
    if isfield(isarBeatInfo,'quantizedReferenceStartTimeSec')
        starts = isarBeatInfo.quantizedReferenceStartTimeSec;
    else
        fs = isarScene.fsHighHz;
        starts = (round(isarScene.referenceStartTimeSec * fs) + round(isarScene.tauRefSec * fs)) / fs;
    end
    starts = repmat(starts(:).', Na_ISAR, 1);
end
isarBeatInfo.loStartSecPerPulse = starts;

if ~isfield(isarBeat, 'perTarget') || numel(isarBeat.perTarget) ~= nTarget
    error('RadarProject:ISARPerTargetBeatMissing', ...
        '逐目标 ISAR 后处理要求 isarBeat.perTarget 与 targets 数量一致。');
end
for targetIndex = 1:nTarget
    if ~isfield(isarBeat.perTarget(targetIndex), 'signal') || ...
            size(isarBeat.perTarget(targetIndex).signal, 1) ~= Na_ISAR
        error('RadarProject:ISARBeatPulseCountMismatch', ...
            '目标 %d 的逐目标拍频脉冲数与 cfg.Na=%d 不一致。', targetIndex, Na_ISAR);
    end
end
if abs(isarBeat.sampleRateHz - isarScene.fsScopeHz) > ...
        max(1, eps(isarScene.fsScopeHz) * max(1, isarScene.fsScopeHz))
    error('RadarProject:ISARBeatSampleRateMismatch', ...
        '拍频采样率 %.12g Hz 与配置的 fs_scope %.12g Hz 不一致。', ...
        isarBeat.sampleRateHz, isarScene.fsScopeHz);
end
end

function [beat, info] = moving_beat(entries, scene, starts, opts, lo)
%MOVING_BEAT 在共同采样时轴上对每发本振单独求相位，再调用公共库算子。
cfg = scene.cfg;
n = scene.nTargets;
fs = scene.fsHighHz;
t = scene.fastTimeSec;
assert(isequal(size(starts),[cfg.Na,n]) && all(isfinite(starts) & ...
    starts >= 0 & starts + lo.Tr <= cfg.T,'all'), ...
    'RadarProject:ISARReferenceOutsideRecord','逐脉冲本振起点数目或边界错误。');
[up, down] = rat(scene.fsScopeHz/fs,1e-12);
nOut = ceil(numel(t)*up/down);
beat = struct('total',complex(zeros(cfg.Na,nOut)), ...
    'perTarget',repmat(struct('signal',[]),n,1),'sampleRateHz',scene.fsScopeHz, ...
    'fastTimeSec',(0:nOut-1)/scene.fsScopeHz);
info = struct('targetCount',n,'pulseCount',cfg.Na,'inputFastTimeCount',numel(t), ...
    'outputFastTimeCount',nOut,'inputSampleRateHz',fs,'outputSampleRateHz',scene.fsScopeHz, ...
    'resampleP',up,'resampleQ',down,'mode',upper(string(opts.Mode)),'highRateBeatRetained',false);
assert(any(info.mode == ["REAL_RF","ANALYTIC_IF"]), '不支持的去斜模式。');
info.perTarget = cell(n,1);
for k = 1:n
    if isfield(entries,'isRcsDeferred') && entries(k).isRcsDeferred
        pulseScene = scene;
        pulseScene.cfg.echoMode = entries(k).echoMode;
        [rows,info.perTarget{k}] = rcs_generate_isar_beat(scene.targetsISAR(k), ...
            pulseScene,k,entries(k).targetAmplitude,opts);
    else
        refs = k;
        if ~opts.RemoveTimeOverlapCrosstalk
            refs = 1:n;
        end
        echo = entries(k).total;
        assert(isequal(size(echo),[cfg.Na,numel(t)]) && all(isfinite(echo),'all'), ...
            'RV_ISAR_Path:InvalidMovingEcho','逐目标回波须为有限 Na×Nfast 矩阵。');
        rows = complex(zeros(cfg.Na,nOut));
        for m = 1:cfg.Na
            reference = complex(zeros(size(t)));
            for ref = refs
                active = t >= starts(m,ref) & t < starts(m,ref) + lo.Tr;
                u = t(active) - starts(m,ref);
                reference(active) = reference(active) + ...
                    exp(2j*pi*(lo.fL*u + 0.5*cfg.kr*u.^2));
            end
            x = double(echo(m,:));
            if info.mode == "REAL_RF"
                echoScale = sqrt(2*mean(real(x).^2));
                refScale = sqrt(2*mean(real(reference).^2));
            else
                echoScale = sqrt(mean(abs(x).^2));
                refScale = sqrt(mean(abs(reference).^2));
            end
            if echoScale == 0 || refScale == 0
                continue
            end
            mixed = radar.build_local_reference_dechirp(x,real(x),reference, ...
                info.mode,echoScale,refScale) / n;
            if opts.RemoveSamplingAlias
                mixed = signal.sig_ideal_filter_sim_opt(mixed,fs,opts.LowpassCenterHz, ...
                    opts.LowpassBandwidthHz,opts.FilterSuppressionDb);
            end
            if opts.RemoveMirrorFrequency
                mixed = signal.keep_positive_frequency(mixed);
            end
            if up ~= down
                mixed = resample(mixed.',up,down).';
            end
            if opts.RemoveDc
                mixed = mixed - mean(mixed);
            end
            rows(m,:) = mixed;
        end
    end
    beat.perTarget(k).signal = rows;
    beat.total = beat.total + rows;
end
end

function [beat, info] = dechirp_mixed(entries, scene, request, opts)
n = scene.nTargets;
beat = struct('total',complex(zeros(scene.cfg.Na,scene.NScope)), ...
    'perTarget',repmat(struct('signal',[]),n,1), 'sampleRateHz',scene.fsScopeHz, ...
    'fastTimeSec',(0:scene.NScope-1)/scene.fsScopeHz);
info = struct('targetCount',n, 'pulseCount',scene.cfg.Na, 'outputFastTimeCount',scene.NScope, ...
    'outputSampleRateHz',scene.fsScopeHz, 'mode',string(opts.Mode), 'highRateBeatRetained',false);
info.perTarget = cell(n,1);
for idx = 1:n
    if entries(idx).isRcsDeferred
        pulseScene = scene;
        pulseScene.cfg.echoMode = entries(idx).echoMode;
        [row, info.perTarget{idx}] = rcs_generate_isar_beat(scene.targetsISAR(idx), ...
            pulseScene, idx, entries(idx).targetAmplitude, opts);
    else
        refs = idx;
        if ~opts.RemoveTimeOverlapCrosstalk, refs = 1:n; end
        row = complex(zeros(scene.cfg.Na,scene.NScope));
        for ref = refs
            request.referenceStartTimeSec = scene.referenceStartTimeSec(ref);
            [part, info.perTarget{idx}] = radar.lfm_local_reference_beat( ...
                {entries(idx).total}, request, opts);
            row = row + part.total ./ n;
        end
    end
    beat.perTarget(idx).signal = row;
    beat.total = beat.total + row;
end
end
