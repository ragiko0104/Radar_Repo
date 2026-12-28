function out = isar_fit_axis_reversal(obs, fit, leverM)
%ISAR_FIT_AXIS_REVERSAL 检验摆动换向引起的变倾角模型。
%
% 功能说明
%   对 W 类拟合视线等效摆幅，对 B 类独立优化进动频率与换向频率。
%   锥尖与各个离轴点共享瞬时倾角。该模型用于检查台架的等效角度定义。
% 输入参数
%   obs - 关联峰结构体。fit - isar_fit_joint_cone_tracks 的结果。
%   leverM - 独立几何标定给出的有效转臂 (m)。
% 输出参数
%   out - 参数、等效倾角区间、距离/多普勒预测、残差及候选频率。
validateattributes(leverM,{'double'},{'positive','scalar','finite'})
assert(ismember(string(fit.mode),["B","W"]))
t = fit.t;
useTip = logical(obs.train(:));
pairs = fit.associated;
[found,j] = ismember(pairs(:,1),t);
assert(all(found) && all(useTip(j)))
idx = sub2ind(size(fit.rangeM),j,pairs(:,5)+1);
g = fit.baseHz;
h = fit.apparentHz;
isBoth = strcmp(fit.mode,'B');
m = asind(min(.8,sqrt(2)*fit.fundamentalM/leverM));
phi = atan2(fit.x(5+numel(fit.orders)),-fit.x(5));
% State: precession rate, swing rate, apparent rate, precession phase,
% reversal phase, mean tilt, half excursion, offset and side coordinates.
x = [g*isBoth;g;h;phi*isBoth;0;m*isBoth;m;fit.tipOffsetM;reshape(fit.bodyM',[],1)];
free = true(size(x));
if ~isBoth
    free([1 4 6]) = false;
    x(7) = m*pi^2/8;
end
if isempty(pairs)
    free(3) = false;
end
best = inf;
for phiW = (0:23)*pi/12
    v = x;
    v(5) = phiW;
    cost = sum(log1p(residual(v).^2));
    if cost<best
        best = cost;
        start = v;
    end
end
low = -inf(size(x));
high = inf(size(x));
low(1:3) = x(1:3)-[.14;.14;.07];
high(1:3) = x(1:3)+[.14;.14;.07];
low(6:8) = [-10;0;x(8)-.09];
high(6:8) = [30;25;x(8)+.09];
[x,cost,first] = isar_solve_field_robust(@residual,start,find(free),low,high);
[r,d] = predict(x);
out = struct('fpHz',x(1),'fwHz',x(2),'apparentHz',x(3),'meanDeg',x(6), ...
    'spanDeg',2*x(7),'leverM',leverM,'rangeM',r,'fdHz',d,'x',x,'cost',cost, ...
    'firstCost',first,'tipMedHz',median(abs(d(useTip,1)-obs.fd(useTip))), ...
    'sideMedHz',median(abs(d(idx)-pairs(:,3))),'spinHz',NaN);
if ~isempty(pairs)
    out.spinHz = x(3)-x(1);
end

    function e = residual(v)
        [rr,dd] = predict(v);
        e = [(rr(useTip,1)-obs.r(useTip))/.010; (dd(useTip,1)-obs.fd(useTip))/1.2; ...
            (rr(idx)-pairs(:,2))/.012; (dd(idx)-pairs(:,3))/6];
    end

    function [r,fd] = predict(v)
        % Average range slope across the useful middle of the 80 ms Hann dwell.
        tau = .031;
        u = [t;t-tau;t+tau];
        w = 2*pi*v(2)*u+v(5);
        tri = zeros(size(w));
        for k = 1:2:13
            tri = tri + (8/pi^2)*sin(k*pi/2)*sin(k*w)/k^2;
        end
        alpha = v(6)+v(7)*tri;
        % Apply the variable tilt and spin in the original zero-tilt LOS basis.
        phase = 2*pi*(v(3)-v(1))*u-v(4);
        param = [0,v(1),0,0,0,v(4),0,0];
        rX = isar_cone_point_kinematics(u,[1,0,0],param);
        rY = isar_cone_point_kinematics(u,[0,1,0],param);
        rZ = isar_cone_point_kinematics(u,[0,0,1],param);
        axisLos = -sind(alpha).*rX+cosd(alpha).*rY;
        ux = cosd(alpha).*rX+sind(alpha).*rY;
        sx = -cos(phase).*ux+sin(phase).*rZ;
        sz = -sin(phase).*ux-cos(phase).*rZ;
        tip = v(8)-leverM*(axisLos-1/sqrt(2));
        body = reshape(v(9:end),3,[]);
        allR = [tip,tip+[axisLos,sx,sz]*body];
        n = numel(t);
        r = allR(1:n,:);
        fd = (allR(2*n+1:end,:)-allR(n+1:2*n,:))*(30e9/299792458)/(2*tau);
    end
end
