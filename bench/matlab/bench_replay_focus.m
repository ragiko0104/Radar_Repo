function state = bench_replay_focus(h,isCorner,focus,minPowerDb,robustAlignment)
%BENCH_REPLAY_FOCUS 将已校正的 100 µs 复距离像配准、相位补偿并形成距离多普勒像。
%
% 功能说明：
%   默认无人机使用迭代加权配准和目标距离窗内相邻复内积，角反使用插值峰。
%   复用 ISAR_Path 的物理分数格位移和方位 FFT，另存距离插值后的局部图。
% 输入参数：
%   h - N×1024 已做角反相位校正的复距离像。isCorner - 标量逻辑值。
%   focus - robust（默认）或 legacy。minPowerDb - 仅 legacy 使用，默认 −6 dB。
%   robustAlignment - 可选逻辑值，仅用于单独对照距离对齐，默认随 focus。
% 输出参数：
%   state - 含位移、配准诊断、相位因子、原始距离格和局部插值图的结构。
if nargin<3, focus = "robust"; end
if nargin<4, minPowerDb = -6; end
focus = lower(string(focus));
mustBeMember(focus,["robust","legacy"]);
if nargin<5, robustAlignment = focus=="robust"; end
validateattributes(isCorner,{'logical'},{'scalar'});
p = struct('rangeAlignmentMode',"FRACTIONAL",'rangeMigrationMode',"FFT2048_SINGLE", ...
    'focus',focus,'windowType',"HAMMING",'slowTimeZeroPaddingFactor',4,'rangeInterpolation',8);
[shift,registration] = bench_replay_register(h,isCorner,robustAlignment);
aligned = isarpath_align_profiles(h,p,shift);
center = size(h,2)/2+1;
if focus=="legacy"
    p.phaseCompensationMode = "VARIANCE_UNIT";
    p.phaseMinPowerDb = minPowerDb;
    p.phaseThreshold = 0.12;
    p.windowType = "NO";
    p.slowTimeZeroPaddingFactor = 8;
    [phased,factor,point] = isarpath_phase_compensate(aligned,p);
    assert(point.mode=="VARIANCE_UNIT" && point.valid,'bench:ReplayFocus','缺少可用特显点。');
elseif isCorner
    p.phaseCompensationMode = "CORNER_PEAK";
    assert(all(abs(aligned(:,center))>0),'bench:ReplayFocus','角反中心格无信号。');
    factor = exp(-1i*angle(aligned(:,center)));
    point = struct('mode',p.phaseCompensationMode,'valid',true,'referenceBin',center);
    phased = aligned.*factor;
else
    p.phaseCompensationMode = "ADJACENT_PROFILE";
    % 约 ±1.32 m，和原始 8 GHz 处理使用的 ±70 个距离单元对应。
    p.phaseBins = center+(-53:52);
    v = aligned(:,p.phaseBins);
    inner = sum(v(2:end,:).*conj(v(1:end-1,:)),2);
    vn = vecnorm(v,2,2);
    coh = abs(inner)./(vn(2:end).*vn(1:end-1));
    assert(all(isfinite(coh) & coh>eps),'bench:ReplayFocus','目标窗相邻复内积无效。');
    factor = exp(-1i*[0;cumsum(angle(inner))]);
    point = struct('mode',p.phaseCompensationMode,'valid',true,'referenceBin',[], ...
        'phaseCoherence',coh,'phaseIncrementRad',angle(inner));
    phased = aligned.*factor;
end
[image,ok] = isarpath_azimuth_fft(phased,p);
assert(ok,'bench:ReplayImage','成像失败。');
rangeM = (-512:511)*0.025;
cycles = (-size(image,1)/2:size(image,1)/2-1)/size(image,1);
% 在物理快时间末尾补零，先裁出 ±1.5 m 再做方位 FFT，保留原距离格矩阵。
q = p.rangeInterpolation;
fine = fft(ifft(phased,[],2),size(h,2)*q,2);
bins = -60*q:60*q;
fineHrrp = fine(:,512*q+1+bins);
fineRangeM = bins*0.025/q;
[fineImage,ok] = isarpath_azimuth_fft(fineHrrp,p);
assert(ok && max(abs(fineHrrp(:,1:q:end)-phased(:,center+(-60:60))),[],'all')< ...
    1e-8*max(abs(phased),[],'all'),'bench:ReplayInterpolation','距离插值检查失败。');
state = struct('h',h,'aligned',aligned,'shift',shift,'registration',registration,'phased',phased, ...
    'factor',factor,'point',point,'image',image,'rangeM',rangeM,'cycles',cycles,'p',p, ...
    'fineHrrp',fineHrrp,'fineRangeM',fineRangeM,'fineImage',fineImage);
end
