function models=body_models()
% Body-fixed metres, identical synthetic field amplitudes; no solar panels.
names=["regular","service","compact"];
dims=[1.5 1.2 1.5;.8 .8 1.2;2.3 1.0 1.1];
[x,y,z]=ndgrid([-1 1],[-1 1],[-1 1]);signs=[x(:),y(:),z(:)];
models=struct([]);
for k=1:3
    xyz=signs.*(dims(k,:)/2);labels="corner_"+(1:8)';
    arm=zeros(0,3);
    if k==2
        % One fixed pose; link lengths sum to 2 m. No joint dynamics.
        lengthM=[.70;.75;.55];direction=[1 .35 .22;.50 .45 .85;.60 -.72 .36];
        directions=direction./vecnorm(direction,2,2);mount=[.4 .06 .10];
        arm=[mount;mount+cumsum(lengthM.*directions,1)];
        assert(abs(sum(vecnorm(diff(arm),2,2))-2)<1e-12);
        xyz=[xyz;arm]; labels=[labels;"arm_mount";"arm_elbow";"arm_wrist";"arm_tip"];
    end
    models(k).name=names(k);models(k).dims=dims(k,:);models(k).xyz=xyz;
    models(k).labels=labels;models(k).arm=arm;
end
end
