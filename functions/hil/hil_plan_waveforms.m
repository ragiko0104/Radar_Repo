function [plan, source] = hil_plan_waveforms(scene, hilCfg)
%HIL_PLAN_WAVEFORMS 按采样时钟和 256 点段粒度规划连续帧。
%
% 功能说明：
%   帧历元用于目标状态，播放位置只由所选段时长和两种保护间隙决定。
%   复合脉冲表逐项列出 RV 记录内的六个发射起点（共用记录尾和 PRI 尾）
%   和各 ISAR 脉冲。单链单帧保留原四列表。脉冲表给出记录窗和 PRI 空闲段，
%   区间采用零起点、左闭右开约定。每个 PRI 包含 round(Ta*fsBasebandHz)
%   个基带点。若两种时钟取整后的帧尾不同，裁切到物理帧长或延零。
%   chunks 的 validLengthSamples 排除尾零，重采样块另列输入偏移和点数。
%   estimatedPeakRamMB 估算输入、分块重采样及打包缓冲的工作内存
%   （十进制 MB），不含 MATLAB 进程基线、外部场景或调用方保留的块。
%
% 输入参数：
%   scene  - 1×1 struct，rv_isar_build_scene 输出，时间字段单位 s。
%   hilCfg - 1×1 struct，hil_default_config 输出。
%
% 输出参数：
%   plan - 1×1 struct，含 durationSec、rawSamplesAwg、totalSamplesAwg、
%          逐块 struct 数组 chunks（offsetSamples，lengthSamples，AWG 点）、
%          脉冲表 pulses、有效输入点数和对齐尾零数。
%   source - 可选 1×1 struct，仅请求此输出时构造运动模型。targets、motion
%            是物理目标和姿态设置，atEpoch(kind,tSec) 返回某段的参考场景。

hilCfg = hil_default_config(hilCfg);
tx = hilCfg.tx;
composite = startsWith(tx.waveformType, "composite");
hasRv = composite || startsWith(tx.waveformType, "rv");
hasIsar = composite || startsWith(tx.waveformType, "isar");
rvDur = 0;
isarDur = 0;
pulsesPerFrame = 0;
if hasRv
    rv = checked_timing(scene.cfgRV);
    rvDur = rv.Na * rv.Ta;
    pulsesPerFrame = rv.Na * (1 + 5*composite);
end
if hasIsar
    isar = checked_timing(scene.cfgISAR);
    isarDur = isar.Na * isar.Ta;
    pulsesPerFrame = pulsesPerFrame + isar.Na;
end
fs = tx.fsAwgHz;
ratio = fs / tx.fsBasebandHz;
isarStart = rvDur + composite * tx.rvIsarGapSec;
frameDur = isarStart + isarDur;
epochs = tx.frameEpochsSec;
nFrames = numel(epochs);
durationSec = nFrames * frameDur + (nFrames-1) * tx.interFrameGapSec;
rawCount = round(durationSec * fs);
if ~isfinite(rawCount) || rawCount < 1 || rawCount > flintmax - 256
    error('hil:FrameLength', '连续帧的点数超出可精确索引的范围。');
end
totalCount = ceil(rawCount / 256) * 256;
numChunks = ceil(totalCount / tx.chunkSamples);
baseCount = round(durationSec * tx.fsBasebandHz);
legacy = ~composite && nFrames == 1;
if legacy
    if hasRv, timing = rv; else, timing = isar; end
    baseCount = timing.Na * round(timing.Ta * tx.fsBasebandHz);
end
isResampled = endsWith(tx.waveformType, "_200m");
validCount = rawCount;
if isResampled
    if baseCount < 1
        error('hil:FrameLength', '重采样帧至少需要一个基带输入点。');
    end
    validCount = min(rawCount, baseCount * ratio);
end

% 64 B/输出点为同时存在的 double 输入索引、滤波与裁切输出、量化及
% Marker 暂存预留空间；另计两侧护卫点、滤波延迟和计划本身。
maxBlock = min(tx.chunkSamples, totalCount);
workBytes = 64 * maxBlock + 512 * (numChunks + nFrames*pulsesPerFrame);
if isResampled
    workBytes = workBytes + 8 * baseCount + ...
        64 * ratio * (2 * tx.resamplePadSamplesIn + 2 * tx.resampleHalfFilterLen + 1);
    if ~legacy && hasRv
        % 每帧保留两路复回波、六路复脉压/实阈值，以及六对时频域本振。
        recordCount = round(rv.T*tx.fsBasebandHz);
        fftCount = 2^nextpow2(recordCount);
        workBytes = workBytes + nFrames * (rv.Na*recordCount*(2*16+6*(16+8)) + 12*16*fftCount);
    end
    if ~legacy && hasIsar && isfield(isar,'fs') && isfield(scene,'targets')
        % 每帧保留高采样率回波和基带拍频的总场及逐目标复数参考。
        nReference = nFrames * (numel(scene.targets)+1);
        highCount = isar.Na * round(isar.T*isar.fs);
        beatCount = isar.Na * round(isar.T*tx.fsBasebandHz);
        workBytes = workBytes + 16*(nReference+2)*(highCount+beatCount);
    end
