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
frameCount = max(0, min(count, width - chunkOffsetSamples));
marker1(1:frameCount) = true;
if strcmp(awg.markerMode, 'ch3_ch4')
    mustBeMember(awg.ch4MarkerType, ["frame_sync","pri_sync"]);
    if strcmp(awg.ch4MarkerType, 'frame_sync')
        marker2 = marker1;
    elseif count > 0 && width > 0
        % 合并相邻或重叠区间，直接置位，临时索引数至多为 Na。
        starts = plan.pulses.offsetSamples - chunkOffsetSamples;
        stops = min(starts + width, plan.rawSamplesAwg - chunkOffsetSamples);
        active = (starts < count) & (stops > 0) & (starts < stops);
        starts = max(0, starts(active));
        stops = min(count, stops(active));
        if ~isempty(starts)
            newRun = [true; starts(2:end) > stops(1:end-1)];
            starts = starts(newRun);
            stops = stops([newRun(2:end); true]);
            for idx = 1:numel(starts)
                marker2(starts(idx)+1:stops(idx)) = true;
            end
        end
    end
end
lowByte = uint16(typecast(q8(:), 'uint8'));
word = lowByte + uint16(256) .* uint16(marker1(:)) + uint16(512) .* uint16(marker2(:));
packedData = reshape(typecast(word, 'int16'), size(q8));
dataFormat = 'int16';
end
