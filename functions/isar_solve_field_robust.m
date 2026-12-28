function [x,cost,first] = isar_solve_field_robust(residual, x, use, low, high)
%ISAR_SOLVE_FIELD_ROBUST 最小化归一化残差的 Cauchy 损失。
%
% 功能说明
%   阻尼高斯牛顿迭代，仅更新指定参数，并保持各参数在物理边界内。
% 输入参数
%   residual - 归一化残差函数。x - 初值列向量。use - 活动下标列向量。
%   low、high - 各维下界和上界，单位与对应参数相同。
% 输出参数
%   x - 优化结果。cost、first - 最终和初始目标函数值。
assert(all(x>=low & x<=high) && all(isfinite(x)))
damp = .001;
e = residual(x);
cost = sum(log1p(e.^2));
first = cost;
for iter = 1:32
    if isempty(use)
        break
    end
    jac = zeros(numel(e),numel(use));
    for j = 1:numel(use)
        dx = zeros(size(x));
        dx(use(j)) = 1e-6;
        jac(:,j) = (residual(x+dx)-e)/1e-6;
    end
    w = 1./hypot(1,e);
    a = jac.*w;
    hess = a'*a;
    step = -(hess+damp*diag(max(diag(hess),1)))\(a'*(e.*w));
    trial = x;
    trial(use) = x(use)+step;
    trial = min(high,max(low,trial));
    try
        next = residual(trial);
    catch ex
        if ~strcmp(ex.identifier,'MD_ZT:Projection')
            rethrow(ex)
        end
        damp = 5*damp;
        continue
    end
    newCost = sum(log1p(next.^2));
    if newCost < cost
        x = trial;
        e = next;
        damp = max(1e-7,damp/3);
        if cost-newCost < 1e-7*max(cost,1)
            cost = newCost;
            break
        end
        cost = newCost;
    else
        damp = damp*5;
    end
end
end
