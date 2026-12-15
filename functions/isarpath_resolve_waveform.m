function waveform = isarpath_resolve_waveform(isar)
%ISARPATH_RESOLVE_WAVEFORM 解析同斜率上扫频回波、本振及零拍频偏置下的有效频带。
%
% 功能说明：
%   未指定本振时复用回波波形。指定本振时校验脉宽、斜率和频带交集。
%   此处的重叠区用于标定，逐目标拍频偏置和时钟量化由场景层处理。
%
% 输入参数：
%   isar - 1×1 struct，含标量 fL、fH (Hz)、Tr (s)。可选 propagationSpeed
%          或 c (m/s，默认 3e8)。lo 缺省或为空时沿用回波，否则须为含
%          fL、Tr 的标量结构体，可选 fH，默认由回波斜率和 lo.Tr 推算。
%
% 输出参数：
%   waveform - 1×1 struct，isPartialBand 为波形是否不同的标量 logical。
%     echo、lo - 标量结构体，含 fL、fH、B、fc (Hz)、Tr (s)、kr (Hz/s)、
%                lambda (m)，各字段为标量 double。
%     deltaFHz - 本振与回波起始频率之差 (Hz)。
%     overlapStartOffsetSec、overlapDurationSec - 相对回波起点的重叠起始
%                时刻与重叠时长 (s)。
%     effectiveCenterHz、effectiveBandwidthHz - 交集中心频率及带宽 (Hz)。

assert(isstruct(isar) && isscalar(isar), 'RV_ISAR_Path:InvalidISARWaveform', ...
    'isar 必须为标量结构体。');
c = 3e8;
if isfield(isar, 'propagationSpeed') && ~isempty(isar.propagationSpeed)
    c = isar.propagationSpeed;
elseif isfield(isar, 'c') && ~isempty(isar.c)
    c = isar.c;
end
assert(is_positive_scalar(c), 'RV_ISAR_Path:InvalidISARWaveform', ...
    '传播速度必须为有限正实数。');

echo = parse_chirp(isar, double(c), []);
lo = echo;
if isfield(isar, 'lo') && ~isempty(isar.lo)
    lo = parse_chirp(isar.lo, double(c), echo);
    assert(lo.Tr <= echo.Tr, 'RV_ISAR_Path:InvalidISARLO', ...
        '本振脉宽 lo.Tr 不能超过回波脉宽。');
    assert(abs(lo.kr - echo.kr) / echo.kr <= 1e-9, ...
        'RV_ISAR_Path:ISARLOSlopeMismatch', '本振与回波的斜率相对偏差超过 1e-9。');
end

lowerHz = max(echo.fL, lo.fL);
upperHz = min(echo.fH, lo.fH);
assert(upperHz > lowerHz, 'RV_ISAR_Path:ISARLONoOverlap', ...
    '本振和回波的频带交集必须具有正带宽。');
isPartialBand = ~isequal(lo, echo);
durationSec = echo.Tr;
if isPartialBand
    durationSec = (upperHz - lowerHz) / echo.kr;
end
waveform = struct('isPartialBand', isPartialBand, 'echo', echo, 'lo', lo, ...
    'deltaFHz', lo.fL - echo.fL, ...
    'overlapStartOffsetSec', (lowerHz - echo.fL) / echo.kr, ...
    'overlapDurationSec', durationSec, ...
    'effectiveCenterHz', (upperHz + lowerHz) / 2, ...
    'effectiveBandwidthHz', upperHz - lowerHz);
end

function chirp = parse_chirp(spec, c, echo)
errorId = 'RV_ISAR_Path:InvalidISARWaveform';
if ~isempty(echo)
    errorId = 'RV_ISAR_Path:InvalidISARLO';
end
assert(isstruct(spec) && isscalar(spec) && all(isfield(spec, {'fL','Tr'})) && ...
    is_positive_scalar(spec.fL) && is_positive_scalar(spec.Tr), errorId, ...
    '波形须为标量结构体，且 fL 和 Tr 必须为有限正实数。');
fL = double(spec.fL);
Tr = double(spec.Tr);
if ~isempty(echo) && (~isfield(spec, 'fH') || isempty(spec.fH))
    if fL == echo.fL && Tr == echo.Tr
        chirp = echo;
        return
    end
    spec.fH = fL + echo.kr * Tr;
end
assert(isfield(spec, 'fH') && is_positive_scalar(spec.fH) && double(spec.fH) > fL, ...
    errorId, '上扫频波形的 fH 必须为大于 fL 的有限实数。');
fH = double(spec.fH);
fc = (fH + fL) / 2;
chirp = struct('fL', fL, 'fH', fH, 'Tr', Tr, 'B', fH - fL, ...
    'kr', (fH - fL) / Tr, 'fc', fc, 'lambda', c / fc);
end

function tf = is_positive_scalar(value)
tf = isnumeric(value) && isscalar(value) && isreal(value) && isfinite(value) && value > 0;
end
