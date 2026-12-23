function reference = isarpath_prior_phase(cfg, prior, t, p, shifts, mode, cropCenterBins)
%ISARPATH_PRIOR_PHASE 在 ISAR 原始去斜/色散/截取处理规范下计算解析运动学先验相位。
%
% 功能说明：
%   用于 MODEL_CV / MODEL_CA 先验相位聚焦模式：不依赖真实散射点几何或微动真值，
%   仅依据外部给定的先验位置/速度/加速度和已知处理坐标，在每脉冲有效接收孔径中点
%   解析求取去斜正中频相位，并扣除色散补偿相位与随动 FFT 截取/RCMC 对齐引入的
%   坐标相位项，从而避免从合成 HRRP 零点取相时出现 π 跳变。
%
%   总先验相位（单位：周 cycles）由三部分叠加而成：
%     cycles(j) = positiveIfCycles(j) - dispersionCycles(j)
%                 - (alignedFftFreqHz(j) + fixedGateOffsetHz) * localWindowTimeSec(j)
%   最终返回相对第 1 脉冲归一化的单位模值复相位补偿因子：
%     phaseCorrection(j) = exp(-1j * 2*pi * (cycles(j) - cycles(1)))
%
% 输入参数：
%   cfg    - 1×1 struct，ISAR 波形配置，使用：
%              .fs, .fs_scope, .Tr, .fL, .kr, .propagationSpeed，异带宽另需 .fH 和 .lo
%   prior  - 1×1 struct，单目标运动先验，使用：
%              .epochSec          1×1 double，先验参考时刻 (s)
%              .rangeM            1×1 double，参考时刻斜距 (m)
%              .velocityMps       1×1 double，MODEL_CV / MODEL_CA 参考时刻目标径向速度 (m/s)
%              .processingVelocityMps 可选有限实数标量，.2 板处理 G2 时域截窗、G3 色散
%                                补偿和 G5 频窗所用的锁存速度 (m/s)。缺省或为空时
%                                使用 .velocityMps，不改变目标运动学轨迹。
%              .accelerationMps2  1×1 double，径向加速度 (m/s^2，仅 MODEL_CA 使用)
%              .loStartSec        1×1 double，局部本振起始时刻 (s)
%              .loStartSecPerPulse 可选 Na×1 double，逐脉冲实际起点 (s，不含附加时延)
%              .beatOffsetHz      1×1 double，拍频偏置 (Hz)
%   t      - Na×1 double，各脉冲绝对慢时间轴 (s)
%   p      - 1×1 struct，后处理参数结构体（来自 isarpath_settings / scene.isarSettings）
%   shifts - Na×1 double，各脉冲 RCMC 距离对齐移位量 (bin)
%   mode   - 1×1 string/char，先验运动学模型："MODEL_CV"（常速）或 "MODEL_CA"（匀加速）
%   cropCenterBins - 可选 Na×1 double，已实际使用的一基 G5 中心，默认调用 G5 重建。
%
% 输出参数：
%   reference - 1×1 struct，解析先验相位参考结果：
%     .phaseCorrection      Na×1 complex double，逐脉冲单位模值复相位补偿因子
%     .phaseCycles          Na×1 double，未相对首脉冲归一化的总相位（单位：周 cycles）
%     .fixedGateOffsetHz    1×1 double，首脉冲参考距离门相对对齐频率的频偏 (Hz)
%     .apertureMidpointSec  Na×1 double，每脉冲有效重叠孔径中点的快时间坐标 (s)
%     .method               1×1 string，相位求值方法标识字符串
%     .accelerationUsedMps2 1×1 double，本次计算实际采用的径向加速度 (m/s^2)

%% 1. 分别解析目标运动学先验和硬件处理速度
accelerationMps2 = 0;
if string(mode) == "MODEL_CA"
    accelerationMps2 = prior.accelerationMps2;
end

procVelocityMps = prior.velocityMps;
if isfield(prior,'processingVelocityMps') && ~isempty(prior.processingVelocityMps)
    validateattributes(prior.processingVelocityMps,{'numeric'},{'scalar','real','finite'}, ...
        mfilename,'prior.processingVelocityMps');
    procVelocityMps = double(prior.processingVelocityMps);
end
procPrior = prior;
procPrior.velocityMps = procVelocityMps;

