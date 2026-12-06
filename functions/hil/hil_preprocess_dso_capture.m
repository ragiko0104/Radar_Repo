function prep = hil_preprocess_dso_capture(capture, scene, hilCfg, options)
%HIL_PREPROCESS_DSO_CAPTURE 将 UXR 单通道实采记录对齐到雷达帧的 200 MSa/s 网格。
%
% 功能说明：
%   实采时刻 = 帧内时刻 + 硬件时延。使用原生多相滤波降采样、可选去直流、
%   分数样本校时和正频解析化，再按每个 PRI 的绝对起点取窗。已有 prep 仅校验。
%
% 输入参数：
%   capture - 标量结构，voltageV 为实电压向量 (V)，sampleRateHz 为采样率 (Hz)。
%             启用 useTimeOrigin 时使用首样本时刻 timeOriginSec (s)。也可传入 prep。
%   scene   - rv_isar_build_scene 返回的标量场景。
%   hilCfg  - HIL 配置，rx.hardwareDelaySec 单位 s，正值表示采集信号滞后。
%   options - 可选标量结构，chain 默认由波形及 compositeSliceMode 推断，
%             useTimeOrigin 默认 false。segmentOffsetSec 为段首相对触发的偏移 (s)，默认 0。
%
% 输出参数：
%   prep - 标量结构，frameMatrix 为 Na×round(T*fsHz) 复解析电压矩阵 (V)。
%          paddedSamples 统计各记录窗内采集范围以外的点数（含首尾，不计 PRI 空闲区）。
%          dcOffsetV 为减去的均值 (V)，其余时序字段以 s、Hz 为单位。

if nargin < 4 || isempty(options), options = struct(); end
validateattributes(capture, {'struct'}, {'scalar'});
validateattributes(options, {'struct'}, {'scalar'});
chain = extractBefore(string(hilCfg.tx.waveformType), "_");
composite = chain == "composite";
if isfield(options,'chain')
    chain = string(options.chain);
elseif composite
    mode = string(hilCfg.rx.compositeSliceMode);
    if ~ismember(mode,["rv_only","isar_only"])
        error('hil:AmbiguousSlice','复合采集需指定 options.chain 或选择 rv_only / isar_only。');
    end
    chain = extractBefore(mode,"_");
end
segmentOffsetSec = 0;
if isfield(options,'segmentOffsetSec'), segmentOffsetSec = options.segmentOffsetSec; end
validateattributes(segmentOffsetSec,{'numeric'},{'scalar','real','finite'});
segmentOffsetSec = double(segmentOffsetSec);
mustBeTextScalar(chain);
mustBeMember(chain, ["rv","isar"]);
fsHz = 200e6;
if chain == "rv"
    timing = scene.cfgRV;
    backendHz = timing.fs;
else
    timing = scene.cfgISAR;
    backendHz = timing.fs_scope;
end
assert(backendHz == fsHz, 'hil:BackendRate', '后端采样率必须为 200 MSa/s。');
validateattributes(timing.Na, {'numeric'}, {'scalar','integer','positive','finite'});
validateattributes(timing.T, {'numeric'}, {'scalar','positive','real','finite'});
validateattributes(timing.Ta, {'numeric'}, {'scalar','>=',timing.T,'real','finite'});
nRecord = round(timing.T * fsHz);
assert(nRecord >= 1, 'hil:EmptyRecord', '记录窗至少需要一个 200 MSa/s 样本。');
if isfield(capture, 'frameMatrix')
    if ~isequal(string(capture.chain),chain) || capture.fsHz ~= fsHz || ...
            capture.Na ~= timing.Na || capture.Ta ~= timing.Ta || capture.T ~= timing.T
        error('hil:PrepTiming', '预处理结果与所选链路的帧时序不一致。');
    end
    validateattributes(capture.frameMatrix, {'double'}, {'size',[timing.Na,nRecord],'finite'});
    prep = capture;
    if ~isfield(prep,'segmentOffsetSec'), prep.segmentOffsetSec = segmentOffsetSec; end
    return
end

