function form_echo(destDir, limitsMHz, zeroMHz)
%FORM_ECHO 为同一数据生成只校相与校相去静态两版 32 脉冲 ISAR。
% 功能说明
%   恢复 radar.ISAR_imaging 归一化前的幅值以固定全程色标。
% 输入参数
%   destDir 为 echo.py 输出目录，limitsMHz 为升序拍频范围，zeroMHz 为相对距离零点。
% 输出参数
%   无。写入两份 MAT，幅度单位沿用源记录。
arguments
    destDir (1,1) string
    limitsMHz (1,2) double {mustBeFinite}
    zeroMHz (1,1) double {mustBeFinite}
end
p = load(fullfile(destDir,'input.mat'));
assert(mod(size(p.z,1),32)==0 && all(abs(diff(p.tSec)-p.priSec)<1e-10) && all(abs(p.ref)>0))
assert(~isfile(fullfile(destDir,'phase_only.mat')) && ~isfile(fullfile(destDir,'mean_removed.mat')))
keep = p.fMHz >= limitsMHz(1)-1e-7 & p.fMHz<=limitsMHz(2)+1e-7;
assert(nnz(keep)>=40 && nnz(keep)<=900)
freqMHz = p.fMHz(keep);
rangeM = (zeroMHz-freqMHz)*4.90463195112982;
assert(all(diff(freqMHz)<0) && all(diff(rangeM)>0))
x = double(p.z(:,keep)).*conj(p.ref./abs(p.ref));
refMHz = p.refMHz;
unit = p.unit;
assert(all(isfinite(x),'all'))
staticMean = mean(x,1);
y = x-staticMean;
assert(max(abs(mean(y,1))) < 1e-7)
tSec = mean(reshape(p.tSec,32,[]),1);
priSec = p.priSec;
dopplerHz = (-256:255)/(512*priSec);
wave = hanning(32);
for channel = 1:2
    if channel == 1
        matrix = x;
        file = 'phase_only';
    else
        matrix = y;
        file = 'mean_removed';
    end
    magnitude = zeros(512,numel(freqMHz),numel(tSec),'single');
    for k = 1:numel(tSec)
        a = matrix((k-1)*32+(1:32),:);
        shape = radar.ISAR_imaging(a,16,'HANNING');
        peakMv = sqrt(512*sum(abs(wave.*a).^2,'all')/sum(shape.^2,'all'))/sum(wave);
        magnitude(:,:,k) = single(peakMv * shape);
        checkMv = abs(sum(wave.*a,1))/sum(wave);
        assert(max(abs(double(magnitude(257,:,k))-checkMv)) < 2e-6*max(1,max(checkMv)))
    end
    fprintf('%s frames %d peak %.6f\n',file,numel(tSec),max(magnitude,[],'all'))
    save(fullfile(destDir,[file '.mat']),'magnitude','freqMHz','rangeM','dopplerHz','tSec','priSec','staticMean','unit','refMHz','zeroMHz','-v6')
end
end
