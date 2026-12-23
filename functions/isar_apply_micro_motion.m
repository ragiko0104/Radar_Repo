function [targetsOut, settings] = isar_apply_micro_motion(targets, cfg)
%ISAR_APPLY_MICRO_MOTION 保留平动，按全局配置或逐目标覆盖设置刚体姿态。
%
% 功能说明：
%   使用公共库的自旋、锥旋、摆动或恒角速度模型。perTarget 模式要求
%   每个目标都指定模式，其余模式允许仅覆盖部分目标或参数。
%
% 输入参数：
%   targets - N 个 scatterermodel 目标组成的结构数组。
%   cfg - 标量 ISAR 配置。可选 perTargetMicroMotion 为 N×1 cell 或结构数组，
%         默认空。频率单位 Hz，角度单位度，omegaBody_B 单位 rad/s。
%
% 输出参数：
%   targetsOut - 与 targets 同形的结构数组，逐目标真值见 metadata.isarMicroMotion。
%   settings - 标量姿态摘要，有覆盖时附加 N×1 的 perTarget，非共同标量置 NaN。
%
% Swing is the library's inertial-Z periodic rigid-body swing, not a
% time-varying coning half angle. Optional swingFrequencyHz=1,
% swingAngleMinDeg=-5, swingAngleMaxDeg=5. Its initial angle is the minimum.
% coneSpin uses C(t)=C0*Ry(wp*t)*Rz(alpha)*Ry(ws*t), exactly the convention
% of scatterermodel.createConicalMicroMotion. ws is the final Euler-factor
% rate: omega dot the symmetry axis is ws+wp*cos(alpha), not simply ws.
% Rotation is about the body origin (the original ZXT midpoint), not a
% fixed tip pivot. The tip is on the spin axis and stays fixed in spin mode.
% Legacy callers with no new mode, or constantBodyRate, retain omegaBody_B.

mode = string(field_value(cfg,'bodyRotationMode',"constantBodyRate"));
modes = ["spin","conespin","swingspin","coneswingspin","constantbodyrate"];
if ~isscalar(mode) || ~ismember(lower(mode),[modes,"pertarget"])
    error('RadarProject:ISARMotion:InvalidMode', ...
        'Use spin, coneSpin, swingSpin, coneSwingSpin, constantBodyRate or perTarget.');
end
if isfield(cfg,'perTargetMicroMotion') && ~isempty(cfg.perTargetMicroMotion)
    [targetsOut,settings] = apply_per_target(targets,cfg,mode,modes);
    return
end
assert(~strcmpi(mode,"perTarget"),'RadarProject:ISARMotion:PerTarget', ...
    'perTarget 模式需要非空的 perTargetMicroMotion，每个目标均须指定 bodyRotationMode。');
[targetsOut,settings] = apply_uniform_motion(targets,cfg,mode);
end

function [targetsOut,settings] = apply_per_target(targets,cfg,mode,modes)
%APPLY_PER_TARGET 独立合并各目标的姿态参数。
% 功能说明：每次从同一个全局配置开始，复用单模式路径并汇总生效值。
% 输入参数：targets 为 N 元目标数组，cfg 为标量配置，mode 和 modes 为基准模式和可用模式。
% 输出参数：targetsOut 为同形目标数组，settings 为含 N×1 perTarget 的标量摘要。
items = cfg.perTargetMicroMotion;
id = 'RadarProject:ISARMotion:PerTarget';
assert((iscell(items) || isstruct(items)) && isvector(items) && numel(items)==numel(targets), ...
    id,'perTargetMicroMotion 必须为与 %d 个目标一一对应的 cell 或结构数组。',numel(targets));
if isstruct(items), items = num2cell(items); end
base = rmfield(cfg,'perTargetMicroMotion');
% hil_plan_waveforms 已将连续姿态绑定到分段求值器，并用零角速度标记参考场景。
% 此时 startTimeSec 只是采集起点，不能再次以此时刻的姿态叠加锥角或摆角。
zeroRate = strcmpi(mode,"constantBodyRate") && isequal(field_value(base,'omegaBody_B',[]),[0 0 0]);
allowed = ["bodyRotationMode","spinFrequencyHz","precessionFrequencyHz","precessionHalfAngleDeg", ...
    "swingFrequencyHz","swingAngleMinDeg","swingAngleMaxDeg","omegaBody_B"];
