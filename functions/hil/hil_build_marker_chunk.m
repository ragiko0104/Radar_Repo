function [packedData, marker1, marker2, dataFormat] = hil_build_marker_chunk(analogChunk, chunkOffsetSamples, plan, hilCfg)
%HIL_BUILD_MARKER_CHUNK 量化单块实数采样并打包 M8195A 的两个同步位。
%
% 功能说明：
%   按绝对样点位置生成帧/PRI 同步脉冲，跨块脉冲保持连续。
%   低八位保留 int8 的二补码表示，CH3 和 CH4 占零基 bit 8 和 9。
%
% 输入参数：
%   analogChunk        - N×1 或 1×N single/double 实数，按满幅 ±1 量化。
%   chunkOffsetSamples - 1×1 double，块首相对段首的零基 AWG 点数。
%   plan               - 1×1 struct，hil_plan_waveforms 输出。
%   hilCfg             - 1×1 struct，使用 awg 的 Marker 设置。
%
% 输出参数：
%   packedData - 与输入同形，关闭 Marker 时为 int8，启用时为 int16。
%   marker1    - 与输入同形的 logical，CH3 掩码。
%   marker2    - 与输入同形的 logical，CH4 掩码。
%   dataFormat - 字符向量 'int8' 或 'int16'。

validateattributes(analogChunk, {'double','single'}, {'real','finite','nonsparse','2d'});
if ~isvector(analogChunk) && ~isempty(analogChunk)
    error('hil:AnalogVector', 'analogChunk 应为实数向量。');
end
count = numel(analogChunk);
validateattributes(chunkOffsetSamples, {'double'}, ...
    {'scalar','integer','nonnegative','<=',plan.totalSamplesAwg-count});
awg = hilCfg.awg;
q8 = int8(round(127 .* max(-1, min(1, analogChunk))));
marker1 = false(size(q8));
marker2 = marker1;
if strcmp(awg.markerMode, 'none')
    packedData = q8;
    dataFormat = 'int8';
    return
end
mustBeMember(awg.markerMode, ["ch3","ch3_ch4"]);
mustBeMember(awg.ch3MarkerType, "frame_sync");
validateattributes(awg.markerPulseWidthSec, {'double'}, {'scalar','real','nonnegative','finite'});
width = min(plan.rawSamplesAwg, round(awg.markerPulseWidthSec * plan.fsAwgHz));
frameStarts = 0;
if isfield(plan,'frames'), frameStarts = plan.frames.offsetSamples; end
marker1 = mark_intervals(marker1,frameStarts,chunkOffsetSamples,width,plan.rawSamplesAwg);
if strcmp(awg.markerMode, 'ch3_ch4')
    mustBeMember(awg.ch4MarkerType, ["frame_sync","pri_sync"]);
    if strcmp(awg.ch4MarkerType, 'frame_sync')
        marker2 = marker1;
    else
        marker2 = mark_intervals(marker2,plan.pulses.offsetSamples,chunkOffsetSamples,width,plan.rawSamplesAwg);
    end
end

lowByte = uint16(typecast(q8(:), 'uint8'));
word = lowByte + uint16(256) .* uint16(marker1(:)) + uint16(512) .* uint16(marker2(:));
packedData = reshape(typecast(word, 'int16'), size(q8));
dataFormat = 'int16';
end

function mask = mark_intervals(mask,starts,offset,width,rawCount)
starts = starts(:) - offset;
stops = min(starts + width, rawCount-offset);
active = (starts < numel(mask)) & (stops > 0) & (starts < stops);
for idx = find(active).'
    mask(max(0,starts(idx))+1:min(numel(mask),stops(idx))) = true;
end
end
