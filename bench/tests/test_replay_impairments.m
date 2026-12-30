function stats = test_replay_impairments(root,snrDb,jitterPs,useRipple)
%TEST_REPLAY_IMPAIRMENTS 对整轮模拟拍频加噪声、通带起伏和相对时延抖动。
%
% 功能说明：
%   在采样后的解析差频上做一阶小延迟近似。每个 PRI 独立改变相对时延，
%   按瞬时 RF 频率换算相位，不移动包络。此处的扰动只是假设，不代表实测。
% 输入参数：
%   root - replay simulate 结果。snrDb - 无人机有效窗总功率与附加噪声功率比。
%   jitterPs - 相对时延的标准差，单位 ps。
%   useRipple - 是否叠加 ±1 dB 和 ±10° 的固定通带起伏，默认 true。
% 输出参数：
%   stats - 处理结果以及相对理想参考图的线性幅度相关性。
if nargin<4, useRipple = true; end
validateattributes(useRipple,{'logical'},{'scalar'});
validateattributes(snrDb,{'double'},{'scalar','real','finite','>=',0});
validateattributes(jitterPs,{'double'},{'scalar','real','finite','>=',0,'<=',500});
root = string(root);
src = fullfile(root,'rf');
summary = jsondecode(fileread(fullfile(root,'comparison.json')));
q = jsondecode(fileread(fullfile(src,'replay_plan.json')));
assert(strcmp(q.source,'simulation') && ~q.laserConfirmed && strcmp(q.sid,'SIM_rf'));
label = "stress_"+snrDb+"dB_"+jitterPs+"ps";
if ~useRipple, label = label+"_flat"; end
dest = fullfile(root,label);
assert(~isfolder(dest),'bench:ReplayExists','请使用新参数或新结果目录。');
mkdir(dest);
mkdir(fullfile(dest,'rx'));
for name = ["slots.csv","cpi_index.csv","rx/events.csv"]
    copyfile(fullfile(src,name),fullfile(dest,name));
end
slots = readtable(fullfile(src,'slots.csv'),'TextType','string');
b = load(fullfile(root,'beat.mat'),'rfIf','metrics');
g = RandStream('mt19937ar','Seed',20261225);
jitter = jitterPs*1e-12*randn(g,576,1);
t = (0:19999)'/200e6;
f = 12e9+b.metrics.slopeHzPerSec*t;
ripple = 10.^(cos(2*pi*t/21e-6)/20).*exp(1i*deg2rad(10)*sin(2*pi*t/32e-6));
if ~useRipple, ripple(:) = 1; end
q.useRipple = useRipple;
sigma = sqrt(mean(double(b.rfIf(301:19500,23:end)).^2,'all'))*10^(-snrDb/20);
q.sid = "SIM_"+label;
q.snrDb = snrDb;
q.jitterPs = jitterPs;
q.noiseSeed = 20261225;
q.noiseRmsCodes = sigma*q.adcGain;
q.adcPeakCode = 0;
fid = fopen(fullfile(dest,'rx','adc.i16le'),'w','ieee-le');
assert(fid>=0);
guard = onCleanup(@()fclose(fid));
for k = 1:18
    j = find(slots.cpi==k);
    x = hilbert(double(b.rfIf(:,slots.wave(j))));
    x = real(x.*ripple.*exp(2i*pi*f*jitter(j).'));
    buf = q.noiseRmsCodes*randn(g,200000,32,'single');
    buf(13001:33000,:) = buf(13001:33000,:)+q.adcGain*x;
    buf = round(buf/q.quantumCodes)*q.quantumCodes;
    q.adcPeakCode = max(q.adcPeakCode,double(max(abs(buf),[],'all')));
    assert(all(isfinite(buf),'all') && q.adcPeakCode<32767 && fwrite(fid,buf,'int16')==6400000);
end
clear guard
writelines(string(jsonencode(q)),fullfile(dest,'replay_plan.json'),'Encoding','UTF-8');
focus = "legacy";
minDb = -6;
if isfield(summary.ideal,'focus'), focus = string(summary.ideal.focus); end
if isfield(summary.ideal,'minPowerDb'), minDb = summary.ideal.minPowerDb; end
stats = bench_replay_eval(dest,minDb,true,focus);
a = load(fullfile(stats.folder,'uav.mat'),'image','cycles','rangeM');
b = load(fullfile(summary.ideal.folder,'uav.mat'),'image');
r = corrcoef(a.image(:),b.image(:));
stats.imageCorr = r(1,2);
[~,pk] = max(a.image(:));
[j,k] = ind2sub(size(a.image),pk);
stats.peakRangeM = a.rangeM(k);
stats.peakCycles = a.cycles(j);
stats.useRipple = useRipple;
stats.snrDb = snrDb;
stats.jitterPs = jitterPs;
writelines(string(jsonencode(stats)),fullfile(dest,'stress.json'),'Encoding','UTF-8');
fprintf('Stress %g dB %g ps | corr %.8f | peak %.3f m %.5f cycles/segment\n', ...
    snrDb,jitterPs,stats.imageCorr,stats.peakRangeM,stats.peakCycles);
end
