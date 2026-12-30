function plan = bench_mirror_plan(base,weight)
%BENCH_MIRROR_PLAN 把复权重编译为 DAC0 的局部上扫、定点幅相和 16 点字包络。
%
% 功能说明
%   基准始终保留原双通道描述和 LUT。辅助段以脉首为原点，使用 DAC1 的数字上扫
%   和 DAC0 的补偿表。输出为离线描述及逐字校正量，未假定新版寄存器布局。
% 输入参数
%   base - bench_mirror_compile 输出的单脉冲结构。
%   weight - 数字域相对复系数，幅度不得超过标定上限。
% 输出参数
%   plan - 单脉冲结构，aux.words 为 8×1 uint32，aux.coeff 每个有效字一项。
arguments
    base (1,1) struct
    weight (1,1) double {mustBeFinite}
end
m = base.meta;
assert(abs(weight)<=m.maxAuxGain+1e-12,'mirror:Overdrive','Auxiliary gain exceeds the limit.');
g = min(round(abs(weight)*65536),floor(m.maxAuxGain*65536))/65536;
phaseCode = mod(round(angle(weight)*65536/(2*pi)),65536);
w = base.mainWords(:,2);
w(1:2) = uint32(m.gateSamples(:));
% Add only the constant phase rotation to the 49-bit cosine origin.
p = mod(double(w(7))+double(w(8))*2^32+phaseCode*2^33,2^49);
w(7:8) = uint32([mod(p,2^32);floor(p/2^32)]);
n = (m.gateSamples(1):16:m.gateSamples(2)-1).';
k = n+7.5;
f0 = double(w(3))+2^32*double(w(4));
df = double(w(5))+2^32*double(typecast(w(6),'int32'));
digitalMHz = (f0+df*k)*6400/2^48;
idx = floor(digitalMHz/.78125)+1;
assert(all(idx>=1 & idx<=4096) && all(diff(idx)>=0),'mirror:Index','Invalid auxiliary LUT addresses.');
lut = base.cal(idx,1);
edge = min(k-m.gateSamples(1)+.5,m.gateSamples(2)-.5-k);
env = .5-.5*cos(pi*min(1,edge/m.rampSamples));
amplitude = round(double(bitshift(lut,-16)).*g.*env);
assert(all(amplitude>=0 & amplitude<=65535),'mirror:Amplitude','DAC0 auxiliary clipping.');
coeff = bitor(bitshift(uint32(amplitude),16),bitand(lut,65535));
if g==0
    w(:) = 0;
    coeff(:) = 0;
end
aux = struct('enabled',g>0,'dac',0,'words',w,'coeff',coeff,'gain',g, ...
    'phaseCode',phaseCode,'phaseDeg',phaseCode*360/65536,'wordStartSample',n, ...
    'digitalMHz',digitalMHz,'lutIndex',idx);
plan = base;
plan.aux = aux;
end
