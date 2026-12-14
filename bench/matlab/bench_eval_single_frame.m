function result = bench_eval_single_frame(cfg)
%BENCH_EVAL_SINGLE_FRAME 对一帧实测 HRRP 成像并与理想参考做二维循环互相关。
%
% 功能说明：
%   复用工程的仿真和相位补偿链路，用去均值、全图归一化 FFT 互相关估计平移。
%   按 BIN 距离描述符将 t=0 真值排到实测槽序，缺少描述符时使用配置顺序。
%
% 输入参数：
%   cfg - JSON 路径或标量 struct。sessionDir 为会话目录。binFile 指定
%         完整 BIN，或以 binIndex 选择按写入时间排序的完整帧（从 1 开始，
%         默认 last）。启动器按 fpgaRoot 加载 repo/script/read_hrrp.m。
%         mode 默认 A，waveform 默认 zxt4，可选 rcs10。rcmcRadius 单位 bin，
%         A 默认 250，B 默认 80。phaseComp 默认 auto，可选 model_ca。
%         targetsJson 路径、customTargets 结构数组、targetIndices 一基向量
%         三选一，默认全部 10 个目标。noPlots 默认 false。离线可注入
%         measuredIq (32×1024×N 复数，N 为 1..10)、measuredMeta (标量 struct)
%         和按实测槽序排列的 referenceImages (256×1024×N 幅度图)。
%
% 输出参数：
%   result - 标量 struct，含 CSV、JSON、PNG 路径及逐目标 metrics。
%            targetId 为零基实测槽号，truthId 为对应真值列表中的 id。
%            shiftRgBins / shiftAzBins 为实测相对参考的有符号循环位移，
%            alignRgBins / alignAzBins 为指南中对实测图施加的非负循环移位。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
mustBeNonzeroLengthText(cfg.sessionDir);
if ~isfield(cfg,'mode'), cfg.mode = 'A'; end
if ~isfield(cfg,'waveform'), cfg.waveform = 'zxt4'; end
if ~isfield(cfg,'phaseComp'), cfg.phaseComp = 'auto'; end
if ~isfield(cfg,'noPlots'), cfg.noPlots = false; end
if ~isfield(cfg,'binIndex'), cfg.binIndex = 'last'; end
mode = upper(string(cfg.mode));
waveform = lower(string(cfg.waveform));
phase = lower(string(cfg.phaseComp));
mustBeTextScalar(mode);
mustBeTextScalar(waveform);
mustBeTextScalar(phase);
mustBeMember(mode,["A","B"]);
mustBeMember(waveform,["zxt4","rcs10"]);
mustBeMember(phase,["auto","model_ca"]);
validateattributes(cfg.noPlots,{'numeric','logical'},{'scalar','binary'});
if mode == "A"
    tracking = "MOVING_QUANTIZED_400MHZ";
    crop = "FIXED_FIRST_PULSE";
    radius = 250;
else
    tracking = "FIXED_FIRST_PULSE";
    crop = "MOVING_VELOCITY";
    radius = 80;
end
if isfield(cfg,'loTrackingMode'), assert(strcmp(cfg.loTrackingMode,tracking),'本振模式不一致。'); end
if isfield(cfg,'cropWindowMode'), assert(strcmp(cfg.cropWindowMode,crop),'截窗模式不一致。'); end
if isfield(cfg,'rcmcRadius'), radius = cfg.rcmcRadius; end
validateattributes(radius,{'numeric'},{'integer','scalar','>=',0,'<=',1024});
[iq,meta,binFile] = measured_frame(cfg);
validateattributes(iq,{'numeric'},{'nonempty','finite'});
assert(ndims(iq) <= 3 && size(iq,1) == 32 && size(iq,2) == 1024, ...
    'bench:IqShape','距离像须为 32×1024×N。');
validateattributes(meta,{'struct'},{'scalar'});
n = size(iq,3);

[simCfg,summary] = bench_apply_targets_config(rv_isar_default_config(),cfg);
assert(n <= summary.targetCount && n <= 10,'bench:TargetCount','实测目标数超过参考场景或 10 个目标。');
order = match_truth_slots(meta,summary.targets,n);
base = simCfg.targets.targetIndices;
if isempty(base), base = (1:summary.targetCount).'; end
% 先重排再建场景，保证逐槽本振频偏、加速度先验与实测数据一致。
simCfg.targets.targetIndices = base(order);
targets = summary.targets(order);
simCfg.switches.runMode = "isar";
simCfg.isar.bodyRotationMode = "coneSpin";
simCfg.isar.Na = 32;
p = simCfg.isar.postprocess;
p.loTrackingMode = tracking;
p.cropWindowMode = crop;
p.timeWindowMode = "MOVING_PULSE";
p.rcmcSearchRadiusBins = radius;
useModel = phase == "model_ca" || waveform == "rcs10";
p.phaseCompensationMode = "VARIANCE_UNIT";
if useModel, p.phaseCompensationMode = "MODEL_CA"; end
simCfg.isar.postprocess = p;
if waveform == "rcs10"
    simCfg.scatterer.modelTypes = "rcs_cone";
    simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
