function record = bench_mirror_synth(plan,label,folder)
%BENCH_MIRROR_SYNTH 从单脉冲描述生成带通道泄漏、反向混频和噪声的模拟示波器文件。
%
% 功能说明
%   在实际 64 GSa/s 射频时间轴上计算 14.8 GHz 附近电压。用编译出的
%   48/49 位频相、逐字辅助系数和原标定表。模拟响应独立于四相求解器。
% 输入参数
%   plan - 单根主波与 DAC0 辅助扫频计划。label - 采集标签。folder - 新输出目录。
% 输出参数
%   record - 采集文件名和相对于第一个样点的脉首时刻。
m = plan.meta;
assert(m.simulated,'mirror:Mode','Synthetic capture requires simulation mode.');
fs = 64000;
t = 45.35+(0:round(1.5*fs)-1)'/fs;
n = round(t*64000)/10;
lo = exp(2i*pi*(18000*t+rand));
main = plan.mainWords(:,2);
% Digital analytic signal in the first zone. Zone 2 is its conjugate at fs-d.
carrier = digital(main,n);
fo = double(main(3))+2^32*double(main(4));
df = double(main(5))+2^32*double(typecast(main(6),'int32'));
freq = (fo+df*(floor(n/16)*16+7.5))*6400/2^48;
idx = min(4096,1+floor(freq/.78125));
c1 = coeff(plan.cal(idx,2));
c0 = coeff(plan.cal(idx,1));
z1 = c1.*carrier;
z0 = complex(zeros(size(n)));
a = plan.aux;
if a.enabled
    use = n>=double(a.words(1)) & n<double(a.words(2));
    k = 1+floor((n(use)-double(a.words(1)))/16);
    z0(use) = coeff(a.coeff(k)).*digital(a.words,n(use));
end
% Static inverse LUT approximates the original through-path. An independent
% frequency-dependent image path and delay make a single scalar null imperfect.
delta = m.slopeMHzUs*(m.foldUs-t)-25;
through = z1./c1;
aux = z0./c0;
leak = .357*exp(-.035*delta).*exp(1i*(.42+.013*delta));
response = .37*exp(.055*delta).*exp(1i*(-.78-.012*delta));
lower = lo.*exp(-2i*pi*6400*t).*(through+.028*exp(.8i)*aux);
upper = lo.*(conj(through).*leak+conj(aux).*response);
voltage = .011*real(lower+upper+.018*exp(2i*pi*14800*t));
% Different acquisition phase and noise on each independent RF capture.
voltage = voltage + .00022*randn(size(t));
capture = struct('sampleRateHz',fs*1e6,'voltageV',single(voltage), ...
    'timeOriginSec',t(1)*1e-6,'channel',2,'simulated',true);
name = char(label+".mat");
save(fullfile(folder,name),'capture');
record = struct('label',char(label),'file',name,'pulseStartUs',-t(1));
end

function z = digital(w,n)
%DIGITAL 连续延拓编译后的 DDS 相位。
% 功能说明  输入为定点描述和以采样点为单位的时间，输出为单位相量。
f = double(w(3))+double(w(4))*2^32;
d = double(w(5))+double(typecast(w(6),'int32'))*2^32;
p = double(w(7))+double(w(8))*2^32;
z = exp(2i*pi*(p/2^49+n.*(f+.5*d*n)/2^48));
end

function c = coeff(w)
%COEFF 解析查表系数。
% 功能说明  输入打包 uint32 字，输出复数补偿。
c = double(bitshift(w,-16))/65536.*exp(2i*pi*double(bitand(w,65535))/65536);
end
