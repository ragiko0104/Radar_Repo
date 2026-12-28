function test_isar_joint_field()
%TEST_ISAR_JOINT_FIELD 校验原始运动学、联合拟合及未观测回波的处理。
%
% 功能说明
%   用非整数自旋、进动和任意离轴点检查姿态符号、解析导数及留出数据隔离。
% 输入参数
%   无。运行时需在路径中加入 functions。
% 输出参数
%   无。任一数值或判决偏差使检查失败。
t = (.04:.08:4.96)';
g = .61;
h = 1.84;
lever = .53;
phase = 1.23;
alpha = 10;
b = [.47 .103 .055; .92 -.035 .167];
v = lever*sind(alpha)/sqrt(2);
x = [g;h;lever;.86;-v*cos(phase);v*sin(phase);reshape(b',[],1)];
[r,fd,p] = isar_project_joint_cone(t,x,'P',1);
param = [h-g,g,alpha,0,0,phase,0,-phase];
body = [0,-lever,0;-b(:,2),b(:,1)-lever,-b(:,3)];
for k = 1:3
    [y,z] = isar_cone_point_kinematics(t,body(k,:),param);
    assert(max(abs(r(:,k)-(.86+lever*cosd(alpha)/sqrt(2)+y)))<1e-10)
    assert(max(abs(fd(:,k)-z*30e9/299792458))<1e-8)
end
assert(abs(p.spinRawHz-1.23)<1e-12)
check = isar_project_joint_cone(t,[g;g;x(3:end)],'P',1);
assert(max(abs(check(:,1)-r(:,1)))<1e-10)
train = t<3;
pk = [t,r(:,2),fd(:,2),5+0*t,1+0*t;t,r(:,3),fd(:,3),6+0*t,2+0*t];
obs = struct('train',train,'t',t,'r',r(:,1),'fd',fd(:,1),'v',x(4:6),'mode','P', ...
    'body',b,'peaks',pk(:,1:4),'pairs',pk(pk(:,1)<3,:),'harmonics',[0 0 0], ...
    'g',g+.004,'h',h-.003,'orders',1);
cfg = struct('leverPriorM',lever);
f = isar_fit_joint_cone_tracks(obs,cfg);
assert(abs(f.spinHz-1.23)<1e-5 && f.dual==nnz(~train))
assert(max(f.wrong)<f.hits)
obs.r(~train) = -9;
obs.fd(~train) = 300;
obs.peaks = obs.peaks(obs.peaks(:,1)<3,:);
q = isar_fit_joint_cone_tracks(obs,cfg);
assert(q.hits==0 && max(abs(q.x-f.x))<1e-10)
obs.body = zeros(0,3);
obs.pairs = zeros(0,5);
obs.h = 0;
q = isar_fit_joint_cone_tracks(obs,cfg);
assert(isnan(q.spinHz) && strcmp(q.branch,'no_side'))
fprintf('test_isar_joint_field passed.\n')
end
