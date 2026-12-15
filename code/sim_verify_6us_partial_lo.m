function summary = sim_verify_6us_partial_lo(outDir)
%SIM_VERIFY_6US_PARTIAL_LO 对比低速四点目标的同带宽与异带宽去斜成像。
%
% 功能说明：
%   用相同的运动轨迹、矩形窗和整数 RCMC 运行五种配置。分辨率取原图
%   最大峰的半功率全宽。NCC 在公共距离与多普勒网格上用线性互相关去平移。
%
% 输入参数：
%   outDir - 可选标量 string 或字符行向量，缺省或空时只计算和打印。
%
% 输出参数：
%   summary - 标量结构，含场景、转角和 1×5 modes 结构数组。位置为相对
%             先验距离 (m) 和特显点补偿后的多普勒 (Hz)，样点索引从 1 开始。

if nargin < 1 || isempty(outDir), outDir = ""; end
assert(isStringScalar(outDir) || ischar(outDir) && isrow(outDir), ...
    'RV_ISAR_Path:InvalidOutputDirectory','outDir 必须是单个目录路径。');
outDir = string(outDir);
names = ["full_8ghz_6us_ref","same_6ghz_4p5us_ref","partial_fixed_lo_4096", ...
    "partial_moving_q400_4096","partial_moving_q400_2048"];
cfg = rv_isar_default_config();
cfg.targets.R0 = 10050;
cfg.targets.v_Mach = 10/340;
cfg.targets.a_g = 0;
cfg.targets.motionLosAngleDeg = 0;
cfg.scatterer.modelTypes = @scatterermodel.configs.cfg_legacy_ZXT4;
cfg.isar.fs = 2e9; % 37.5 ns 偏置在旧固定本振的高采样栅格上精确落点。
cfg.isar.T = 80e-6; % 只缩短快时间记录，完整覆盖 67 至 73 us 附近的回波。
cfg.isar.Ta = 1e-3;
cfg.isar.Na = 32;
cfg.isar.fs_scope = 200e6;
cfg.isar.echoMode = "fastTimeExact";
cfg.isar.frequencyBiasHz = 50e6;
cfg.isar.priorAccelerationMps2 = 0;
cfg.isar.bodyRotationMode = "spin";
cfg.isar.spinFrequencyHz = 0.65;
cfg.isar.postprocess.timeMarginSamples = 0;
cfg.isar.postprocess.cropCenterOffsetBinsEffective = 0;
cfg.isar.postprocess.hrrfBins = 1024;
cfg.isar.postprocess.rcmcCorrelationPoints = 2048;
cfg.isar.postprocess.rangeMigrationMode = "FFT2048_SINGLE";
cfg.isar.postprocess.rangeAlignmentMode = "INTEGER";
cfg.isar.postprocess.phaseCompensationMode = "VARIANCE_UNIT";
cfg.isar.postprocess.windowType = "NO";

a = cfg.isar;
cpiSec = a.Na*a.Ta;
summary = struct('model',"cfg_legacy_ZXT4",'rangeM',cfg.targets.R0,'velocityMps',10, ...
    'accelerationMps2',0,'prfHz',1/a.Ta,'pulseCount',a.Na,'cpiSec',cpiSec, ...
    'fsHighHz',a.fs,'fsScopeHz',a.fs_scope,'recordSec',a.T,'echoMode',a.echoMode, ...
    'biasHz',a.frequencyBiasHz,'rotationMode',a.bodyRotationMode,'spinHz',a.spinFrequencyHz, ...
    'spinCpiDeg',360*a.spinFrequencyHz*cpiSec, ...
    'spinFirstToLastDeg',360*a.spinFrequencyHz*(a.Na-1)*a.Ta, ...
    'nccMethod',"Linear FFT correlation of mean-subtracted amplitudes on the 4096 grid", ...
    'resolutionMethod',"Strongest peak, linear half-power crossings on native grids");
fprintf('ZXT4 | %.1f m/s | %.3f Hz spin | %.5f deg/CPI, %.5f deg first to last\n', ...
    summary.velocityMps,summary.spinHz,summary.spinCpiDeg,summary.spinFirstToLastDeg);
