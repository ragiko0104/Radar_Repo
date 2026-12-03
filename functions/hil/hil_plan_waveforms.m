function plan = hil_plan_waveforms(scene, hilCfg)
%HIL_PLAN_WAVEFORMS 按采样时钟和 256 点段粒度规划连续帧。
%
% 功能说明：
%   只读取所选链路的 Na、Ta、T。脉冲表给出记录窗和 PRI 空闲段，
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

hilCfg = hil_default_config(hilCfg);
tx = hilCfg.tx;
if startsWith(tx.waveformType, "isar")
    timing = scene.cfgISAR;
else
    timing = scene.cfgRV;
end
validateattributes(timing.Na, {'double'}, {'scalar','integer','finite','positive'});
validateattributes(timing.T, {'double'}, {'scalar','real','finite','positive'});
if ~isfield(timing, 'Ta') || isempty(timing.Ta)
    timing.Ta = timing.T;
end
validateattributes(timing.Ta, {'double'}, {'scalar','real','finite','>=',timing.T});
fs = tx.fsAwgHz;
ratio = fs / tx.fsBasebandHz;
durationSec = timing.Na * timing.Ta;
rawCount = round(durationSec * fs);
if ~isfinite(rawCount) || rawCount < 1 || rawCount > flintmax - 256
    error('hil:FrameLength', '连续帧的点数超出可精确索引的范围。');
end
totalCount = ceil(rawCount / 256) * 256;
numChunks = ceil(totalCount / tx.chunkSamples);
baseCount = timing.Na * round(timing.Ta * tx.fsBasebandHz);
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
workBytes = 64 * maxBlock + 512 * (numChunks + timing.Na);
if isResampled
    workBytes = workBytes + 8 * baseCount + ...
        64 * ratio * (2 * tx.resamplePadSamplesIn + 2 * tx.resampleHalfFilterLen + 1);
end
if workBytes >= 32e9
    error('hil:MemoryBudget', '预计工作数组达 %.2f GB，超过 32 GB 主机预算。', workBytes / 1e9);
end

offsets = (0:numChunks-1).' * tx.chunkSamples;
lengths = min(tx.chunkSamples, totalCount - offsets);
validLengths = max(0, min(lengths, validCount - offsets));
startsSec = (0:timing.Na-1).' * timing.Ta;
starts = round(startsSec * fs);
recordEnds = min(rawCount, round((startsSec + timing.T) * fs));
priEnds = [starts(2:end); rawCount];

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
end