pulseOffsetSec = t(:) - prior.epochSec;
hasStarts = isfield(prior,'loStartSecPerPulse') && ~isempty(prior.loStartSecPerPulse);
if isfield(p,'loTrackingMode')
    moving = p.loTrackingMode ~= "FIXED_FIRST_PULSE";
else
    moving = hasStarts;
end
fixedCrop = isfield(p,'cropWindowMode') && p.cropWindowMode == "FIXED_FIRST_PULSE";
partial = false;
loDurationSec = cfg.Tr;
if isfield(cfg,'lo') && ~isempty(cfg.lo)
    waveform = isarpath_resolve_waveform(cfg);
    partial = waveform.isPartialBand;
    if partial, loDurationSec = waveform.lo.Tr; end
end
foldBeat = moving || fixedCrop || partial;
txDelay = 0;
if partial
    [segmentStartIndex, fWindowHz, loStart] = isarpath_partial_window(cfg,procPrior,t,p);
elseif moving
    loStart = prior.loStartSec + zeros(size(pulseOffsetSec));
    if hasStarts
        validateattributes(prior.loStartSecPerPulse,{'numeric'},{'vector','finite','real','numel',numel(t)});
        loStart = prior.loStartSecPerPulse(:);
    end
    if isfield(prior,'tauRefSec'), loStart = loStart + prior.tauRefSec; end
else
    loStart = round(prior.loStartSec * cfg.fs) / cfg.fs;
    if fixedCrop && isfield(prior,'tauRefSec'), loStart = loStart + round(prior.tauRefSec*cfg.fs)/cfg.fs; end
end
if foldBeat && isfield(prior,'tauTxSec'), txDelay = prior.tauTxSec; end
frozen = foldBeat && isfield(cfg,'echoMode') && strcmpi(cfg.echoMode,'stopAndGo');
validateattributes(shifts,{'numeric'},{'real','finite','vector'});
assert(isscalar(shifts) || numel(shifts)==numel(t),'RCMC 位移须为标量或逐脉冲向量。');

%% 2. 计算每脉冲时域截窗起始时刻（与 isarpath_extract_segment 完全一致）
if ~partial
    segmentStartIndex = round( ...
        (prior.loStartSec - p.timeMarginSamples / cfg.fs_scope) * cfg.fs_scope) + ...
        ones(size(pulseOffsetSec));
    if p.timeWindowMode == "MOVING_PULSE"
        segmentStartIndex = round( ...
            (prior.loStartSec + 2 * procVelocityMps * pulseOffsetSec / cfg.propagationSpeed - ...
            p.timeMarginSamples / cfg.fs_scope) * cfg.fs_scope) + 1;
    end
end
segmentStartSec = (segmentStartIndex - 1) / cfg.fs_scope;

%% 3. 不动点迭代求取回波门、本振门与截窗三者的有效重叠孔径中点
if frozen
    echoStartSec = txDelay + 2 * range_at(pulseOffsetSec) / cfg.propagationSpeed;
    echoStopSec = echoStartSec + cfg.Tr;
else
    echoStartSec = loStart + zeros(size(pulseOffsetSec));
    echoStopSec  = echoStartSec + cfg.Tr;
    for iteration = 1:4
        echoStartSec = txDelay + 2 * range_at(pulseOffsetSec + echoStartSec) / cfg.propagationSpeed;
        echoStopSec  = cfg.Tr + txDelay + 2 * range_at(pulseOffsetSec + echoStopSec) / cfg.propagationSpeed;
    end
end

overlapStartSec = max(max(echoStartSec, loStart), segmentStartSec);
overlapStopSec  = min(min(echoStopSec - 1 / cfg.fs, loStart + loDurationSec - 1 / cfg.fs), ...
    segmentStartSec + (p.timeWindowSamples - 1) / cfg.fs_scope);
assert(all(overlapStopSec > overlapStartSec), 'Prior-predicted echo has no LO overlap.');

apertureMidpointFastSec = (overlapStartSec + overlapStopSec) / 2;
localWindowTimeSec      = apertureMidpointFastSec - segmentStartSec;

%% 4. 在孔径中点计算去斜正中频相位与瞬时拍频
modelTime = pulseOffsetSec + apertureMidpointFastSec;
if frozen, modelTime = pulseOffsetSec; end
rangeAtMidpointM = range_at(modelTime);
velocityAtMidpointMps = prior.velocityMps + accelerationMps2 * modelTime;
if frozen, velocityAtMidpointMps(:) = 0; end

