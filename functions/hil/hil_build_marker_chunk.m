function [packedData, marker1, marker2, dataFormat] = hil_build_marker_chunk(analogChunk, chunkOffsetSamples, plan, hilCfg)
%HIL_BUILD_MARKER_CHUNK 量化单块实数采样并打包 M8195A 的两个同步位。
%
% 功能说明：
%   CH3、CH4 各自选择整帧、ISAR 段、ISAR PRI 或全部 PRI 起点。
%   按绝对样点位置生成脉冲，跨块脉冲保持连续。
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
validateattributes(awg.markerPulseWidthSec, {'double'}, {'scalar','real','nonnegative','finite'});
width = min(plan.rawSamplesAwg, round(awg.markerPulseWidthSec * plan.fsAwgHz));
starts = marker_starts(awg.ch3MarkerType,plan);
marker1 = mark_intervals(marker1,starts,chunkOffsetSamples,width,plan.rawSamplesAwg);
if strcmp(awg.markerMode, 'ch3_ch4')
    if strcmp(awg.ch3MarkerType,awg.ch4MarkerType)
        marker2 = marker1;
    else
        starts = marker_starts(awg.ch4MarkerType,plan);
        marker2 = mark_intervals(marker2,starts,chunkOffsetSamples,width,plan.rawSamplesAwg);
    end
end

lowByte = uint16(typecast(q8(:), 'uint8'));
word = lowByte + uint16(256) .* uint16(marker1(:)) + uint16(512) .* uint16(marker2(:));
packedData = reshape(typecast(word, 'int16'), size(q8));
dataFormat = 'int16';
end

function starts = marker_starts(markerType,plan)
switch string(markerType)
    case {"frame_sync","isar_frame_sync"}
        if ~isfield(plan,'frames')
            starts = 0;  % 旧单帧计划以段首作为帧沿
        elseif strcmp(markerType,'isar_frame_sync') && ...
                (~isfield(plan,'waveformType') || startsWith(plan.waveformType,"composite")) && ...
                has_column(plan.frames,'isarOffsetSamples')
            starts = plan.frames.isarOffsetSamples;
        else
            starts = plan.frames.offsetSamples;
        end
    case {"pri_sync","isar_pri_sync"}
        starts = plan.pulses.offsetSamples;
        if strcmp(markerType,'isar_pri_sync') && has_column(plan.pulses,'segmentKind')
            starts = starts(strcmp(plan.pulses.segmentKind,'isar'));
        end
    otherwise
        error('hil:MarkerType','未知的 AWG Marker 类型 %s。',markerType);
end
end

function found = has_column(records,name)
% 波形规划使用 table，旧计划和驱动夹具也支持带同名字段的 struct。
if istable(records)
    found = any(strcmp(records.Properties.VariableNames,name));
else
    found = isfield(records,name);
end
end

function mask = mark_intervals(mask,starts,offset,width,rawCount)
starts = starts(:) - offset;
stops = min(starts + width, rawCount-offset);
active = (starts < numel(mask)) & (stops > 0) & (starts < stops);
for idx = find(active).'
    mask(max(0,starts(idx))+1:min(numel(mask),stops(idx))) = true;
end
end
