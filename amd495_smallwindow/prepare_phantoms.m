function prepare_phantoms()
here=fileparts(mfilename('fullpath'));
archive=fullfile(fileparts(here),'amd495_front_bp');
project=getenv('RADARPROJECT_ROOT');
assert(~isempty(project) && isfile(fullfile(project,'code','satellite_true_10target_FDM','true10_setup.m')), ...
    'Set RADARPROJECT_ROOT to the RadarProject checkout containing true10_setup.m.');
addpath(fullfile(project,'code','satellite_true_10target_FDM'));
addpath(fullfile(fileparts(here),'body_only_rd_12s'),here);
parallel.gpu.enableCUDAForwardCompatibility(true);
S=true10_setup(here,"independent_samepose"); shapes=body_models();
shapeIDs=[ones(1,8),2,3]; coords=table;
for t=1:10
    m=shapes(shapeIDs(t));q=S.targetP{t};
    xyz=m.xyz; axis=q.axis.'; axial=(xyz*axis.')*axis;
    q.target.payload.positionTemplate_B=xyz;
    q.target.payload.alpha0=ones(size(xyz,1),1);
    q.target.scattererCount=size(xyz,1);
    q.rangeCos=(xyz-axial)*q.uBody;
    q.rangeSin=cross(repmat(axis,size(xyz,1),1),xyz,2)*q.uBody;
    q.rangeConstant=axial*q.uBody;q.pointNorm2=sum(xyz.^2,2);
    xy=sat_isar_projection(q,q.tCenter);S.targetP{t}=q;
    n=size(xy,1);coords=[coords;table(repmat(t,n,1),repmat(m.name,n,1),m.labels,xy(:,1),xy(:,2), ...
       'VariableNames',{'target','shape','point','x_m','r_m'})]; %#ok<AGROW>
end
assert(height(coords)==84 && all(abs(coords.x_m)<1.8) && all(abs(coords.r_m)<1.2));
writetable(coords,fullfile(here,'phantom_points.csv'));
S.adcScale=28000/height(coords);
% The old scene descriptor is immutable. Reuse identical synthetic paths,
% physical windows, channel centers and priors after verifying the start indices.
original=fopen(fullfile(archive,'scene.bin'),'r','ieee-le');assert(original>0);
assert(fread(original,1,'int32')==4951200);const=fread(original,7,'double');
fread(original,1301+961,'double');tail=fread(original,Inf,'*uint8');fclose(original);
const(7)=2/S.adcScale;
x=(-300:300)*.006;y=(-300:300)*.004;
f=fopen(fullfile(here,'scene.bin'),'w','ieee-le');assert(f>0);
fwrite(f,4950601,'int32');fwrite(f,const,'double');fwrite(f,x,'double');fwrite(f,y,'double');fwrite(f,tail,'uint8');fclose(f);
f=fopen(fullfile(here,'scene.bin'),'r','ieee-le');assert(f>0);
fseek(f,4+7*8+1202*8+10*4+81920*4,'bof');starts=fread(f,[1200 10],'int32');
tab=reshape(fread(f,Inf,'double'),20,1200,10);fclose(f);
for t=1:10
    a=S.prior{t};assert(isequal(round((a.rxStart(:)-S.p.t(:))*S.p.fs),starts(:,t)));
    assert(max(abs(squeeze(tab(3,:,t)).'-a.R(:)))<1e-6 && max(abs(squeeze(tab(4,:,t)).'-a.v(:)))<1e-8);
end
file=fullfile(here,'true10_shared_adc.bin');assert(~isfile(file),'An ADC output already exists');
f=fopen(file,'w','ieee-le');assert(f>0);guard=onCleanup(@()fclose(f));peaks=zeros(120,1);
for b=1:120
    ids=10*(b-1)+(1:10);
    [adc,first,peaks(b)]=phantom_pris(S,ids,1:10);
    assert(isequal(first-1,starts(ids,:).') && all(any(adc~=0,1)));
    assert(fwrite(f,adc,'int16')==20000000);
    if mod(b,10)==0,fprintf('SYNTHETIC_ADC %d/120 batches\n',b);end
end
clear guard
d=dir(file);assert(d.bytes==4800000000 && all(peaks>0 & peaks<32767));
writetable(table((1:120)',peaks,'VariableNames',{'batch','prequantization_peak'}),fullfile(here,'adc_peaks.csv'));
fprintf('ADC_COMPLETE %d bytes, %d synthetic points, shared gain %.12g\n',d.bytes,height(coords),S.adcScale);
end