arrivalSec         = txDelay + 2 * rangeAtMidpointM / cfg.propagationSpeed;
roundTripOffsetSec = arrivalSec - loStart;
loElapsedSec       = apertureMidpointFastSec - loStart;
positiveIfCycles   = roundTripOffsetSec .* (cfg.fL + cfg.kr * loElapsedSec) - ...
    0.5 * cfg.kr * roundTripOffsetSec.^2;
if partial
    % 取本振相位减回波相位，起频差仅乘以本振自身的局部时间。
    positiveIfCycles = positiveIfCycles + waveform.deltaFHz * loElapsedSec;
end

%% 5. 扣除脉内多普勒色散补偿引入的相位与频率偏移
dispersionCycles = zeros(size(pulseOffsetSec));
dispersionHz     = zeros(size(pulseOffsetSec));
if p.dispersionCompensationEnabled && partial
    % 与 G3 一致，radar.doppler_dispersion_cmp 内部固定 c = 3e8 m/s。
    dispersionScale = 2 * procVelocityMps / 3e8;
    if prior.beatOffsetHz < 0, dispersionScale = -dispersionScale; end
    dispersionCycles = dispersionScale * (cfg.kr * localWindowTimeSec.^2 + fWindowHz .* localWindowTimeSec);
    dispersionHz = dispersionScale * (2 * cfg.kr * localWindowTimeSec + fWindowHz);
elseif p.dispersionCompensationEnabled
    dispersionScale  = 2 * procVelocityMps / cfg.propagationSpeed;
    dispersionCycles = dispersionScale * (cfg.kr * localWindowTimeSec.^2 + cfg.fL * localWindowTimeSec);
    dispersionHz     = dispersionScale * (2 * cfg.kr * localWindowTimeSec + cfg.fL);
end

%% 6. 扣除随动截取中心 + RCMC 对齐对应的 FFT 坐标相位，生成单位模值复补偿因子
if nargin < 7 || isempty(cropCenterBins)
    [~,cropCenterBins] = isarpath_form_hrrp([],cfg,procPrior,t,p);
else
    validateattributes(cropCenterBins,{'numeric'},{'vector','numel',numel(t),'finite','real','integer'});
    cropCenterBins = cropCenterBins(:);
end
alignedFftFreqHz = (cropCenterBins - 1 + shifts(:)) * p.frequencyBinSpacingHz;

instantaneousBeatHz = cfg.kr * roundTripOffsetSec + ...
    2 * velocityAtMidpointMps / cfg.propagationSpeed .* ...
    (cfg.fL + cfg.kr * (apertureMidpointFastSec - arrivalSec));
if partial
    instantaneousBeatHz = instantaneousBeatHz + waveform.deltaFHz;
end
if foldBeat
    positiveIfCycles = sign(instantaneousBeatHz) .* positiveIfCycles;
    instantaneousBeatHz = abs(instantaneousBeatHz);
end
instantaneousBeatHz = instantaneousBeatHz - dispersionHz;

% 在首脉冲处固定一个虚拟子 bin 距离门偏置，并在整个 CPI 内保持恒定（对应真实 HRRP 同一列）
fixedGateOffsetHz = instantaneousBeatHz(1) - alignedFftFreqHz(1);
if foldBeat
    % 与实际 HRRP 的最强整数距离门取相。子 bin 偏差乘上移动孔径中点会积累相位。
    fixedGateOffsetHz = round(instantaneousBeatHz(1)/p.frequencyBinSpacingHz) * ...
        p.frequencyBinSpacingHz - alignedFftFreqHz(1);
end
totalPhaseCycles  = positiveIfCycles - dispersionCycles - ...
    (alignedFftFreqHz + fixedGateOffsetHz) .* localWindowTimeSec;
phaseCorrection   = exp(-1j * 2 * pi * (totalPhaseCycles - totalPhaseCycles(1)));

reference = struct( ...
    'phaseCorrection',      phaseCorrection, ...
    'phaseCycles',          totalPhaseCycles, ...
    'fixedGateOffsetHz',    fixedGateOffsetHz, ...
    'apertureMidpointSec',  apertureMidpointFastSec, ...
    'method',               "prior polynomial + positive IF + dispersion + crop/alignment coordinates", ...
    'accelerationUsedMps2', accelerationMps2);

    function rangeM = range_at(deltaTimeSec)
        rangeM = prior.rangeM + prior.velocityMps * deltaTimeSec + ...
            0.5 * accelerationMps2 * deltaTimeSec.^2;
    end
end