images = cell(size(names));
for k = 1:numel(names)
    cfg.isar = mode_config(a,k);
    result = rv_isar_run(cfg);
    s = result.isar.scene;
    assert(result.isar.post.valid && result.isar.post.phaseReferenceMode == "VARIANCE_UNIT", ...
        'RV_ISAR_Path:InvalidPartialImage','未获得有效特显点图像。');
    [m,images{k}] = measure_mode(names(k),result.isar);
    if k == 1
        rangeM = s.commonRangeAxisM;
        dopplerHz = s.slowTimeDopplerAxisHz;
        summary.nccGridStepM = s.sharedParameters.rangeBinSpacingM;
        summary.nccGridStepHz = dopplerHz(2)-dopplerHz(1);
        summary.modes = repmat(m,size(names));
    end
    summary.modes(k) = m;
end
for k = 1:numel(names)
    m = summary.modes(k);
    [m.nccSame6,m.shiftSame6Bins] = registered_ncc(images{k},images{2});
    [m.nccFull8,m.shiftFull8Bins] = registered_ncc(images{k},images{1});
    summary.modes(k) = m;
    fprintf(['%s | %.3f GHz | nominal / theory 3dB / measured 3dB: %.2f / %.2f / %.2f mm, ' ...
        '%.2f / %.2f / %.2f Hz | NCC 6/8 %.6f / %.6f | CV/CA %.6f / %.6f\n'], ...
        m.name,m.effectiveBandwidthHz/1e9,m.rangeRayleighMm,m.rangeTheory3dBMm,m.range3dBMm, ...
        m.azimuthRayleighHz,m.azimuthTheory3dBHz,m.azimuth3dBHz,m.nccSame6,m.nccFull8, ...
        m.phaseNccCV,m.phaseNccCA);
    fprintf('  G6 %.2f / %d bins | window %.3f m | main peak %.6g | points (m, Hz, dB)', ...
        m.maxRcmcBins,m.searchRadiusBins,m.rangeWindowM,m.peakAmplitude);
    fprintf('  (%+.4f, %+.2f, %.2f)',[[m.points.rangeM];[m.points.dopplerHz];[m.points.peakDb]]);
    fprintf('\n');
    if m.tickJumpBins > 0
        fprintf('  400 MHz tick %.4f bins | spare %.4f bins per jump, %.1f bins vs observed max\n', ...
            m.tickJumpBins,m.tickMarginBins,m.searchRadiusBins-m.maxRcmcBins);
    end
end
if strlength(outDir) > 0
    if ~isfolder(outDir), mkdir(outDir); end
    plot_comparison(images,rangeM,dopplerHz,summary.modes,fullfile(outDir,'sim_6us_isar_compare.png'));
    fid = fopen(fullfile(outDir,'sim_6us_summary.json'),'w','n','UTF-8');
    assert(fid >= 0,'RV_ISAR_Path:SummaryOpenFailed','无法写入仿真汇总。');
    fileCleanup = onCleanup(@()fclose(fid));
    fprintf(fid,'%s\n',jsonencode(summary,'PrettyPrint',true));
end
end

function a = mode_config(a,k)
%MODE_CONFIG 保持运动与偏置一致，只改变波形、截窗和 FFT 参数。
a.fL = 10e9;
a.fH = 18e9;
a.Tr = 6e-6;
p = a.postprocess;
p.timeWindowSamples = 900;
p.rangeFftPoints = 4096;
p.rcmcSearchRadiusBins = 80;
p.loTrackingMode = "FIXED_FIRST_PULSE";
p.cropWindowMode = "MOVING_VELOCITY";
if k == 1
    p.timeWindowSamples = 1200;
elseif k == 2
    a.fL = 12e9;
    a.Tr = 4.5e-6;
else
    a.lo = struct('fL',12e9,'fH',18e9,'Tr',4.5e-6);
end
if k >= 4
    p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
    p.loQuantizationHz = 400e6;
    p.timeWindowMode = "MOVING_PULSE";
    p.cropWindowMode = "FIXED_FIRST_PULSE";
end
if k == 5
    p.rangeFftPoints = 2048;
    p.rcmcSearchRadiusBins = 40;
end
a.postprocess = p;
end

function [m,commonImage] = measure_mode(name,res)
%MEASURE_MODE 在原始距离网格上提取四个独立峰，计算分辨率与量化余量。
s = res.scene;
p = s.sharedParameters;
w = isarpath_resolve_waveform(s.cfg);
post = res.post;
img = post.image{1};
c = s.cfg.propagationSpeed;
nominalM = c/(2*w.effectiveBandwidthHz);
nominalHz = 1/(s.cfg.Na*s.cfg.Ta);
% 排除矩形窗的强旁瓣，保护区按分辨单元确定，不使用真值定位。
opts = struct('RangeGuardHalfSpan',3*nominalM,'CrossRangeGuardHalfSpan',3*nominalHz, ...
    'RangeUnit',"m",'CrossRangeUnit',"Hz");
