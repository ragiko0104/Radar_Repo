function [adc,starts,peakBeforeQuant]=phantom_pris(S,ids,activeTargets)
% One shared 2,000,000-sample real PRI per column. Independently moving
% echoes are summed before the sole ADC quantizer; no per-target rescaling.
if nargin<3,activeTargets=1:10;end
p=S.p;ids=ids(:).';B=numel(ids);
assert(B>=1&&B<=10&&all(ids>=1&ids<=1200));
assert(all(ismember(activeTargets,1:10)));
g=gpuDevice;raw=gpuArray.zeros(2000000,B,'double');
fast=gpuArray((0:p.Nfast-1)'/p.fs);
starts=zeros(10,B);
refRange=S.truth{6}.rangeM(1);
for target=activeTargets
    q=S.targetP{target};a=S.prior{target};orbit=q.orbit;alpha=q.target.payload.alpha0(:);
    radius=orbit.Re+orbit.altitudeM;
    speed=sqrt(orbit.mu/radius);
    E=deg2rad(orbit.elevationDeg);
    Rref=-orbit.Re*sin(E)+sqrt(radius^2-orbit.Re^2*cos(E)^2);
    theta=-atan2(Rref*cos(E),orbit.Re+Rref*sin(E));
    starts(target,:)=round((a.rxStart(ids)-p.t(ids))*p.fs)+1;
    assert(all(starts(target,:)>=1)&& ...
        all(starts(target,:)+p.Nfast-1<=2000000));
    tx=gpuArray(p.t(ids).');rx=gpuArray(a.rxStart(ids).');
    lo=gpuArray(a.loStart(ids).');shift=gpuArray(a.carrierShiftHz(ids).');
    beat=complex(gpuArray.zeros(p.Nfast,B,'double'));
    for point=1:numel(alpha)
        beat=beat+arrayfun(@true10_raw_kernel,fast,tx,rx,lo,shift, ...
            p.c,p.fL,p.k,p.Tp,orbit.Re,radius,speed,theta, ...
            p.omega,a.tref,q.rangeCos(point),q.rangeSin(point), ...
            q.rangeConstant(point),q.pointNorm2(point),alpha(point),refRange);
    end
    % Multiple physical echoes occupy the same time samples here.
    linear=gpuArray(starts(target,:)-1+(0:B-1)*2000000);
    index=gpuArray((0:p.Nfast-1)')+linear+1;
    raw(index)=raw(index)+real(beat);
end
scale=S.adcScale;
peakBeforeQuant=double(gather(max(abs(raw*scale),[],'all')));
assert(peakBeforeQuant<32767,'Composite ADC clipping');
adc=gather(int16(round(raw*scale)));
wait(g);
assert(isequal(size(adc),[2000000 B]));
end