validateattributes(capture.voltageV, {'numeric'}, {'vector','real','nonempty'});
inputHz = double(capture.sampleRateHz);
validateattributes(inputHz, {'double'}, {'scalar','real','positive','finite'});
% UXR 驱动从 preamble 的 XINC 取倒数，允许浮点舍入误差。
if abs(inputHz - fsHz) <= 16*eps(fsHz)
    decimation = 1;
elseif abs(inputHz - 1e9) <= 16*eps(1e9)
    decimation = 5;
else
    error('hil:CaptureRate', 'UXR 采样率 %.12g Hz 超出支持范围（200 MSa/s 或 1 GSa/s）。', inputHz);
end
originSec = 0;
if isfield(options, 'useTimeOrigin')
    validateattributes(options.useTimeOrigin, {'numeric','logical'}, {'scalar','binary'});
    if options.useTimeOrigin
        originSec = double(capture.timeOriginSec);
        validateattributes(originSec, {'double'}, {'scalar','real','finite'});
    end
end
delaySec = hilCfg.rx.hardwareDelaySec;
validateattributes(delaySec, {'numeric'}, {'scalar','real','finite'});
offset = (delaySec + segmentOffsetSec - originSec) * fsHz;
if abs(offset - round(offset)) <= 16*eps(max(1,abs(offset)))
    offset = round(offset);
end
first = floor(offset);
fraction = offset - first;
if composite
    % 先隔离本段再做直流估计和 Hilbert 变换。截取起点保持在原抽取网格上。
    begin = max(0,first)*decimation;
    stop = (offset+timing.Na*timing.Ta*fsHz)*decimation;
    if abs(stop-round(stop)) <= 16*eps(max(1,abs(stop))), stop = round(stop); end
    stop = min(numel(capture.voltageV),ceil(stop));
    if begin >= stop
        error('hil:MissingPulse','所选段的第 1 个脉冲在采集范围之外。');
    end
    v = double(capture.voltageV(begin+1:stop));
    v = v(:);
    first = first - begin/decimation;
else
    v = double(capture.voltageV(:));
end
validateattributes(v,{'double'},{'finite'});
lastSample = (numel(v)-1)/decimation;
if decimation ~= 1
    v = resample(v, 1, decimation);
end
validateattributes(hilCfg.rx.removeDc, {'logical','numeric'}, {'scalar','binary'});
dcOffsetV = 0;
if hilCfg.rx.removeDc
    dcOffsetV = mean(v);
    v = v - dcOffsetV;
end
if fraction ~= 0
    % 整数部分通过索引完成。偶长、两端补零后仅提前不足一点，避免端点循环拼接。
    guard = 64;
    row = [zeros(1,guard), v.', zeros(1,guard+mod(numel(v),2))];
    row = signal.circshift_frac_LONMP(row,fsHz,-fraction/fsHz);
    v = real(row(guard+(1:numel(v)))).';
end
switch lower(string(hilCfg.rx.analyticMethod))
    case "hilbert"
        analytic = hilbert(v);
    case {"fft","positive_frequency"}
        analytic = signal.keep_positive_frequency(v.').';
    otherwise
        error('hil:AnalyticMethod', 'analyticMethod 支持 hilbert 或 fft。');
end

frame = complex(zeros(timing.Na,nRecord));
padded = 0;
last = min(numel(v)-1, floor(lastSample-fraction));
for pulse = 1:timing.Na
    start = first + round((pulse-1)*timing.Ta*fsHz); % 采集网格上的零基索引
    lo = max(0,-start);
    hi = min(nRecord-1,last-start);
    if lo > hi
        error('hil:MissingPulse', '第 %d 个脉冲的整个记录窗在采集范围之外，请核对时标与采集长度。',pulse);
    end
    frame(pulse,lo+1:hi+1) = analytic(start+lo+1:start+hi+1).';
    padded = padded + nRecord - (hi-lo+1);
end
prep = struct('chain',chain,'frameMatrix',frame,'fsHz',fsHz,'Na',timing.Na, ...
    'Ta',timing.Ta,'T',timing.T,'inputSampleRateHz',inputHz, ...
    'hardwareDelaySec',delaySec,'timeOriginSec',originSec,'dcOffsetV',dcOffsetV, ...
    'paddedSamples',padded,'segmentOffsetSec',segmentOffsetSec);
end
