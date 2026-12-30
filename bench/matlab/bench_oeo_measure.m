function [row,view] = bench_oeo_measure(capture,originSec)
%BENCH_OEO_MEASURE 从 CH2 射频记录中定位 OEO 脉冲并量化定时、频率和相位。
%
% 功能说明：
%   全周期记录按 1 ms 环形定位。跟踪时按同一 AUX 坐标估计 17 个局部频率，
%   相位在固定坐标上计算，不按每次上升沿重对齐，不抹掉真实的相位变化。
% 输入参数：
%   capture - hil_dso_capture 输出，单通道、单次、WORD 原码，含波形头。
%   originSec - 首次定位的起点（s），省略或 NaN 表示本次只做环形定位。
% 输出参数：
%   row - 标量结构，含时延、脉宽、频率、相位与质量信息。
%   view - 标量结构，含降采样包络和局部频率点，供绘图使用。
arguments
    capture (1,1) struct
    originSec (1,1) double {mustBeReal} = NaN
end
survey = isnan(originSec);
dt = capture.xinc;
fs = 1/dt;
t0 = capture.timeOriginSec;
x = capture.rawWord;
assert(isa(x,'int16') && iscolumn(x) && capture.channel==2 && isfinite(t0) && ...
    isfinite(fs) && abs(fs/40e9-1)<1e-4 && capture.yinc>0 && ...
    any(strcmpi(capture.triggerSource,["AUX","EXT"])),'oeo:Header','须为 CH2 / AUX / 40 GSa/s WORD 原码。');
block = round(50e-9/dt);
step = block*dt;
if survey
    n = round(1e-3/step);
    assert(numel(x)>=n*block,'oeo:Short','全景不足一个 PRI。请检查采样率和存储深度。');
else
    n = floor(numel(x)/block);
    assert(isfinite(originSec) && n*step>=235e-6 && t0<=originSec-10e-6 && ...
        t0+numel(x)*dt>=originSec+210e-6,'oeo:Window','跟踪窗未覆盖预期脉冲，请检查示波器时基位置。');
end
% 每 50 ns 去直流算功率。分批转换以限制峰值内存。
p = zeros(n,1);
for first = 1:500:n
    last = min(n,first+499);
    a = reshape(double(x((first-1)*block+1:last*block)),block,[]);
    p(first:last) = var(a,1,1);
end
period = n*block;
if survey
    noise = median(p);
else
    noise = median([p(1:80);p(end-79:end)]);
end
s = sort(p);
high = s(round(0.90*n));
contrastDb = 10*log10(max(high,eps)/max(noise,1/12));
assert(contrastDb>=6,'oeo:NoPulse','包络对比度不足 6 dB，请检查 CH2 量程、衰减、输入和触发。');
nominal = round(200e-6/step);
u = min(1,max(0,(p-noise)/(high-noise)));
if survey, u = [u;u(1:nominal-1)]; end
acc = [0;cumsum(u)];
[~,idx] = max(acc(nominal+1:end)-acc(1:end-nominal));
% 在候选位置附近以局部信号功率的一半定义前后沿。允许真实脉宽偏离标称。
rise = edge_sample(x,period,(idx-1)*block,1,dt,survey,noise);
fall = edge_sample(x,period,(idx-1+nominal)*block,-1,dt,survey,noise);
widthUs = (fall-rise)*dt*1e6;
assert(widthUs>180 && widthUs<220,'oeo:Width','实测脉宽 %.4f us，请检查包络。',widthUs);
delay = t0+rise*dt;
if survey
    delay = mod(delay,1e-3);
    deltaNs = NaN;
else
    deltaNs = (delay-originSec)*1e9;
