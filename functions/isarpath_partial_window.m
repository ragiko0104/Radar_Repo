function [starts, fWindowHz, loStartSec] = isarpath_partial_window(cfg, prior, pulseTimeSec, p, nBeat)
%ISARPATH_PARTIAL_WINDOW 计算异带宽去斜各脉冲的实际采样起点与窗首回波频率。
%
% 功能说明：
%   统一 G2、G3 和先验相位的时间基准，检查回波、本振和接收窗的采样交集。
%   缺省、本振为空或同波形时返回空数组，由调用方保留原处理路径。
%
% 输入参数：
%   cfg, prior - 标量结构，分别为波形与单目标先验，时延单位 s，速度单位 m/s。
%   pulseTimeSec - Na×1 double，各脉冲绝对慢时间 (s)。
%   p - 标量结构，含截窗长度、前沿余量 (样点) 和本振跟踪模式。
%   nBeat - 可选标量 double，实际拍频记录长度 (样点)，默认不限制。
%
% 输出参数：
%   starts - Na×1 double，示波器一基截窗起点。
%   fWindowHz - Na×1 double，按恒速先验计算的窗首回波频率 (Hz)。
%   loStartSec - Na×1 double，计入本振附加时延后的实际起点 (s)。

starts = [];
fWindowHz = [];
loStartSec = [];
if ~isfield(cfg,'lo') || isempty(cfg.lo), return; end
w = isarpath_resolve_waveform(cfg);
if ~w.isPartialBand, return; end
if nargin < 5 || isempty(nBeat), nBeat = Inf; end

dt = pulseTimeSec(:) - prior.epochSec;
if isfield(prior,'loStartSecPerPulse') && ~isempty(prior.loStartSecPerPulse)
    loStartSec = prior.loStartSecPerPulse(:);
    validateattributes(loStartSec,{'numeric'},{'finite','real','numel',numel(dt)});
else
    loStartSec = prior.loStartSec + zeros(size(dt));
    if p.loTrackingMode ~= "FIXED_FIRST_PULSE"
        loStartSec = loStartSec + 2 * prior.velocityMps * dt / cfg.propagationSpeed;
        if p.loTrackingMode == "MOVING_QUANTIZED_400MHZ"
            loStartSec = round(loStartSec*p.loQuantizationHz)/p.loQuantizationHz;
        end
    end
end
if isfield(prior,'tauRefSec'), loStartSec = loStartSec + prior.tauRefSec; end
fs = cfg.fs_scope;
starts = ceil(loStartSec * fs) + 1 - p.timeMarginSamples;
winSec = (starts - 1) / fs;
if ~isfield(cfg,'echoMode') || ~strcmpi(cfg.echoMode,'stopAndGo')
    dt = dt + winSec;
end
arrivalSec = 2 * (prior.rangeM + prior.velocityMps * dt) / cfg.propagationSpeed;
if isfield(prior,'tauTxSec'), arrivalSec = arrivalSec + prior.tauTxSec; end
first = max(starts - 1, ceil(max(loStartSec,arrivalSec)*fs));
stop = min(starts - 1 + p.timeWindowSamples, ceil(min(loStartSec+w.lo.Tr,arrivalSec+cfg.Tr)*fs));
assert(all(max(0,first) < min(nBeat,stop)), 'RV_ISAR_Path:NoPartialBandOverlap', ...
    '异带宽回波、本振和接收窗之间至少一发没有公共采样点。');
fWindowHz = cfg.fL + cfg.kr * (winSec - arrivalSec);
end
