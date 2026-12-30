function q = spin_window_views(x,f,r,pri,n,hop,hannOn,ref)
%SPIN_WINDOW_VIEWS 提取慢时间窗，恢复归一化前的相干幅度。
% 功能说明
%   用 Parseval 恒等式恢复幅度并独立核对零多普勒。
% 输入参数
%   x 为脉冲×距离复矩阵，f、r 为拍频及距离向量，pri 单位秒
%   n、hop 为脉冲数与步长，hannOn 为逻辑标量，ref 为参考拍频（MHz）
% 输出参数
%   q 为包含实测幅度和物理坐标的结构体。
assert(numel(f)==size(x,2) && all(diff(r)>0))
win = ones(n,1);
kind = 'NO';
if hannOn
    win = hanning(n);
    kind = 'HANNING';
end
nFft = 512;
if n==80
    nFft = 640;
elseif n==16
    nFft = 128;
end
fd = (-nFft/2:nFft/2-1)/(nFft*pri);
j = abs(fd)<=125;
first = 0:hop:size(x,1)-n;
mag = zeros(nnz(j),numel(f),numel(first),'single');
for k = 1:numel(first)
    s = x(first(k)+(1:n),:);
    shape = radar.ISAR_imaging(s,nFft/n,kind);
    value = shape*sqrt(nFft*sum(abs(win.*s).^2,'all')/sum(shape.^2,'all'))/sum(win);
    assert(max(abs(value(nFft/2+1,:)-abs(sum(win.*s,1))/sum(win)))<1e-8)
    mag(:,:,k) = single(value(j,:));
end
q = struct('mag',mag,'tSec',(first+(n-1)/2)*pri,'freqMHz',f,'rangeM',r,'dopplerHz',fd(j), ...
    'priSec',pri,'n',n,'hop',hop,'refMHz',ref,'kind',kind,'stdAmp',std(x,1,1));
end