quality = radar.assess_isar_scatterer_resolution(img,s.commonRangeAxisM, ...
    s.slowTimeDopplerAxisHz,4,opts);
assert(quality.detectedPeakCount == 4,'RV_ISAR_Path:MissingPeaks','不能定位四个独立峰。');
peaks = quality.peaks;
points = struct('rangeM',num2cell(peaks.rangeCoordinate.'), ...
    'dopplerHz',num2cell(peaks.crossRangeCoordinate.'),'peakDb',num2cell(20*log10(peaks.peakAmplitude.')), ...
    'rangeBin',num2cell(peaks.peakColumn.'),'dopplerBin',num2cell(peaks.peakRow.'));
geometry = s.crossRangeGeometry;
tickJumpBins = 0;
tickMarginBins = 0;
if ~isempty(s.priors.loTicksPerPulse)
    tickJumpBins = s.cfg.kr/p.loQuantizationHz/p.frequencyBinSpacingHz;
    tickMarginBins = p.rcmcSearchRadiusBins-tickJumpBins;
end
% 主峰幅度沿用距离 FFT 除以窗长，再按实际脉冲数归一，保留相对增益。
aligned = post.phaseCompensatedHrrf{1};
peakAmplitude = abs(sum(aligned(:,points(1).rangeBin).* ...
    exp(-2j*pi*points(1).dopplerHz*s.slowTimeRelativeSec)))/s.cfg.Na;
m = struct('name',name,'echo',w.echo,'lo',w.lo,'effectiveCenterHz',w.effectiveCenterHz, ...
    'effectiveBandwidthHz',w.effectiveBandwidthHz,'effectiveRateRadps',geometry.effectiveRateRadps, ...
    'effectiveCpiDeg',rad2deg(geometry.effectiveRateRadps*s.cfg.Na*s.cfg.Ta), ...
    'loTrackingMode',p.loTrackingMode,'cropWindowMode',p.cropWindowMode, ...
    'timeWindowMode',p.timeWindowMode,'timeMarginSamples',p.timeMarginSamples, ...
    'timeWindowSamples',p.timeWindowSamples,'rangeFftPoints',p.rangeFftPoints, ...
    'hrrfBins',p.hrrfBins,'cropCenterOffsetBinsEffective',p.cropCenterOffsetBinsEffective, ...
    'rangeAlignmentMode',p.rangeAlignmentMode,'phaseCompensationMode',p.phaseCompensationMode, ...
    'rangeWindowM',p.hrrfBins*p.rangeBinSpacingM,'rangeBinM',p.rangeBinSpacingM, ...
    'rangeRayleighMm',1e3*nominalM,'rangeTheory3dBMm',0.885893*1e3*nominalM, ...
    'range3dBMm',1e3*peaks.range3dBWidth(1),'azimuthRayleighHz',nominalHz, ...
    'azimuthTheory3dBHz',0.885893*nominalHz,'azimuth3dBHz',peaks.crossRange3dBWidth(1), ...
    'azimuthRayleighM',geometry.nominalResolutionM, ...
    'azimuthTheory3dBM',0.885893*geometry.nominalResolutionM, ...
    'azimuth3dBM',geometry.nominalResolutionM*peaks.crossRange3dBWidth(1)/nominalHz, ...
    'peakAmplitude',peakAmplitude,'points',points, ...
    'maxRcmcBins',max(abs(post.rangeMigrationBins)),'searchRadiusBins',p.rcmcSearchRadiusBins, ...
    'tickJumpBins',tickJumpBins,'tickMarginBins',tickMarginBins, ...
    'phaseNccCV',phase_ncc(res,"MODEL_CV"),'phaseNccCA',phase_ncc(res,"MODEL_CA"), ...
    'nccSame6',0,'nccFull8',0,'shiftSame6Bins',[],'shiftFull8Bins',[]);
