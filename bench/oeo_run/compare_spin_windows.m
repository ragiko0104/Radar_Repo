function compare_spin_windows(adcDir, outDir)
%COMPARE_SPIN_WINDOWS 对照纯自旋录波的慢时间窗和合肥实测数据。
%
% 功能说明
%   全记录校相和减复均值后，用公共库生成逐帧距离多普勒幅度图。
%   与已归档的 32 脉冲非重叠图在相同起点做逐像素核验。
% 输入参数
%   adcDir - 标量字符串，含全脉宽 Tukey 距离谱和 32 脉冲结果的目录
%   outDir - 标量字符串，含合肥实测 MAT 的独立输出目录
% 输出参数
%   无。逐条件保存幅度、时间（秒）、拍频（MHz）和相对距离（米）。
arguments
    adcDir (1,1) string
    outDir (1,1) string
end
if ~isfolder(fullfile(outDir,"views"))
    mkdir(fullfile(outDir,"views"))
end
p = load(fullfile(adcDir,'input.mat'));
assert(size(p.z,1)==5024 && all(abs(diff(p.tSec)-p.priSec)<1e-10) && all(abs(p.ref)>0))
base = load(fullfile(adcDir,'mean_removed.mat'));
keep = p.fMHz>=39.11-1e-7 & p.fMHz<=39.38+1e-7;
assert(isequal(p.fMHz(keep),base.freqMHz))
x = double(p.z(:,keep)).*conj(p.ref./abs(p.ref));
assert(all(isfinite(x),'all'))
x = x-mean(x,1);
for name = ["short","long","rect"]
    pulseCount = 80;
    if name=="short"
        pulseCount = 32;
    end
    q = spin_window_views(x,base.freqMHz,base.rangeM,p.priSec,pulseCount,8,name~="rect",p.refMHz);
    if name=="short"
        j = abs(base.dopplerHz)<=125;
        assert(isequal(q.dopplerHz,base.dopplerHz(j)))
        delta = max(abs(q.mag(:,:,1:4:end)-base.magnitude(j,:,:)),[],'all');
        fprintf('32 check 157 frames, max abs diff %g\n',delta)
        assert(delta<1e-4 && max(abs(q.tSec(1:4:end)-base.tSec))<1e-9)
    end
    write_views(outDir,name,q)
end
for n = [141,142,143,160,261]
    tag = string(n);
    a = load(fullfile(outDir,"Parameter@20251107-"+tag+".mat"));
    y = load(fullfile(outDir,"dso_LFM_freq_stitch@PDout@ALL@20251107-"+tag+".mat"),'YY');
    assert(a.Na==1000 && a.Ta==0.005 && a.Tr==1e-5 && a.DSO_fs==1e8 && a.fH-a.fL==6.2e9)
    v = double(y.YY(1:a.Na,1:round(a.Tr*a.DSO_fs)));
    assert(all(isfinite(v),'all'))
    fv = (0:3999)*a.DSO_fs/4000/1e6;
    w = fft(v-mean(v,2),4000,2)/size(v,2);
    gate = fv>27 & fv<36;
    refs = fv(gate);
    stable = w(:,gate);
    aligned = radar.phase_cmp(stable);
    [~,k] = max(mean(abs(stable).^2,1));
    correction = aligned(:,k)./stable(:,k);
    assert(all(abs(abs(correction)-1)<1e-8))
    [vmin,refIndex] = min(mean(abs(imag(aligned)),1));
    assert(vmin<1e-10)
    keep = fv>=22.5 & fv<=27.5;
    z = w(:,keep).*correction;
    f = fv(keep);
    r = (f-25)*1e6*299792458*a.Tr/(2*(a.fH-a.fL));
    q = spin_window_views(z-mean(z,1),f,r,a.Ta,16,8,false,refs(refIndex));
    write_views(outDir,"hf"+tag,q)
end
end

function write_views(folder,name,q)
%WRITE_VIEWS 保存独立复算。
% 功能说明
%   检查输出文件并记录幅度范围和参考位置。
% 输入参数
%   folder 和 name 是目录与结果名，q 为成像结构体。
% 输出参数
%   无，保存 MAT。
file = fullfile(folder,"views",name+".mat");
assert(~isfile(file))
fprintf('%s %d frames, ref %.6f MHz, max %.6g\n',name,numel(q.tSec),q.refMHz,max(q.mag,[],'all'))
save(file,'-struct','q','-v6')
end
