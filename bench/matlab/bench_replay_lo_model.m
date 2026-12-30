function [lo,metrics] = bench_replay_lo_model(modelFile,folder)
%BENCH_REPLAY_LO_MODEL 从 .1 编译字重建双 DAC 本振在 RF 时窗内的实波形。
%
% 功能说明：
%   按每个描述符的局部时钟解码频率、斜率和相位。按标定模型 H 与
%   量化 LUT 估计稳态复增益，假设带通重建理想，忽略换路瞬态和抖动。
% 输入参数：
%   modelFile - 实际 18 GHz 机箱的 chassis18_H.mat 路径。
%   folder - 写入离线编译字、时延表和模型统计的目录。
% 输出参数：
%   lo - 6400000×1 single，64 GSa/s，已将时轴原点移至 AWG 回波起点。
%   metrics - 时延、相位误差与理想拍频等标量统计。
a = load(modelFile,'calibration');
c = a.calibration;
s = c.sweep;
[waves,cal,frameWords,dacWords,delaysUs] = multilfm.compileSingleLfm18(modelFile,65-50/60);
assert(frameWords==400000 && isequal(size(delaysUs),[32 10]) && ...
    all(abs(delaysUs-(delaysUs(1)+(0:9)*10))<1e-10,'all'));
save(fullfile(folder,'dds_compiled.mat'),'waves','cal','frameWords','dacWords','delaysUs','modelFile');
writematrix(delaysUs,fullfile(folder,'dds_delays_us.csv'));
fs = s.sampleRateHz;
ratio = 10;
n = 640000*ratio;
lo = zeros(n,1,'single');
phaseError = zeros(n,1,'single');
gain = zeros(n,1,'single');
lut = reshape(cal,4096,2);
scale = min(abs(vertcat(c.H{:})));
for ch = 1:2
    signRf = s.orientation(ch);
    origin = s.originHz(ch);
    f = c.frequencyHz{ch}(:);
    h = c.H{ch}(:);
    amp = double(bitshift(lut(:,ch),-16))/65536;
    phi = double(bitand(lut(:,ch),65535))/65536*2*pi;
    for j = 0:9
        w = dacWords(j*8+(1:8),ch);
        if w(2)==0, continue, end
        f0 = (double(w(3))+double(w(4))*2^32)/2^48;
        df = (double(w(5))+double(typecast(w(6),'int32'))*2^32)/2^48;
        p0 = (double(w(7))+double(w(8))*2^32)/2^49;
        u = (double(w(1))*ratio:double(w(2))*ratio-1)'/ratio;
        idx = round((j*64000+u)*ratio)+1;
        t = (idx-1)/(fs*ratio);
        fd = f0+df*u;
        % DAC 最后一个样点已到达端频，连续延拓的末 9 个 RF 样点允许小于一个步长的越界。
        assert(all(fd>=-abs(df)-1e-10 & fd<=0.5+abs(df)+1e-10) && all(gain(idx)==0));
        rf = origin+signRf*fd*fs;
        base = origin*t+signRf*(p0+u.*(f0+0.5*df*u));
        ideal = s.startHz*t+0.5*s.slopeHzPerS*t.^2;
        err = base-ideal;
        assert(max(abs(err-round(err)))<1e-5,'bench:ReplayPhase','DDS 描述字解码相位不连续。');
        % 频率查表按最近的 0.78125 MHz 频格，H 在测得的频点间插值。
        b = min(4096,max(1,floor(abs(fd)*8192)+1));
        fq = min(max(rf,f(1)),f(end));
        mag = amp(b).*exp(interp1(f,log(abs(h)),fq))/scale;
        residual = signRf*phi(b)+interp1(f,unwrap(angle(h)),fq);
        gain(idx) = mag;
        phaseError(idx) = angle(exp(1i*residual));
        lo(idx) = mag.*cos(2*pi*base+residual);
    end
end
assert(all(gain>0) && all(isfinite(lo)));
seam = s.segmentSamples(1,1)*ratio;
advance = round((65-delaysUs(1))*64000);
lo = [lo(advance+1:end);zeros(advance,1,'single')];
metrics = struct('startUs',delaysUs(1),'slopeHzPerSec',s.slopeHzPerS, ...
    'nominalBeatHz',s.slopeHzPerS*advance/64e9,'overlapUs',(n-advance)/64000, ...
    'seamUs',seam/64000,'seamResidualStepDeg',double(phaseError(seam+1)-phaseError(seam))*180/pi, ...
    'phaseRmsDeg',sqrt(mean(double(phaseError).^2))*180/pi, ...
    'gainRmsDb',sqrt(mean((20*log10(double(gain))).^2)));
writelines(string(jsonencode(metrics)),fullfile(folder,'lo_model.json'),'Encoding','UTF-8');
end