targetsOut = targets;
for k = 1:numel(targets)
    item = items{k};
    if isnumeric(item) && isempty(item), item = struct(); end
    assert(isstruct(item) && isscalar(item),id,'第 %d 项微动覆盖必须为标量结构体。',k);
    effective = base;
    for name = string(fieldnames(item)).'
        assert(ismember(name,allowed),id,'第 %d 项含未知微动参数 %s。',k,name);
        % 结构数组中未赋值的字段为 []，沿用全局参数。
        if ~isempty(item.(name)), effective.(name) = item.(name); end
    end
    targetMode = field_value(effective,'bodyRotationMode',mode);
    assert(((ischar(targetMode) && isrow(targetMode)) || (isstring(targetMode) && isscalar(targetMode))) && ...
        ismember(lower(string(targetMode)),modes),id, ...
        '第 %d 项须指定有效的 bodyRotationMode，不能缺省或嵌套 perTarget。',k);
    if strcmpi(targetMode,"constantBodyRate") && isempty(field_value(effective,'omegaBody_B',[]))
        % 直接传入尚未由 rv_isar_build_scene 补全的配置时也沿用默认自旋轴。
        spinHz = field_value(effective,'spinFrequencyHz',1);
        validateattributes(spinHz,{'numeric'},{'real','finite','scalar','nonnegative'});
        effective.omegaBody_B = [0 2*pi*spinHz 0];
    end
    target = targets(k);
    if zeroRate && isfield(target.metadata,'isarOriginalEvaluateFcn') && ...
            ~isequal(target.evaluateFcn,@isar_rigid_micro_motion_state)
        current = rmfield(target.metadata.isarMicroMotion,'truth');
    else
        [target,current] = apply_uniform_motion(target,effective,string(targetMode));
    end
    if strcmpi(current.mode,"constantBodyRate")
        truth = target.metadata.constantBodyRate;
        truth.mode = current.mode;
        truth.spinFrequencyHz = current.spinFrequencyHz;
        current.axialRotationFrequencyHz = truth.omegaBody_B(2)/(2*pi);
        current.swingFrequencyHz = 0;
        current.swingAngleMinDeg = 0;
        current.swingAngleMaxDeg = 0;
        current.axialRotationFrequencyNote = "body +Y projection of omegaBody_B";
        current.omegaBody_B = truth.omegaBody_B;
    else
        truth = target.metadata.isarMicroMotion.truth;
        current.omegaBody_B = [];
    end
    target.metadata.isarMicroMotion = current;
    target.metadata.isarMicroMotion.truth = truth;
    targetsOut(k) = target;
    if k==1, perTarget = repmat(current,numel(targets),1); end
    perTarget(k) = current;
end
settings = rmfield(perTarget(1),'omegaBody_B');
if ~all(strcmpi([perTarget.mode],settings.mode))
    settings.mode = "perTarget";
    settings.axialRotationFrequencyNote = "see perTarget for the projection of each mode";
end
for name = ["spinFrequencyHz","precessionFrequencyHz","precessionHalfAngleDeg", ...
        "axialRotationFrequencyHz","swingFrequencyHz","swingAngleMinDeg","swingAngleMaxDeg"]
    if any([perTarget.(name)]~=settings.(name)), settings.(name) = NaN; end
end
settings.perTarget = perTarget;
end

function [targetsOut,settings] = apply_uniform_motion(targets,cfg,mode)
%APPLY_UNIFORM_MOTION 按同一模式设置目标姿态。
% 功能说明：保持原有全局参数校验、解析平动和快速求值器。
% 输入参数：targets 为目标结构数组，cfg 为标量配置，mode 为单一模式字符串。
% 输出参数：targetsOut 为同形目标数组，settings 为生效参数结构体 (Hz、度、s)。
reference = field_value(cfg,'startTimeSec',0);
validateattributes(reference,{'numeric'},{'real','finite','scalar'});
settings = struct('mode',mode,'spinFrequencyHz',NaN, ...
    'precessionFrequencyHz',0,'precessionHalfAngleDeg',0, ...
    'rotationReferenceTimeSec',reference,'pivot',"bodyOrigin");
if strcmpi(mode,"constantBodyRate")
    targetsOut = scatterermodel.withConstantBodyRate(targets,cfg.omegaBody_B,reference);
    settings.spinFrequencyHz = norm(cfg.omegaBody_B)/(2*pi);
    return;
end
fs = field_value(cfg,'spinFrequencyHz',1);
fp = field_value(cfg,'precessionFrequencyHz',1);
angleDeg = field_value(cfg,'precessionHalfAngleDeg',10);
swingHz = field_value(cfg,'swingFrequencyHz',1);
swingMin = field_value(cfg,'swingAngleMinDeg',-5);
swingMax = field_value(cfg,'swingAngleMaxDeg',5);
validateattributes(fs,{'numeric'},{'real','finite','scalar','nonnegative'});
validateattributes(fp,{'numeric'},{'real','finite','scalar','nonnegative'});
validateattributes(angleDeg,{'numeric'},{'real','finite','scalar','>=',0,'<',90});
validateattributes(swingHz,{'numeric'},{'real','finite','scalar','nonnegative'});
validateattributes(swingMin,{'numeric'},{'real','finite','scalar','>',-90,'<',90});
validateattributes(swingMax,{'numeric'},{'real','finite','scalar','>=',swingMin,'<',90});
if ~contains(lower(mode),"cone"), fp=0; angleDeg=0; end
if ~contains(lower(mode),"swing"), swingHz=0; swingMin=0; swingMax=0; end
settings.spinFrequencyHz=fs;
settings.precessionFrequencyHz=fp;
settings.precessionHalfAngleDeg=angleDeg;
settings.axialRotationFrequencyHz=fs+fp*cosd(angleDeg);
settings.swingFrequencyHz=swingHz;
settings.swingAngleMinDeg=swingMin;
settings.swingAngleMaxDeg=swingMax;
settings.axialRotationFrequencyNote= ...
    "spin+precession projection only; swing adds a time-dependent projection";