end
if workBytes >= 32e9
    error('hil:MemoryBudget', '预计工作数组达 %.2f GB，超过 32 GB 主机预算。', workBytes / 1e9);
end

offsets = (0:numChunks-1).' * tx.chunkSamples;
lengths = min(tx.chunkSamples, totalCount - offsets);
validLengths = max(0, min(lengths, validCount - offsets));
frameStarts = (0:nFrames-1).' * (frameDur + tx.interFrameGapSec);
frameEnds = round((frameStarts + frameDur)*fs);
frameEnds(end) = rawCount;
frameOffsets = round(frameStarts*fs);
rvEnds = round((frameStarts + rvDur)*fs);
isarOffsets = round((frameStarts + isarStart)*fs);
indices = (1:nFrames).';
frames = table(indices, epochs, frameOffsets, frameOffsets, rvEnds, isarOffsets, ...
    frameEnds, frameEnds, 'VariableNames', {'frameIndex','epochSec','offsetSamples', ...
    'rvOffsetSamples','rvEndExclusiveSamples','isarOffsetSamples','isarEndExclusiveSamples','endExclusiveSamples'});
localStarts = zeros(0,1);
localRecords = zeros(0,1);
localPriEnds = zeros(0,1);
kinds = strings(0,1);
if hasRv
    pri = (0:rv.Na-1)*rv.Ta;
    delta = 0;
    if composite
        wf = rvpath_derive_waveform(rv);
        delta = wf.delta_tau(:);
        if delta(end) >= rv.T
            error('hil:RvTiming','RV 记录必须覆盖六个子脉冲起点。');
        end
    end
    localStarts = reshape(delta + pri, [], 1);
    localRecords = reshape(repelem(pri(:) + rv.T, numel(delta)),[],1);
    localPriEnds = reshape(repelem([pri(2:end).'; rvDur], numel(delta)),[],1);
    kinds = repmat("rv", numel(localStarts), 1);
end
if hasIsar
    pri = (0:isar.Na-1).' * isar.Ta;
    localStarts = [localStarts; isarStart + pri];
    localRecords = [localRecords; isarStart + (pri + isar.T)];
    localPriEnds = [localPriEnds; isarStart + [pri(2:end); isarDur]];
    kinds = [kinds; repmat("isar",isar.Na,1)];
end
startsSec = reshape(localStarts + frameStarts.', [], 1);
starts = round(startsSec * fs);
recordEnds = min(rawCount, round(reshape(localRecords + frameStarts.', [], 1)*fs));
priEnds = min(rawCount, round(reshape(localPriEnds + frameStarts.', [], 1)*fs));

plan.waveformType = string(tx.waveformType);
plan.fsAwgHz = fs;
plan.fsBasebandHz = tx.fsBasebandHz;
plan.isResampled = isResampled;
plan.ratio = ratio;
plan.durationSec = durationSec;
plan.rawSamplesAwg = rawCount;
plan.validSamplesAwg = validCount;
plan.totalSamplesAwg = totalCount;
plan.paddingSamplesAwg = totalCount - validCount;
plan.inputSamplesBaseband = baseCount;
plan.chunkSamples = tx.chunkSamples;
plan.resampleHalfFilterLen = tx.resampleHalfFilterLen;
plan.resamplePadSamplesIn = tx.resamplePadSamplesIn;
plan.numChunks = numChunks;
if isResampled
    plan.chunks = struct('offsetSamples', num2cell(offsets), 'lengthSamples', num2cell(lengths), ...
        'validLengthSamples', num2cell(validLengths), 'inputOffsetSamples', num2cell(offsets/ratio), ...
        'inputLengthSamples', num2cell(ceil(validLengths/ratio)));
else
    plan.chunks = struct('offsetSamples', num2cell(offsets), 'lengthSamples', num2cell(lengths), ...
        'validLengthSamples', num2cell(validLengths));
end
plan.pulses = table(startsSec, starts, recordEnds, priEnds, 'VariableNames', ...
    {'startTimeSec','offsetSamples','recordEndExclusiveSamples','priEndExclusiveSamples'});
plan.markerEnabled = ~strcmp(hilCfg.awg.markerMode, 'none');
if plan.markerEnabled
    plan.dataFormat = 'int16';
else
    plan.dataFormat = 'int8';
end
plan.estimatedPeakRamMB = workBytes / 1e6;
plan.frames = frames;
plan.rvDurationSec = rvDur;
plan.isarDurationSec = isarDur;
if ~legacy
    plan.pulses.frameIndex = reshape(repelem(indices, pulsesPerFrame),[],1);
    plan.pulses.segmentKind = repmat(kinds,nFrames,1);
end
plan.awgMemoryWarning = "";
limit = Inf;
if strcmp(hilCfg.awg.markerMode,'ch3_ch4'), limit = 4e9; end
if strcmp(hilCfg.awg.markerMode,'ch3'), limit = 8e9; end
if totalCount > limit
    plan.awgMemoryWarning = compose("M8195A 在 %s 模式下需 %.4f GSa，超过 %.0f GSa，请核对板载内存选配。", ...
        string(hilCfg.awg.markerMode),totalCount/1e9,limit/1e9);
end
if nargout > 1
    targets = scene.targets;
    motion = struct('mode',"none");
    if hasIsar && ~strcmpi(scene.cfgISAR.bodyRotationMode,'none')
        [targets,motion] = isar_apply_micro_motion(targets,scene.cfgISAR);
    end
    source = struct('targets',targets,'motion',motion, ...
        'atEpoch',@(kind,epoch) segment_scene(scene,targets,kind,epoch));
    if composite, source.rvWf = wf; end
end
end

function timing = checked_timing(timing)
validateattributes(timing.Na, {'double'}, {'scalar','integer','finite','positive'});
validateattributes(timing.T, {'double'}, {'scalar','real','finite','positive'});
if ~isfield(timing, 'Ta') || isempty(timing.Ta), timing.Ta = timing.T; end
validateattributes(timing.Ta, {'double'}, {'scalar','real','finite','>=',timing.T});
end

function view = segment_scene(scene,targets,kind,epoch)
view = scene;
view.truth = epoch_truth(scene,targets,epoch);
if kind == "rv"
    % rvpath_run 的慢时间从零起算，查询时加上本帧历元。
    view.targets = targets;
    if epoch ~= 0
        view.targets = bind_targets(targets,scene.radarState,epoch);
        view.radarState.position_I = @(t) scene.radarState.position_I(epoch+t);
    end
else
    % ISAR 场景构造器以 startTimeSec 初始化姿态。绑定连续模型的求值器，
    % 使记录的绝对起点与物理旋转的参考时刻可以独立设置。
    view.targets = bind_targets(targets,scene.radarState,0);
    view.cfgISAR.startTimeSec = epoch;
    view.cfgISAR.bodyRotationMode = "constantBodyRate";
    view.cfgISAR.omegaBody_B = [0 0 0];
end
end

function view = bind_targets(targets,radar,offset)
view = targets;
for k = 1:numel(targets)
    target = targets(k);
    view(k).evaluateFcn = @(~,r,t,idx) target.evaluateFcn(target, ...
        physical_radar(r,radar),t+offset,idx);
    view(k).centerStateFcn = @(~,r,t) target.centerStateFcn(target, ...
        physical_radar(r,radar),t+offset);
end
end

function state = physical_radar(state,radar)
% 保留当前扫频分量的实际波长，仅将几何查询还原到物理时间轴。
state.position_I = radar.position_I;
end

function truth = epoch_truth(scene,targets,epoch)
rPos = scene.radarState.position_I(epoch);
truth = struct('epochSec',epoch,'R0',zeros(numel(targets),1), ...
    'v_radial0',zeros(numel(targets),1),'a_radial',zeros(numel(targets),1));
for k = 1:numel(targets)
    kin = targets(k).centerStateFcn(targets(k),scene.radarState,epoch);
    r = kin.position_I-rPos;
    distance = norm(r);
    los = r/max(eps,distance);
    v = kin.velocity_I-scene.radarState.velocity_I;
    truth.R0(k) = distance;
    truth.v_radial0(k) = dot(v,los);
    truth.a_radial(k) = dot(kin.acceleration_I,los) + ...
        sum((v-truth.v_radial0(k)*los).^2)/max(eps,distance);
end
end
