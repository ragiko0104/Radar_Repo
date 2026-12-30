function dac = bench_mirror_samples(plan)
%BENCH_MIRROR_SAMPLES 从单脉冲计划生成两路归一化实数 DDS 参考样点。
%
% 功能说明
%   采样率 6.4 GSa/s。按 48/49 位频相字和每 16 点一项的系数重建。
%   参考采用余弦数学值，不假设新版正弦 ROM、舍入或输出接口的位宽。
% 输入参数
%   plan - bench_mirror_plan 输出的单个计划。
% 输出参数
%   dac - 640000×2 single，列依次为 DAC0、DAC1，时间从本振脉首开始。
dac = zeros(640000,2,'single');
for ch = 1:2
    d = plan.mainWords(:,ch);
    n = double(d(1)):double(d(2))-1;
    f0 = double(d(3))+double(d(4))*2^32;
    df = double(d(5))+double(typecast(d(6),'int32'))*2^32;
    mid = min(double(d(2))-1,max(double(d(1)),floor(n/16)*16+7.5));
    addr = 1+floor(abs(f0+df*mid)*8192/2^48);
    coeff = plan.cal(min(addr,4096),ch);
    dac(n+1,ch) = channel(d,n(:),coeff);
end
a = plan.aux;
if a.enabled
    n = (double(a.words(1)):double(a.words(2))-1).';
    assert(n(end)<double(plan.mainWords(1,1)) && numel(n)==16*numel(a.coeff), ...
        'mirror:Overlap','Auxiliary and normal DAC0 must not overlap.');
    dac(n+1,1) = channel(a.words,n,repelem(a.coeff,16));
end
assert(all(isfinite(dac) & abs(dac)<=1,'all'),'mirror:Samples','Invalid sample amplitudes.');
end

function y = channel(d,n,c)
%CHANNEL 按共同样点原点计算有效区间。
% 功能说明  输入为单个描述、样点下标列和幅相字列。输出为实数样点列。
f = double(d(3))+double(d(4))*2^32;
df = double(d(5))+double(typecast(d(6),'int32'))*2^32;
p = double(d(7))+double(d(8))*2^32;
% Use bitwise doubling to preserve all phase bits before the cosine.
phase = mod(p+product(n,mod(2*f+product(n,df),2^49)),2^49);
y = (double(bitshift(c,-16))/65536).*cos(2*pi*(phase/2^49+double(bitand(c,65535))/65536));
end

function p = product(n,x)
%PRODUCT 精确计算模 2^49 整数乘积。
% 功能说明  输入为非负采样序号及有符号整数因子，输出为 49 位余数。
p = zeros(size(n));
x = mod(x,2^49);
for b = 1:20
    p = mod(p+mod(n,2).*x,2^49);
    x = mod(2*x,2^49);
    n = floor(n/2);
end
end
