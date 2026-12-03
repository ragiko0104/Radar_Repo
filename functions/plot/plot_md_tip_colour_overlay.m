function [fig, audit, fit, savedPath] = plot_md_tip_colour_overlay(one, rho, plotOpts, saveOpts)
%PLOT_MD_TIP_COLOUR_OVERLAY 叠加锥尖门谱、物理真值与峰值谐波拟合。
%
% 功能说明：
%   使用 5 s 的 50 个实测峰值估计谐波，只绘制前 3 s；审计采样、字体与图元。
% 输入参数：
%   one - 标量 struct，md_track_extract_tip 的单场景 sceneResults 元素。
%   rho - 标量 double，3 s 原始峰值与理论轨迹的零时延相关系数。
%   plotOpts - 可选，标量 struct，visible 默认 'on'。
%   saveOpts - 可选，标量 struct，共享导出选项；saveFig=true 时额外导出同名 FIG。
% 输出参数：
%   fig - 标量 Figure。audit - 单行 table，含拟合误差 (Hz) 和图像路径。
%   fit - 标量 struct，含频率 (Hz)、时间原点 (s) 和系数；savedPath - 标量 string。

if nargin < 3 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 4 || isempty(saveOpts), saveOpts = struct(); end
visible = 'on';
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
q=one.scene;X=one.tracks;G=one.truth;
t=X.receiveMidpointSec;observed=X.extractedTipPeakHz;
take=t<=3;dense=G.slowTimeSec<=3;grid=(0:.001:3)';
step=median(diff(t));nyquist=1/(2*step);frequencies=.5:.5:4.5;
assert(numel(t)==50&&nnz(take)==30&&max(frequencies)<nyquist);
origin=mean(t);A=fit_matrix(t,origin,frequencies);
coefficient=A\observed;
fitAtPeaks=A*coefficient;curve=fit_matrix(grid,origin,frequencies)*coefficient;
fit=struct('caseId',q.caseId,'method',"HARMONIC_LS_FROM_EXTRACTED_PEAKS", ...
    'frequenciesHz',frequencies,'timeOriginSec',origin,'coefficient',coefficient, ...
    'fitCpiCount',numel(t),'fitUsesTheoreticalTrajectory',false, ...
    'affectsProcessingOrOriginalCorrelation',false);
residual=fitAtPeaks-observed;
colours=turbo(256);
span=max(50,25*ceil((max(abs([G.tipPhysicalDopplerHz;observed]))+25)/25));
span=min(span,250);tick=25;if span>100,tick=50;end
top=sprintf('自旋 %g Hz，进动 %g Hz，半锥角 %g°', ...
    q.spinFrequencyHz,q.precessionFrequencyHz,q.precessionHalfAngleDeg);
if q.swingAmplitudeDeg>0
    top={top,sprintf('固定Z轴摆动 ±%g°，%g Hz',q.swingAmplitudeDeg,q.swingFrequencyHz)};
end
fig=figure('Visible',visible,'Color','w','Position',[30 30 1440 1100]);
try
    layout=tiledlayout(fig,1,1,'Padding','compact');ax=nexttile(layout);hold(ax,'on');
    power=one.tipGatePower(:,take);
    db=10*log10(max(power./max(power,[],1),1e-12));
    im=imagesc(ax,t(take),one.dopplerHz,db);im.AlphaData=1;im.Tag='saved_tip_spectrum';
    ax.Color=colours(1,:);axis(ax,'xy');colormap(ax,colours);clim(ax,[-10 0]);
    h1=plot(ax,G.slowTimeSec(dense),G.tipPhysicalDopplerHz(dense),'w--', ...
        'LineWidth',2.2,'Tag','physical_theory');
    h2=plot(ax,grid,curve,'-','Color',[0 .88 1], ...
        'LineWidth',2.2,'Tag','peak_harmonic_fit');
    h3=plot(ax,t(take),observed(take),'o','LineStyle','none', ...
        'MarkerSize',7.5,'MarkerEdgeColor',[.05 .05 .05], ...
        'MarkerFaceColor','w','LineWidth',1.3,'Tag','extracted_peak_markers');
    bar=colorbar(ax);bar.FontSize=30;bar.Ticks=[-10 -5 0];
    % Use a dark dashed legend sample so the white theory line remains legible
    % in a transparent legend against the figure's white margin.
    theoryKey=plot(ax,NaN,NaN,'--','Color',[.25 .25 .25], ...
        'LineWidth',h1.LineWidth,'Tag','theory_legend_sample');
    legend(ax,[theoryKey h2 h3],{'理论轨迹','峰值拟合','提取峰值'}, ...
        'Location','southoutside','Orientation','horizontal','FontSize',30, ...
        'FontName','Microsoft YaHei','Color','none','Box','off', ...
        'TextColor','k','AutoUpdate','off');
    xlim(ax,[0 3]);xticks(ax,0:.5:3);ylim(ax,[-span span]);yticks(ax,-span:tick:span);
    title(ax,top,'FontSize',30,'FontWeight','normal','FontName','Microsoft YaHei');
    subtitle(ax,sprintf('R = %.6f',rho),'FontSize',30,'FontName','Microsoft YaHei');
    ax.FontSize=30;ax.FontName='Microsoft YaHei';ax.LineWidth=1.2;ax.TickDir='out';
    ax.XLabel.String='';ax.YLabel.String='';set(findall(fig,'Type','text'),'FontSize',30);
    fonts=arrayfun(@(h) double(h.FontSize),findall(fig,'-property','FontSize'));
    assert(all(abs(fonts-30)<1e-9)&&isempty(ax.XLabel.String)&&isempty(ax.YLabel.String));
    assert(numel(h3.XData)==30&&numel(h2.XData)==3001&&im.AlphaData==1);
    drawnow;
    savedPath = save_output_artifact(fig, "figure", saveOpts, q.caseId+"_colour_3s");
    if strlength(savedPath) > 0 && isfield(saveOpts, 'saveFig') && saveOpts.saveFig
        [~, stem, ext] = fileparts(savedPath);
        if ~strcmpi(ext, '.fig')
            save_output_artifact(fig, "figure", struct('enable',true,'dir',saveOpts.dir,'format','fig'), stem);
        end
    end
    audit=table(q.caseId,rho,numel(t),nnz(take),size(A,2),nyquist, ...
        sqrt(mean(residual(take).^2)),sqrt(mean(residual.^2)), ...
        max(abs(residual(take))),savedPath, ...
        'VariableNames',{'caseId','originalPeakTheoryR3s','fitCpiCount', ...
        'displayedCpiCount','fitParameterCount','peakSamplingNyquistHz', ...
        'fitRms3sHz','fitRms5sHz','maximumFitResidual3sHz','colourImage'});
catch err
    close(fig);
    rethrow(err);
end
end

function A=fit_matrix(t,origin,frequencies)
t=t(:);phase=2*pi*t*frequencies;
A=[ones(size(t)),t-origin,cos(phase),sin(phase)];
end
