function geometry=isar_cross_range_geometry(targets,radar,cfg,pulseTime)
%ISAR_CROSS_RANGE_GEOMETRY 计算各目标的局部多普勒与方位距离换算几何。
%
% 功能说明：
%   在接收孔径中点计算相对视线的有效角速度和局部投影方向。
%   异带宽时采用名义重叠区中点与对应波长。
%
% 输入参数：
%   targets - N 个带 centerStateFcn 的目标结构体。
%   radar - 雷达状态结构体或按时间求状态的函数句柄。
%   cfg - 标量波形结构体，含传播速度 (m/s)、脉宽与脉冲间隔 (s)、波长 (m)。
%   pulseTime - Na 个慢时间样点 (s)。
%
% 输出参数：
%   geometry - N×1 结构体，含局部转速 (rad/s)、投影方向、漂移与分辨率 (m)。
geometry=repmat(struct(),numel(targets),1);
if isempty(targets), return; end
midpointSec = cfg.Tr/2;
lambdaM = cfg.lambda;
if isfield(cfg,'lo') && ~isempty(cfg.lo)
    waveform = isarpath_resolve_waveform(cfg);
    if waveform.isPartialBand
        midpointSec = waveform.overlapStartOffsetSec + waveform.overlapDurationSec/2;
        lambdaM = cfg.propagationSpeed / waveform.effectiveCenterHz;
    end
end
for k=1:numel(targets)
    target=targets(k);
    first=target.centerStateFcn(target,radar,pulseTime(1));
    radarFirst=radar_position(radar,pulseTime(1));
    echoOffset=2*norm(first.position_I(1,:)-radarFirst)/cfg.propagationSpeed+midpointSec;
    query=pulseTime(:)+echoOffset; mid=mean(query);
    [rate,crossHat,los,omega]=local_geometry(target,radar,mid);
    if ~(isfinite(rate)&&rate>1e-10)
        error('RadarProject:ISARMotion:UnobservableAspect', ...
            'Target %d has no observable rotation perpendicular to LOS.',k);
    end
    rates=zeros(numel(query),1); directions=zeros(numel(query),3);
    for j=1:numel(query)
        [rates(j),directions(j,:)]=local_geometry(target,radar,query(j));
    end
    drift=acosd(max(-1,min(1,directions*crossHat.')));
    geometry(k).referenceTimeSec=mid;
    geometry(k).effectiveRateRadps=rate;
    geometry(k).crossRangeHat_I=crossHat;
    geometry(k).losHat_I=los;
    geometry(k).effectiveAngularVelocity_I=omega;
    geometry(k).pulseEffectiveRateRadps=rates;
    geometry(k).maximumPlaneDriftDeg=max(drift);
    geometry(k).relativeRateVariation=(max(rates)-min(rates))/rate;
    geometry(k).localProjectionOnly=max(drift)>1e-6 || ...
        geometry(k).relativeRateVariation>1e-6;
    geometry(k).nominalResolutionM=lambdaM/(2*rate*numel(pulseTime)*cfg.Ta);
end
end

function [rate,hat,los,omega]=local_geometry(target,radar,t)
kin=target.centerStateFcn(target,radar,t);
position=radar_position(radar,t);velocity=radar_velocity(radar,t);
r=kin.position_I(1,:)-position;distance=norm(r);los=r/max(distance,eps);
v=kin.velocity_I(1,:)-velocity;
losRate=(v-dot(v,los)*los)/max(distance,eps);
omega=kin.angularVelocity_I(1,:)-cross(los,losRate);
tangent=cross(los,omega);rate=norm(tangent);hat=tangent/max(rate,eps);
end

function value=radar_position(radar,t)
value=radar_value(radar,t,{'positionFcn','position_I','positionM'});
end
function value=radar_velocity(radar,t)
value=radar_value(radar,t,{'velocityFcn','velocity_I','velocityMps'});
end
function value=radar_value(radar,t,names)
if isa(radar,'function_handle'),radar=radar(t);end
value=[0 0 0];
for k=1:numel(names)
    if isfield(radar,names{k})&&~isempty(radar.(names{k})),value=radar.(names{k});break;end
end
if isa(value,'function_handle'),value=value(t);end
value=reshape(value,1,3);
end
