function [rangeM, dopplerHz, p] = isar_project_joint_cone(tSec, x, mode, orders)
%ISAR_PROJECT_JOINT_CONE 预测锥尖和多个离轴点的视线距离与多普勒。
%
% 功能说明
%   用原始锥体运动学计算进动相位和横向基。以实测尖端投影约束轴向余弦，
%   对换向轨迹允许额外谐波。复合模式为同频投影模型，角度不是两个独立电机读数。
% 输入参数
%   tSec - N×1 慢时间 (s)。x - 参数列向量 [g; h; L; r0; cos项; sin项; 各点(d,a,b)]。
%   g 为主轴投影基频，h 为侧面表观转频 (Hz)。其余参数为 m。
%   mode - N 无可用轴运动、P 进动、W 摆动、B 同频复合。orders - 谐波阶数。
% 输出参数
%   rangeM、dopplerHz - N×(K+1) 矩阵，首列为尖端。p - 模型和拟合参数。
validateattributes(tSec, {'double'}, {'column','nonempty','finite','real'})
validateattributes(x, {'double'}, {'column','finite','real'})
n = numel(orders);
assert(numel(x)>=4+2*n && mod(numel(x)-4-2*n,3)==0 && x(3)>0)
assert(ismember(string(mode),["N","P","W","B"]) && (n==0)==(string(mode)=="N"))
g = x(1);
h = x(2);
lever = x(3);
b = x(5:4+n);
d = x(5+n:4+2*n);
body = reshape(x(5+2*n:end),3,[])';
omega = 2*pi*g*orders(:);
u = tSec*omega';
delta = cos(u)*b + sin(u)*d;
speed = cos(u)*(omega.*d) - sin(u)*(omega.*b);
precess = any(string(mode)==["B","P"]);
fp = 0;
phi = 0;
alpha = 0;
if precess
    fp = g;
    phi = atan2(d(1),-b(1));
    alpha = asind(min(.85, sqrt(2)*hypot(b(1),d(1))/lever));
end
% Given a positive tip projection toward the sensor, the side and tip share
% the same rotation axis. Its LOS cosine follows the fitted tip displacement.
c = cosd(alpha)/sqrt(2)-delta/lever;
assert(all(abs(c)<.9999), 'MD_ZT:Projection', 'Outside the physical cone projection.')
cdot = -speed/lever;
rangeM = x(4)+delta;
rate = speed;
if ~isempty(body)
    % Subtract precession only once. Use both transverse directions of the
    % existing rotation chain, including their derivatives and arbitrary phase.
    motion = [h-fp,fp,alpha,0,0,phi,0,-phi];
    [a1, v1] = isar_cone_point_kinematics(tSec,[-1,0,0],motion);
    [a2, v2] = isar_cone_point_kinematics(tSec,[0,0,-1],motion);
    normSq = a1.^2+a2.^2;
    gain = sqrt((1-c.^2)./normSq);
    slope = -c.*cdot./(1-c.^2)-(a1.*v1+a2.*v2)./normSq;
    trans = gain.*[a1,a2];
    drift = gain.*[v1,v2]+slope.*trans;
    rangeM = [rangeM, rangeM+[c,trans]*body'];
    rate = [rate, rate+[cdot,drift]*body'];
end
dopplerHz = rate*(30e9/299792458);
p = struct('baseHz',g,'apparentHz',h,'spinRawHz',h-fp,'bodyM',body,'leverM',lever, ...
    'equivalentTiltDeg',alpha,'tipOffsetM',x(4));
end
