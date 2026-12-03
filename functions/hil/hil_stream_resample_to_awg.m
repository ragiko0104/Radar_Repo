function stream = hil_stream_resample_to_awg(realSignal200m, plan, hilCfg)
%HIL_STREAM_RESAMPLE_TO_AWG 按需返回带输入护卫点的 320 倍原生重采样块。
%
% 功能说明：
%   每块两侧使用真实相邻样点，整帧两端延零。通常按输入峰值乘
%   peakHeadroom 归一化。若插值过冲超出此余量，按实测输出峰值
%   提高整帧缩放因子，保持各块增益及波形一致。全零输入使用因子 1。
%   创建和读取均只使用内存。调用方可乱序读取，保留块的数量由调用方控制。
%
% 输入参数：
%   realSignal200m - N×1 或 1×N 实数 double/single，200 MSa/s 连续帧。
%   plan           - 1×1 struct，200 MSa/s 模式下的 hil_plan_waveforms 输出。
%   hilCfg         - 1×1 struct，hil_default_config 输出。
%
% 输出参数：
%   stream - 1×1 struct，含 plan、peakScale、numChunks 及 getChunk。
%            [y,offsetSamples,lengthSamples] = stream.getChunk(k)；
%            k 为 1 基块号，y 为 L×1 double，偏移为 0 基 64 GSa/s 点数。

hilCfg = hil_default_config(hilCfg);
tx = hilCfg.tx;
if ~plan.isResampled || ~strcmp(tx.waveformType, plan.waveformType) || ...
        tx.chunkSamples ~= plan.chunkSamples || tx.resampleHalfFilterLen ~= plan.resampleHalfFilterLen || ...
        tx.resamplePadSamplesIn ~= plan.resamplePadSamplesIn
    error('hil:ResamplePlan', '请使用当前重采样设置重新生成分块计划。');
end
validateattributes(realSignal200m, {'single','double'}, ...
    {'real','finite','vector','nonsparse','numel',plan.inputSamplesBaseband});
x = realSignal200m(:);
inputPeak = max(abs(double(min(x))), abs(double(max(x))));
scale = inputPeak * tx.peakHeadroom;
if inputPeak == 0
    scale = 1;
elseif tx.resampleHalfFilterLen > 0
    % 每个输出相位的 FIR 系数绝对值和给出该相位增益上界。
    % 仅当含左右护卫点的局部输入可能越界，才实际扫描该块。
    [~, taps] = resample([0; 0], plan.ratio, 1, tx.resampleHalfFilterLen);
    taps(end+1:ceil(numel(taps)/plan.ratio)*plan.ratio) = 0;
    gainBound = max(sum(abs(reshape(taps, plan.ratio, [])), 2)) * (1 + 32*eps);
    outputPeak = 0;
    if gainBound * inputPeak > scale
        for k = 1:plan.numChunks
            [segment, validLength] = padded_input(x, plan, k);
            localPeak = max(abs(segment));
            if validLength > 0 && gainBound * localPeak > max(scale, outputPeak)
                block = interpolate(segment, validLength, plan);
                outputPeak = max([outputPeak, -min(block), max(block)]);
            end
        end
    end
    if outputPeak > scale
        scale = outputPeak * tx.peakHeadroom;
    end
end
if ~isfinite(scale)
    error('hil:NormalizationOverflow', '归一化峰值超出 double 范围。');
end
stream.plan = plan;
stream.numChunks = plan.numChunks;
stream.peakScale = scale;
stream.getChunk = @(k) read_chunk(k, x, plan, scale);
end

function [chunk, offsetSamples, lengthSamples] = read_chunk(k, x, plan, scale)
validateattributes(k, {'numeric'}, {'scalar','integer','positive','<=',plan.numChunks});
offsetSamples = plan.chunks(k).offsetSamples;
lengthSamples = plan.chunks(k).lengthSamples;
[segment, validLength] = padded_input(x, plan, k);
if validLength == 0 || ~any(segment)
    chunk = zeros(lengthSamples, 1);
    return
end
chunk = interpolate(segment, validLength, plan) ./ scale;
if validLength < lengthSamples
    chunk(lengthSamples, 1) = 0;
end
end

function [segment, validLength] = padded_input(x, plan, k)
chunk = plan.chunks(k);
validLength = chunk.validLengthSamples;
pad = plan.resamplePadSamplesIn;
first = chunk.inputOffsetSamples - pad;   % 输入域零基，允许为负。
count = chunk.inputLengthSamples + 2 * pad;
segment = zeros(count, 1);
firstInFrame = max(0, first);
endInFrame = min(numel(x), first + count);
if firstInFrame < endInFrame
    segment(firstInFrame-first+1:endInFrame-first) = x(firstInFrame+1:endInFrame);
end
end

function block = interpolate(segment, validLength, plan)
filtered = resample(segment, plan.ratio, 1, plan.resampleHalfFilterLen);
left = plan.resamplePadSamplesIn * plan.ratio;
block = filtered(left+1:left+validLength);
end