targetsOut=targets;
for k=1:numel(targets)
    target=scatterermodel.validateTarget(targets(k));
    if strcmpi(target.kind,'projectedRange')
        error('RadarProject:ISARMotion:ProjectedRange','Micro-motion requires 3-D geometry.');
    end
    old=target.payload.motion;
    % This entry point replaces attitude only, as withConstantBodyRate did.
    % Preserve the full original analytic centre trajectory, including custom
    % motion. Common polynomial translations take a vectorized fast path.
    initial=scatterermodel.evaluateRigidMotion(struct(),old,reference);
    motionConfig=struct('Mode',mode,'PositionM',initial.position_I, ...
        'InitialBodyToInertial',initial.C_IB,'ReferenceTimeSec',reference, ...
        'SpinRateRadps',2*pi*fs,'ConingRateRadps',2*pi*fp, ...
        'ConingHalfAngleRad',deg2rad(angleDeg), ...
        'SwingRateRadps',2*pi*swingHz, ...
        'SwingAngleMinRad',deg2rad(swingMin),'SwingAngleMaxRad',deg2rad(swingMax));
    [motion,truth]=scatterermodel.createConicalMicroMotion(motionConfig);
    motion.positionFcn=@(t) original_translation(old,t,'position_I');
    motion.velocityFcn=@(t) original_translation(old,t,'velocity_I');
    motion.accelerationFcn=@(t) original_translation(old,t,'acceleration_I');
    target.payload.motion=motion;
    target.metadata.isarMicroMotion=settings;
    target.metadata.isarMicroMotion.truth=truth;
    % The generic rigid evaluator loops over every 1 GHz sample. Evaluate
    % the same analytic state in arrays; UAV evaluators keep their rotors.
    if ismember(lower(string(target.kind)),["legacydisk","rigidpointcloud","point"])
        target.metadata.isarOriginalEvaluateFcn=target.evaluateFcn;
        target.evaluateFcn=@isar_rigid_micro_motion_state;
        target.centerStateFcn=@(targetValue,~,t) ...
            isar_rigid_micro_motion_state(targetValue,struct(),t,[]);
    end
    targetsOut(k)=scatterermodel.validateTarget(target);
end
end

function value=original_translation(motion,t,name)
t=double(t(:));
mode=lower(string(first_field(motion,{'type','mode','motionType'},'hover')));
vibration=field_value(motion,'vibration',struct());
hasVibration=isfield(vibration,'enabled')&&vibration.enabled;
if ismember(mode,["hover","stationary","fixed","linear","constantvelocity", ...
        "constant_velocity","accelerated","constantacceleration", ...
        "constant_acceleration","constantbodyrate","constant_body_rate","bodyrate","body_rate"]) && ~hasVibration
        dt=t-first_field(motion,{'referenceTimeSec','timeReferenceSec','t0Sec'},0);
        p=first_field(motion,{'p0_I','position0_I','initialPosition_I','initialPositionM','positionM'},[0 0 0]);
        v=first_field(motion,{'v0_I','velocity0_I','initialVelocity_I','velocityMps','velocity_I'},[0 0 0]);
        a=first_field(motion,{'a0_I','acceleration0_I','accelerationMps2','acceleration_I'},[0 0 0]);
        p=reshape(p,1,3);v=reshape(v,1,3);a=reshape(a,1,3);
        if ismember(mode,["hover","stationary","fixed"]),v=[0 0 0];a=v;end
        if ismember(mode,["linear","constantvelocity","constant_velocity"]),a=[0 0 0];end
        switch name
            case 'position_I',value=p+dt.*v+.5*dt.^2.*a;
            case 'velocity_I',value=v+dt.*a;
            case 'acceleration_I',value=repmat(a,numel(t),1);
        end
        return;
end
kin=scatterermodel.evaluateRigidMotion(struct(),motion,t);
value=kin.(name);
end

function value=first_field(s,names,fallback)
value=fallback;
for k=1:numel(names)
    if isfield(s,names{k})&&~isempty(s.(names{k})),value=s.(names{k});return;end
end
end

function value=field_value(s,name,fallback)
if isfield(s,name)&&~isempty(s.(name)),value=s.(name);else,value=fallback;end
end
