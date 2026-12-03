function [rvTotal, rvBaseband] = rcs_generate_rv_echo(target, radarState, wf, c, targetAmpRow)
%RCS_GENERATE_RV_ECHO 将六段稀疏实射频回波逐段下变频并累加到基带记录。
%
% 功能说明：
%   每发的每段在发射时刻查询散射表。仅分配一段射频缓冲，通过多相
%   抗混叠滤波器抽取，使用整条记录的时间原点对齐接收本振和抽样相位。
%
% 输入参数：
%   target - 1×1 struct，含 metadata.rcs 的刚体目标。
%   radarState - 1×1 struct，雷达位置 (m) 和速度 (m/s)。
%   wf - 1×1 struct，rvpath_derive_waveform 返回的六段波形参数。
%   c - 标量，传播速度 (m/s)。targetAmpRow - Na 元外部幅度，默认 1。
%
% 输出参数：
%   rvTotal、rvBaseband - Na×N complex double，wf.fs (Hz) 下的通带与基带记录。

if nargin < 5 || isempty(targetAmpRow), targetAmpRow = ones(1,wf.Na); end
validateattributes(targetAmpRow, {'numeric'}, {'vector','finite','numel',wf.Na});
validateattributes(c, {'numeric'}, {'scalar','real','finite','positive'});
cfg = target.metadata.rcs;
fsRf = cfg.rfSampleRateHz;
decim = round(fsRf / wf.fs);
assert(decim >= 1 && decim * wf.fs == fsRf, 'RV_ISAR_Path:InvalidRcsDecimation', ...
    '射频采样率必须是 RV 基带采样率的整数倍。');
assert(max(abs(wf.fc + [wf.f0_v(:); wf.f1_v(:)])) < fsRf/2, ...
    'RV_ISAR_Path:RcsTxAboveNyquist', 'RV 发射扫频必须位于射频奈奎斯特带内。');
rvBaseband = complex(zeros(wf.Na, wf.N));
options = struct('ReturnSparsePulses', true, 'CheckPriBounds', false, ...
    'IntraPulseModel', cfg.intraPulseModel, 'TimeScaleOptions', cfg.timeScaleOptions);
for p = 1:wf.Na
    for seg = 1:6
        delta = wf.delta_tau(seg);
        [gain, motion] = rcs_eval_aspect_gain(target, radarState, wf.slowTimeSec(p) + delta);
        motion.cMps = c;
        [samples, cols] = segment_baseband(cfg.dataset.frequencyHz, gain, motion, ...
            options, wf, seg, fsRf, decim);
        rvBaseband(p,cols) = rvBaseband(p,cols) + targetAmpRow(p) .* samples;
    end
end
rvTotal = rvBaseband .* exp(1j * 2*pi * wf.fc .* wf.fastTimeSec);
end

function [samples, cols] = segment_baseband(freq, gain, motion, options, wf, seg, fsRf, d)
% firstTx、first、base 均为相对帧起点的零基射频样点编号。
start = wf.delta_tau(seg) * fsRf;
firstTx = ceil(start);
offset = (firstTx-start)/fsRf;
f0 = wf.fc + wf.f0_v(seg);
f1 = wf.fc + wf.f1_v(seg);
request = struct('fsHz',fsRf, 'pulseWidthSec',wf.Tr, 'f0Hz',f0, 'f1Hz',f1);
if offset == 0
    request.txPulse = signal.LFM_wave(f0, f1, wf.Tr, 0, fsRf);
else
    t = (0:ceil((wf.Tr-offset)*fsRf)-1).' ./ fsRf + offset;
    request.txPulse = cos(2*pi .* (f0.*t + 0.5.*wf.k_v(seg).*t.^2));
end
[echo, info] = radar.echo_generate_rcs_lfm(freq, gain, motion, request, options);
first = firstTx + info.firstSample - 1;
last = firstTx + info.lastSample - 1;
% resample 默认 Kaiser FIR 的单侧支撑为 10 个输出样点，补零接收滤波尾迹。
guard = 10*d;
base = floor((first-guard)/d)*d;
cols = (max(0,base/d):min(wf.N-1,ceil((last+guard)/d))) + 1;
if isempty(cols), samples = []; return; end
mixed = complex(zeros(last+guard-base+1, 1));
tFast = (first:last).' ./ fsRf;
mixed(first-base+1:last-base+1) = 2 .* double(echo.pulses{1}) .* ...
    exp(-1j * 2*pi * wf.fc .* tFast);
low = resample(mixed, 1, d);
cols = cols(cols-base/d <= numel(low));
samples = low(cols-base/d).';
end
