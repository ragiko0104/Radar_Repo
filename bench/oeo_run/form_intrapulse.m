function form_intrapulse(root,baseline)
%FORM_INTRAPULSE 比较同一录波不同脉内误差校正方法的 80 脉冲滑窗像。
% 功能说明
%   按上一轮的相位基准和全长复均值去静态，调用相同成像函数，逐像素核对基线。
% 输入参数
%   root - 标量字符串，包含各方法复距离谱的服务器目录
%   baseline - 标量字符串，上一轮 80 脉冲 Hann 结果路径
% 输出参数
%   无。保存幅度、脉冲时序和坐标轴。
arguments
    root (1,1) string
    baseline (1,1) string
end
a = load(baseline);
assert(a.n==80 && a.hop==8 && strcmp(a.kind,'HANNING'))
for key = ["raw","mask","phase","equal","mild","other"]
    p = load(fullfile(root,key+"_profile.mat"));
    sel = p.fMHz>=39.11-1e-7 & p.fMHz<=39.38+1e-7;
    assert(isequal(p.fMHz(sel),a.freqMHz) && p.refMHz==a.refMHz && p.priSec==a.priSec)
    z = double(p.z(:,sel));
    assert(all(isfinite(z),'all') && size(z,1)==5024)
    q = spin_window_views(z-mean(z,1),a.freqMHz,a.rangeM,p.priSec,80,8,true,p.refMHz);
    assert(isequal(q.dopplerHz,a.dopplerHz) && isequal(q.tSec,a.tSec))
    if key=="raw"
        diffMax = max(abs(q.mag-a.mag),[],'all');
        fprintf('raw max error %.8g\n',diffMax)
        assert(diffMax<1e-5)
    end
    file = fullfile(root,key+".mat");
    assert(~isfile(file))
    fprintf('%s %d frames, max %.6f\n',key,numel(q.tSec),max(q.mag,[],'all'))
    save(file,'-struct','q','-v6')
end
end