end
if isfield(cfg,'referenceImages')
    assert(~useModel,'bench:Reference','MODEL_CA 需要完整仿真先验。');
    validateattributes(cfg.referenceImages,{'numeric'},{'finite','nonempty'});
    assert(ndims(cfg.referenceImages) <= 3 && size(cfg.referenceImages,3) == n && ...
        size(cfg.referenceImages,1) == 32*p.slowTimeZeroPaddingFactor && ...
        size(cfg.referenceImages,2) == 1024,'bench:Reference','参考图像尺寸不符。');
    images = num2cell(cfg.referenceImages,[1,2]);
else
    scene = rv_isar_build_scene(simCfg);
    if useModel, scene.cfgISAR.priorAccelerationMps2 = scene.truth.a_radial; end
    ref = rv_isar_run(scene);
    isarScene = ref.isar.scene;
    post = ref.isar.post;
    p = isarScene.sharedParameters;
    images = post.image;
    assert(n == numel(images),'bench:TargetCount','实测与参考图像数量不一致。');
end

outDir = fullfile(string(cfg.sessionDir),"eval_single");
if ~isfolder(outDir), mkdir(outDir); end
[~,key] = fileparts(tempname(outDir));
stem = fullfile(outDir,"eval_" + string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')) + "_" + key);
metrics = repmat(struct('targetId',0,'truthId',0,'ncc',0,'shiftRgBins',0,'shiftAzBins',0, ...
    'alignRgBins',0,'alignAzBins',0),n,1);
pngPaths = strings(0,1);
for k = 1:n
    h = double(iq(:,:,k));
    if useModel
        prior = isarpath_prior_phase(isarScene.cfg,isarScene.priors(k), ...
            isarScene.pulseTimeSec,p,post.rangeMigrationBins(k,:).', ...
            'MODEL_CA',post.cropCenterBins(k,:).');
        h = isarpath_phase_compensate(h,p,prior);
    else
        h = isarpath_phase_compensate(h,p);
    end
    measured = abs(isarpath_azimuth_fft(h,p));
    ideal = abs(double(images{k}));
    m = image_metrics(ideal,measured,k-1,targets(k).id);
    metrics(k) = m;
    fprintf('Target %d NCC %.5f shiftRgBins %+d shiftAzBins %+d\n', ...
        m.targetId,m.ncc,m.shiftRgBins,m.shiftAzBins);
    if ~cfg.noPlots
        pngPaths(k,1) = stem + "_target_" + (k-1) + ".png";
        plot_comparison(ideal,measured,m,pngPaths(k));
    end
end
result = struct('mode',mode,'waveform',waveform,'phaseComp',p.phaseCompensationMode, ...
    'loTrackingMode',tracking,'cropWindowMode',crop,'rcmcRadius',radius, ...
    'binFile',binFile,'measuredMeta',meta,'targetCount',n,'targets',targets, ...
    'metrics',metrics,'csvPath',stem + ".csv", ...
    'jsonPath',stem + ".json",'pngPaths',pngPaths);
writetable(struct2table(metrics),result.csvPath,'Encoding','UTF-8');
[fid,msg] = fopen(result.jsonPath,'w','n','UTF-8');
assert(fid >= 0,'bench:Output','%s',msg);
closeFile = onCleanup(@() fclose(fid));
fprintf(fid,'%s\n',jsonencode(result));
fprintf('EVAL_SINGLE_DONE %s\n',result.jsonPath);
end

function order = match_truth_slots(meta,targets,n)
%MATCH_TRUTH_SLOTS 将参考目标按实测槽序排列。
% 功能说明：全检时按初距排序以消除共同距离偏差，漏检时按最近初距匹配。
% 输入参数：meta 为含可选 rangeQ27_5 的 1×1 struct，targets 为真值结构向量，
%           n 为实测目标数，距离描述符单位为 1/32 m。
% 输出参数：order 为 n×1 double 一基真值索引向量。
order = (1:n).';
if ~isfield(meta,'rangeQ27_5'), return; end
validateattributes(meta.rangeQ27_5,{'numeric'},{'real','finite','vector','numel',n});
measured = double(meta.rangeQ27_5(:))/32;
ranges = [targets.R0_m];
if n == numel(targets)
    [~,slots] = sort(measured);
    [~,byRange] = sort(ranges);
    order(slots) = byRange;
else
    [~,order] = min(abs(measured-ranges),[],2);
    assert(numel(unique(order)) == n,'bench:TargetMatch', ...
        '实测距离无法唯一对应真值，请用 targetsJson 指定本帧目标。');
end
end

function [iq,meta,file] = measured_frame(cfg)
if isfield(cfg,'measuredIq')
    iq = cfg.measuredIq;
    meta = struct();
    if isfield(cfg,'measuredMeta'), meta = cfg.measuredMeta; end
    file = "";
    return
end
% 路径由批处理启动器设置，函数内不改变调用者的 MATLAB 搜索路径。
reader = which('read_hrrp');
assert(~isempty(reader),'bench:Reader','请在启动时加载 FPGA_ROOT/repo/script/read_hrrp.m。');
if isfield(cfg,'fpgaRoot')
    % fileattrib 从当前工作目录解析相对路径，同时折叠分隔符与 ..。
    [found,expected] = fileattrib(fullfile(cfg.fpgaRoot,'repo','script','read_hrrp.m'));
    assert(found && isscalar(expected) && strcmpi(reader,expected.Name), ...
        'bench:Reader','当前 read_hrrp 与指定 FPGA 工程不匹配。');
end
if isfield(cfg,'binFile') && strlength(string(cfg.binFile)) > 0
    file = string(cfg.binFile);
    [iq,meta] = read_hrrp(file);
    return
end
bins = dir(fullfile(cfg.sessionDir,'cpi_*.bin'));
counts = 1:10;
lengths = 8*ceil((16+12*counts)/8) + 32*1024*8*counts;
bins = bins(ismember([bins.bytes],lengths));
[~,order] = sort([bins.datenum]);
index = string(cfg.binIndex);
if strcmpi(index,"last")
    order = flip(order);
    wanted = 1;
else
    wanted = str2double(index);
    validateattributes(wanted,{'double'},{'scalar','integer','positive','finite'});
end
found = 0;
for j = order(:).'
    file = fullfile(bins(j).folder,bins(j).name);
    try
        [iq,meta] = read_hrrp(file);
    catch cause
        if ~startsWith(cause.identifier,'HRRP:') || strcmp(cause.identifier,'HRRP:Open')
            rethrow(cause);
        end
        continue
    end
    found = found+1;
    if found == wanted, return; end
end
error('bench:NoFrame','未找到指定的完整 CPI 帧。');
end

function m = image_metrics(ideal,measured,id,truthId)
%IMAGE_METRICS 计算目标图像的相关系数及对齐偏移。
% 功能说明：根据二维归一化循环互相关的峰值定位相对位移。
% 输入参数：ideal、measured 为等尺寸二维幅度图，id、truthId 为标量编号。
% 输出参数：m 为 1×1 struct，含相关系数、目标编号和双轴偏移量 (bin)。
a = ideal-mean(ideal(:));
b = measured-mean(measured(:));
scale = norm(a(:))*norm(b(:));
assert(isfinite(scale) && scale > 0,'bench:Ncc','目标 %d 的图像无有效起伏。',id);
xc = real(ifft2(fft2(a).*conj(fft2(b))))/scale;
[score,idx] = max(xc(:));
[row,col] = ind2sub(size(xc),idx);
dims = size(xc);
shift = mod([1-row,1-col]+floor(dims/2),dims)-floor(dims/2);
m = struct('targetId',id,'truthId',truthId,'ncc',min(1,score),'shiftRgBins',shift(2), ...
    'shiftAzBins',shift(1),'alignRgBins',col-1,'alignAzBins',row-1);
end

function plot_comparison(ideal,measured,m,file)
fig = figure('Visible','off','Color','w','Position',[50,50,1200,400]);
release = onCleanup(@() close(fig));
layout = tiledlayout(fig,1,2);
images = {ideal,circshift(measured,[m.alignAzBins,m.alignRgBins])};
labels = ["Ideal","Measured, aligned"];
for k = 1:2
    ax = nexttile(layout);
    x = images{k};
    imagesc(ax,20*log10(max(x/max(x(:)),1e-3)),[-60,0]);
    axis(ax,'xy');
    xlabel(ax,'Range bin');
    ylabel(ax,'Doppler bin');
    title(ax,labels(k));
    colorbar(ax);
end
title(layout,sprintf('Target %d   NCC %.4f   Range %+d   Doppler %+d (bins)', ...
    m.targetId,m.ncc,m.shiftRgBins,m.shiftAzBins));
exportgraphics(fig,file,'Resolution',150);
end