commonImage = img;
if p.rangeFftPoints == 2048
    % 在复 HRRP 上重建半 bin，取与 4096 点 FFT 完全相同的 5.625 m 视场。
    first = p.hrrfBins/4 + 1;
    columns = first:first+p.hrrfBins/2-1;
    shifted = isar_physical_fractional_shift(aligned,0.5*ones(s.cfg.Na,1));
    fine = zeros(size(aligned),'like',aligned);
    fine(:,1:2:end) = aligned(:,columns);
    fine(:,2:2:end) = shifted(:,columns);
    commonImage = isarpath_azimuth_fft(fine,p);
end
end

function rho = phase_ncc(res,mode)
%PHASE_NCC 在相同的 G6 结果上切换相位补偿器并比较幅度像。
p = res.sharedParameters;
p.phaseCompensationMode = mode;
post = res.post;
focused = isarpath_phase_compensate(post.hrrfAligned{1},p,res.cfg,res.scene.priors, ...
    res.scene.pulseTimeSec,post.rangeMigrationBins.',post.cropCenterBins.');
rho = registered_ncc(isarpath_azimuth_fft(focused,p),post.image{1});
end

function [rho,shiftBins] = registered_ncc(img,ref)
%REGISTERED_NCC 全图去均值、零延拓线性互相关，返回配准位移 [多普勒, 距离]。
assert(isequal(size(img),size(ref)),'NCC 输入网格必须一致。');
x = img - mean(img(:));
y = ref - mean(ref(:));
den = norm(x,'fro')*norm(y,'fro');
assert(isfinite(den) && den > 0,'RV_ISAR_Path:InvalidNccImage','NCC 要求非恒定的有限幅度图。');
[nr,nc] = size(x);
cc = real(ifft2(fft2(y,2*nr,2*nc).*conj(fft2(x,2*nr,2*nc))));
[best,idx] = max(cc(:));
[row,col] = ind2sub(size(cc),idx);
shiftBins = mod([row,col]-1+[nr,nc],2*[nr,nc])-[nr,nc];
rho = min(1,best/den);
end

function plot_comparison(images,x,y,modes,file)
%PLOT_COMPARISON 在统一坐标和幅度尺度上标注四点，并比较主峰距离切片。
fig = figure('Visible','off','Color','w','Position',[60 60 1500 820]);
figCleanup = onCleanup(@()close(fig));
layout = tiledlayout(fig,2,3,'TileSpacing','compact','Padding','compact');
title(layout,'ZXT4   |   10 m/s   |   32 pulses at 1 kHz   |   +50 MHz', ...
    'FontWeight','bold','FontSize',16);
labels = ["8 GHz reference","6 GHz reference","Partial / fixed LO", ...
    "Partial / 400 MHz LO","Partial / 400 MHz LO"];
colormap(fig,turbo(256));
for k = 1:5
    ax = nexttile(layout);
    imagesc(ax,x,y,20*log10(max(images{k},1e-6)),[-30 0]);
    set(ax,'YDir','normal','XLim',[-0.72 0.9],'YLim',[-155 155],'FontSize',10);
    hold(ax,'on');
    pts = modes(k).points;
    plot(ax,[pts.rangeM],[pts.dopplerHz],'wo','MarkerSize',13,'LineWidth',0.8);
    title(ax,sprintf('%s  |  %d FFT',labels(k),modes(k).rangeFftPoints));
    subtitle(ax,sprintf('NCC vs 6 GHz %.4f   /   vs 8 GHz %.4f',modes(k).nccSame6,modes(k).nccFull8));
    xlabel(ax,'Range offset (m)');
    ylabel(ax,'Doppler (Hz)');
    bar = colorbar(ax);
    bar.Label.String = 'dB';
end
ax = nexttile(layout);
hold(ax,'on');
styles = ["-","--",":","-.","-"];
for k = 1:5
    [~,idx] = max(images{k}(:));
    [row,col] = ind2sub(size(images{k}),idx);
    plot(ax,1e3*(x-x(col)),20*log10(max(images{k}(row,:),1e-6)),styles(k), ...
        'LineWidth',1.5,'DisplayName',sprintf('%s, %d',labels(k),modes(k).rangeFftPoints));
end
yline(ax,-3.0103,'k:','HandleVisibility','off');
grid(ax,'on');
axis(ax,[-55 55 -30 1]);
title(ax,'Range response at the strongest peak');
xlabel(ax,'Offset from peak bin (mm)');
ylabel(ax,'Relative amplitude (dB)');
legend(ax,'Location','south','FontSize',8);
exportgraphics(fig,file,'Resolution',150);
end
