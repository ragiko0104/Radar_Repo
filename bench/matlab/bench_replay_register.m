function [shift,diag] = bench_replay_register(h,isCorner,robust)
%BENCH_REPLAY_REGISTER 估计每段距离偏移，保持分散强点的相对位置。
% 功能说明：
%   角反用过采样单峰。扩展目标用跨 1 至 4 段的复相关和加权最小二乘。
% 输入参数：
%   h - N×1024 complex double，已校正的复距离像。isCorner - 角反标志。
%   robust - 可选，默认 true，全部段对稳健回归。false 保留旧版相邻路径筛选。
% 输出参数：
%   shift - N×1 double，向左移动的距离单元数。diag - 峰位和相关诊断。
if nargin<3, robust = true; end
validateattributes(robust,{'logical'},{'scalar'});
[n,m] = size(h);
assert(n>=5 && m==1024 && all(isfinite(h),'all'));
b = ifft(h,[],2);
q = 4;
[pk,pos] = peak_grid(abs(fft(b,q*m,2)));
diag.peakBin = (pos-1)/q-m/2;
diag.peak = pk;
if isCorner
    diag.mode = "interpolated_peak";
    shift = diag.peakBin;
    return
end
basis = speye(n);
A = cell(4,1);
y = cell(4,1);
weights = cell(4,1);
diag.pairs = zeros(4,2);
for lag = 1:4
    rows = 1:n-lag;
    % DFT 的物理快时间原点为 0，故在乘积尾部补零。
    cc = abs(fft(b(rows+lag,:).*conj(b(rows,:)),m*q,2))*m;
    [mag,location] = peak_grid(cc);
    delta = mod((location-1)/q+m/2,m)-m/2;
    rho = mag./(vecnorm(h(rows+lag,:),2,2).*vecnorm(h(rows,:),2,2));
    if lag==1
        path = [0;cumsum(delta)];
        diag.adjacentRho = rho;
        diag.adjacentDelta = delta;
    end
    % 旧版要求与相邻段累计路径相差不到一格，稳健模式保留全部段对。
    dif = basis(rows+lag,:)-basis(rows,:);
    keep = robust | abs(delta-dif*path)<1;
    diag.pairs(lag,:) = [nnz(keep),numel(keep)];
    A{lag} = dif(keep,2:end);
    y{lag} = delta(keep);
    weights{lag} = rho(keep).^2;
end
lhs = vertcat(A{:});
rhs = vertcat(y{:});
w = vertcat(weights{:});
W = spdiags(w,0,numel(w),numel(w));
estimated = (W*lhs)\(w.*rhs);
diag.mode = "adjacent_gate";
diag.radiiBins = [];
if robust
    diag.mode = "irls";
    diag.radiiBins = [4 2 1 0.5 0.25 0.25 0.25 0.25];
    % 每轮降低与其它段对矛盾的位移权重，避免相邻单个弱相关峰决定后半段的对齐。
    for radius = diag.radiiBins
        res = lhs*estimated-rhs;
        v = w./sqrt(1+(res/radius).^2);
        R = spdiags(v,0,numel(v),numel(v));
        estimated = (R*lhs)\(v.*rhs);
    end
    % v 为方程行乘子，平方后才是该轮最小二乘目标的实际权重。
    [to,~] = find(lhs.'>0);
    to = to+1;
    from = to-repelem((1:4)',diag.pairs(:,1));
    diag.residualBins = lhs*estimated-rhs;
    diag.outlierCount = nnz(abs(diag.residualBins)>1);
    diag.edgeTable = table(from,to,rhs,sqrt(w),res,1./(1+(res/radius).^2),diag.residualBins, ...
        'VariableNames',{'fromSegment','toSegment','deltaBins','rho','priorResidualBins', ...
        'lastWeightRatio','finalResidualBins'});
end
shift = [0;estimated];
shift = shift+median(diag.peakBin-shift);
diag.fitRmsBins = sqrt(mean((lhs*estimated-rhs).^2));
assert(all(abs(shift)<m/2-80),'距离偏移超过保护区。');
end

function [value,where] = peak_grid(a)
%PEAK_GRID 对每行循环相关峰做三点抛物线插值。
[value,j] = max(a,[],2);
[n,m] = size(a);
row = (1:n).';
left = a(sub2ind([n,m],row,mod(j-2,m)+1));
right = a(sub2ind([n,m],row,mod(j,m)+1));
den = left-2*value+right;
assert(all(den<0),'相关峰无效。');
d = 0.5*(left-right)./den;
where = j+d;
value = value-0.25*(left-right).*d;
end
