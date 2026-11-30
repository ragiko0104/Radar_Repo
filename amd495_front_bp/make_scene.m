function make_scene()
here=fileparts(mfilename('fullpath')); cd(here);
project=getenv('RADARPROJECT_ROOT');
assert(~isempty(project) && isfile(fullfile(project,'code','satellite_true_10target_FDM','true10_setup.m')), ...
    'Set RADARPROJECT_ROOT to the RadarProject checkout containing true10_setup.m.');
src=fullfile(project,'code','satellite_true_10target_FDM');addpath(src,fullfile(src,'bp_online_motion'));
S=true10_setup(here, "independent_samepose");p=S.p;N=10;
ctx=struct('p',p,'front',{S.prior},'targets',1:10);
C=struct('prior_points',10,'prior_degree',2);
starts=zeros(1200,10,'int32');center=round(S.centersHz(:)/p.df);
ramp=complex(zeros(4096,10,'single'));
for t=1:N
 starts(:,t)=int32(round((S.prior{t}.rxStart(:)-p.t(:))*p.fs));
 f=((-2048:2047)'+center(t)-S.centersHz(t)/p.df)*p.df;
 ramp(:,t)=single(exp(2i*pi*f*p.Tp/2));
end
[d,~]=bm_table(ctx,1:1200,zeros(1200,10),zeros(1200,10),"CV",S);
fid=fopen(fullfile(here,'scene.bin'),'w','ieee-le');assert(fid>0);
fwrite(fid,4951200,'int32');fwrite(fid,[p.fs p.c p.fL p.k p.Tp p.df 2/true10_scale(S)],'double');
fwrite(fid,S.bpX,'double');fwrite(fid,S.bpY,'double');fwrite(fid,center,'int32');
fwrite(fid,reshape([real(ramp(:)).';imag(ramp(:)).'],[],1),'single');fwrite(fid,starts,'int32');fwrite(fid,d,'double');fclose(fid);
fid=fopen(fullfile(here,'geometry_reference.bin'),'w','ieee-le');
for b=1:120
 ids=(b-1)*10+(1:10);[a,j]=bm_prior_coeff(S.prior,p,ids(end),C,ids);tab=bm_table(ctx,ids,a,j,"PRIOR",S);
 fwrite(fid,tab(:,ids,:),'double');
end
fclose(fid);disp('SCENE_READY');
end