end
mask = mod((0:n-1)'*block+(block-1)/2-rise,period)<(fall-rise);
inside = median(p(mask));
outside = mean(max(p(~mask)-noise,0));
assert(inside>3*noise && outside<0.2*inside,'oeo:Ambiguous','脉冲内外功率不符，需检查漏脉冲、杂散或多脉冲。');
peak = double(max(abs(x)));
clipRisk = peak>=32500;
if isfield(capture,'clipRisk'), clipRisk = clipRisk || capture.clipRisk; end
rmsV = sqrt(max(inside-noise,0))*capture.yinc;
row = struct('delayUs',delay*1e6,'deltaNs',deltaNs,'widthUs',widthUs,'rmsV',rmsV, ...
    'contrastDb',contrastDb,'clipRisk',clipRisk,'startGHz',NaN,'endGHz',NaN,'slopeMHzUs',NaN, ...
    'centerMHz',NaN,'phaseDeg',NaN,'toneRatio',NaN,'maxFitErrorMHz',NaN,'rfValid',false);
view = struct('axisUs',(t0+((0:n-1)'*block+(block-1)/2)*dt)*1e6, ...
    'rmsV',sqrt(p)*capture.yinc,'gateUs',[],'freqGHz',[]);
if survey, return, end
gate = (20:10:180)';
f = zeros(size(gate));
phase = f;
ratio = f;
for k = 1:numel(gate)
    [f(k),phase(k),ratio(k)] = local_tone(x,dt,originSec+gate(k)*1e-6-t0);
end
view.gateUs = gate;
view.freqGHz = f/1e9;
fit = polyfit(gate,f/1e6,1);
row.slopeMHzUs = fit(1);
row.startGHz = polyval(fit,deltaNs/1000)/1000;
row.endGHz = polyval(fit,deltaNs/1000+widthUs)/1000;
row.maxFitErrorMHz = max(abs(polyval(fit,gate)-f/1e6));
row.centerMHz = f(9)/1e6;
row.phaseDeg = phase(9);
row.toneRatio = ratio(9);
row.rfValid = ~clipRisk && abs(row.slopeMHzUs-30)<3 && abs(row.startGHz-12)<0.5 && ...
    abs(row.endGHz-18)<0.5 && ratio(9)>0.55 && nnz(ratio>0.5)>=13 && row.maxFitErrorMHz<100;
end

function sample = edge_sample(x,n,guess,polarity,dt,wrap,noise)
%EDGE_SAMPLE 在局部功率的半高处插值。
% 功能说明：双向边沿均按从低至高搜索，先粗定位再在短窗细化。
% 输入参数：x 为整型列，n 为周期点数，guess 为零基预测位置，polarity 为 ±1，
%   dt 为秒，wrap 为是否允许折回，noise 为噪声功率（码值平方）。
% 输出参数：sample 为相对记录起点的零基样点，可带小数。
sample = guess;
for pass = 1:2
    spans = [12e-6 0.6e-6];
    widths = [50e-9 1e-9];
    block = round(widths(pass)/dt);
    half = round(spans(pass)/(block*dt));
    idx = round(sample)+polarity*(-half*block:half*block-1);
    if wrap
        idx = mod(idx,n);
    else
        assert(min(idx)>=0 && max(idx)<n,'oeo:Outside','脉冲移出跟踪窗口，请重新定位。');
    end
    p = var(reshape(double(x(idx+1)),block,[]),1,1);
    p = movmean(p,2*pass+1);
    plateau = median(p(end-floor(half/3):end));
    assert(plateau>noise*2,'oeo:EdgeLevel','上升或下降沿附近信号过弱，需检查包络。');
    mid = (plateau+noise)/2;
    j = find(p(1:end-1)<mid & p(2:end)>=mid);
    assert(~isempty(j),'oeo:Edge','找不到半功率边沿，请检查脉宽或重新定位。');
    [~,k] = min(abs(j-half));
    j = j(k);
    frac = (mid-p(j))/(p(j+1)-p(j));
    sample = round(sample)+polarity*((j-half-0.5+frac)*block-0.5);
end
end

function [hz,deg,rho] = local_tone(x,dt,centerSec)
%LOCAL_TONE 在固定触发坐标取局部斜率补偿谱。
% 功能说明：去除 1 µs 内的标称二次相位。复投影使用波形头的亚采样时标。
% 输入参数：x 为 WORD 列，dt 为样点间隔，centerSec 为距记录首点的秒数。
% 输出参数：局部频率 Hz、中心相位度数、归一化局部匹配度。
half = round(0.5e-6/dt);
k = round(centerSec/dt)+(-half:half)';
assert(k(1)>=0 && k(end)<numel(x),'oeo:Gate','固定分析窗越界。');
u = k*dt-centerSec;
win = 0.5+0.5*cos(pi*(-half:half)'/half);
v = double(x(k+1));
v = v-mean(v);
z = v.*win.*exp(-1i*pi*30e12*u.^2);
len = 2^nextpow2(2*numel(z));
spec = abs(fft(z,len));
[~,j] = max(spec(3:len/2-1));
j = j+2;
p = log(max(eps,spec(j-1:j+1)));
bin = j-1;
if p(3)-2*p(2)+p(1)<0, bin = signal.Peak_fit(j-2:j,p); end
hz = bin/(len*dt);
tone = sum(z.*exp(-2i*pi*hz*u));
deg = angle(tone)*180/pi;
rho = abs(tone)/sqrt(max(eps,0.5*sum(win)*sum(win.*v.^2)));
end
