function out = isar_fit_joint_cone_tracks(obs, cfg)
%ISAR_FIT_JOINT_CONE_TRACKS 对实测尖端和离轴轨迹联合拟合距离及多普勒。
%
% 功能说明
%   固定已关联的实测峰，用阻尼高斯牛顿法优化带稳健权重的距离与多普勒残差。
%   同一时刻的多个点共享轴姿态、频率与转动臂长。验证区间不进入优化。
% 输入参数
%   obs - 标量结构体，由 associate_field.py 生成，含轨迹、训练掩码和初始值。
%   cfg - 可选标量结构体，leverPriorM 和 leverStdM 控制尺寸先验，单位 m。
% 输出参数
%   out - 参数、预测曲线、关联峰残差、留出命中数、错时基线和运动频率候选。
if nargin<2
    cfg = struct();
end
if ~isfield(cfg,'leverPriorM')
    cfg.leverPriorM = .50;
end
if ~isfield(cfg,'leverStdM')
    cfg.leverStdM = .15;
end
validateattributes(cfg.leverPriorM,{'double'},{'scalar','finite','positive'})
validateattributes(cfg.leverStdM,{'double'},{'scalar','finite','positive'})
t = double(obs.t(:));
train = logical(obs.train(:));
orders = double(obs.orders(:));
mode = char(obs.mode);
assert(numel(train)==numel(t) && all(diff(t)>0) && nnz(train)>=20)
assert(isequal(size(t),size(obs.r),size(obs.fd)) && size(obs.body,2)==3)
pairs = double(obs.pairs);
assert(size(pairs,2)==5 && all(isfinite(pairs),'all'))
[ok, loc] = ismember(pairs(:,1),t);
assert(all(ok) && all(train(loc)))
col = pairs(:,5)+1;
assert(all(col>=2 & col<=size(obs.body,1)+1))
idx = sub2ind([numel(t),size(obs.body,1)+1],loc,col);
assert(numel(unique(idx))==numel(idx))
x = [double(obs.g);double(obs.h);cfg.leverPriorM;obs.v(:);reshape(obs.body',[],1)];
active = true(size(x));
if strcmp(mode,'N')
    active([1 3 4]) = false;
end
if isempty(pairs)
    active([2 3]) = false;
end
use = find(active);

low = -inf(size(x));
high = inf(size(x));
low(1:4) = [x(1)-.09;x(2)-.09;.32;x(4)-.05];
high(1:4) = [x(1)+.09;x(2)+.09;.85;x(4)+.05];
[x,cost,first] = isar_solve_field_robust(@residual,x,use,low,high);
[r, fd, p] = isar_project_joint_cone(t,x,mode,orders);
p.mode = mode;
p.x = x;
p.orders = orders;
p.firstCost = first;
p.cost = cost;
p.nTrain = nnz(train);
p.nTest = nnz(~train);
p.axisRangeM = max(r(:,1))-min(r(:,1));
p.fundamentalM = 0;
if ~isempty(orders)
    p.fundamentalM = hypot(x(5),x(5+numel(orders)));
end
p.rawTipRangeM = obs.r;
p.rawTipHz = obs.fd;
p.harmonics = obs.harmonics;
p.t = t;
p.rangeM = r;
p.fdHz = fd;
p.tipMadM = median(abs(obs.r(train)-r(train,1)));
p.tipMadHz = median(abs(obs.fd(train)-fd(train,1)));
if strcmp(mode,'N')
    p.tipMadM = NaN;
    p.tipMadHz = NaN;
end
p.sideMadM = median(abs(pairs(:,2)-r(idx)));
p.sideMadHz = median(abs(pairs(:,3)-fd(idx)));
p.associated = pairs;
p.spinHz = NaN;
p.branch = 'no_side';
if ~isempty(pairs)
    if abs(p.spinRawHz) < .08
        p.branch = 'no_resolved_spin';
    elseif p.spinRawHz > .08
        p.branch = 'co_rotating_candidate';
        p.spinHz = p.spinRawHz;
    else
        p.branch = 'ambiguous_sign';
    end
end
p.hits = 0;
p.wrong = zeros(1,7);
p.dual = 0;
p.held = zeros(0,6);
if ~isempty(pairs) && any(~train)
    % Only side phase is rotated in the control. The tip prediction,
    % actual measurement times and unobserved frames are identical.
    for k = 0:7
        shift = k*pi/4;
        rot = [1 0 0;0 cos(shift) -sin(shift);0 sin(shift) cos(shift)];
        v = x;
        v(end-3*size(p.bodyM,1)+1:end) = reshape(rot*p.bodyM',[],1);
        [rr, dd] = isar_project_joint_cone(t,v,mode,orders);
        [hits,dual,rows] = evaluate(t,~train,obs.peaks,rr,dd);
        if k==0
            p.hits = hits;
            p.dual = dual;
            p.held = rows;
        else
            p.wrong(k) = hits;
        end
    end
end
out = p;

    function res = residual(z)
        [y, u] = isar_project_joint_cone(t,z,mode,orders);
        res = [(z(3)-cfg.leverPriorM)/cfg.leverStdM; ...
            (y(idx)-pairs(:,2))/.012; (u(idx)-pairs(:,3))/6];
        if ~strcmp(mode,'N')
            res = [res; (y(train,1)-obs.r(train))/.010; (u(train,1)-obs.fd(train))/1.2];
        end
    end
end

function [hits,dual,rows] = evaluate(t, test, pk, r, d)
rows = zeros(0,6);
dual = 0;
for j = find(test)'
    a = pk(pk(:,1)==t(j),:);
    if isempty(a)
        continue
    end
    m = ((a(:,2)-r(j,2:end))/.027).^2 + ((a(:,3)-d(j,2:end))/12).^2;
    count = 0;
    while min(m,[],'all')<=1
        [~,n] = min(m,[],'all');
        [i,k] = ind2sub(size(m),n);
        rows(end+1,:) = [t(j),k,a(i,2:3),r(j,k+1),d(j,k+1)]; %#ok<AGROW>
        count = count+1;
        m(i,:) = inf;
        m(:,k) = inf;
    end
    dual = dual+(count>=2);
end
hits = size(rows,1);
end
