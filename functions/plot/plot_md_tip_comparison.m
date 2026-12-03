function [figs, savedPaths] = plot_md_tip_comparison(inputData, plotOpts, saveOpts)
%PLOT_MD_TIP_COMPARISON 绘制单场景理论对比图或多场景锥尖轨迹总览。
%
% 功能说明：
%   单场景显示前 3 s 的理论、耦合近似与提取峰值；提取结果或场景 cell 每四个场景生成一组三幅总览。
% 输入参数：
%   inputData - 单场景 one struct、含 sceneResults 的提取结果，或 N×1 场景 cell。
%   plotOpts - 可选，标量 struct，visible 默认 'on'；rho 可指定单场景的相关系数。
%   saveOpts - 可选，标量 struct，支持共享保存选项及同名 saveFig，多图时 fileName 为前缀。
% 输出参数：
%   figs - F×1 Figure 句柄，savedPaths - F×1 string，主格式导出路径。

if nargin < 2 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 3 || isempty(saveOpts), saveOpts = struct(); end
visible = 'on';
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
singleScene = isstruct(inputData) && isfield(inputData, 'scene');
if singleScene
    names = string(inputData.scene.caseId) + "_comparison_3s";
    position = [30 30 1440 1100];
else
    if iscell(inputData), scenes = inputData; else, scenes = inputData.sceneResults; end
    assert(iscell(scenes), 'MD_ZT:SceneResults', 'sceneResults 必须为场景 cell。');
    stems = ["tip_slowtime_doppler"; "tip_physical_doppler"; "tip_range_track"];
    pages = max(1, ceil(numel(scenes)/4));
    names = repmat(stems,pages,1);
    for page = 2:pages
        indices = (page-1)*3 + (1:3);
        names(indices) = stems + "_page" + page;
    end
    position = [30 30 2200 1450];
end
figs = gobjects(numel(names),1);
savedPaths = strings(numel(names),1);
try
    for k = 1:numel(names)
        fig = figure('Visible',visible,'Color','w','Position',position);
        figs(k) = fig;
        if singleScene
            plot_scene(fig, inputData, plotOpts);
        else
            first = 4*floor((k-1)/3) + 1;
            plot_overview(fig, scenes(first:min(first+3,end)), mod(k-1,3)+1);
        end
        oneSave = saveOpts;
        if numel(names) > 1 && isfield(saveOpts, 'fileName') && ~isempty(saveOpts.fileName)
            [~, base, ext] = fileparts(string(saveOpts.fileName));
            oneSave.fileName = base + "_" + names(k) + ext;
        end
        savedPaths(k) = save_output_artifact(fig, "figure", oneSave, names(k));
        if strlength(savedPaths(k)) > 0 && isfield(saveOpts, 'saveFig') && saveOpts.saveFig
            [~, stem, ext] = fileparts(savedPaths(k));
            if ~strcmpi(ext, '.fig')
                save_output_artifact(fig, "figure", struct('enable',true,'dir',saveOpts.dir,'format','fig'), stem);
            end
        end
    end
catch err
    close(figs(isgraphics(figs)));
    rethrow(err);
end
end

function plot_scene(fig, one, plotOpts)
q=one.scene;X=one.tracks;G=one.truth;
take=X.receiveMidpointSec<=3;dense=G.slowTimeSec<=3;
span=max(50,25*ceil((max(abs([G.tipPhysicalDopplerHz;X.extractedTipPeakHz]))+25)/25));
span=min(span,250);tick=25;if span>100,tick=50;end
top=sprintf('自旋 %g Hz，进动 %g Hz，半锥角 %g°', ...
    q.spinFrequencyHz,q.precessionFrequencyHz,q.precessionHalfAngleDeg);
if q.swingAmplitudeDeg>0
    top={top,sprintf('固定Z轴摆动 ±%g°，%g Hz',q.swingAmplitudeDeg,q.swingFrequencyHz)};
end
if isfield(plotOpts,'rho')
    rho = plotOpts.rho;
else
    corr = corrcoef(X.physicalTipMidpointHz(take), X.extractedTipPeakHz(take));
    rho = corr(1,2);
end
layout=tiledlayout(fig,1,1,'Padding','compact');ax=nexttile(layout);hold(ax,'on');
coupling=-4*6e13*(3400+100*G.slowTimeSec).*G.tipRelativeCentreRangeM/(3e8)^2;
h1=plot(ax,G.slowTimeSec(dense),G.tipPhysicalDopplerHz(dense),'k-','LineWidth',2);
h2=plot(ax,G.slowTimeSec(dense),G.tipPhysicalDopplerHz(dense)+coupling(dense), ...
    '--','Color',[.05 .35 .75],'LineWidth',2);
h3=plot(ax,X.receiveMidpointSec(take),X.extractedTipPeakHz(take), ...
    'o','Color',[.82 .12 .12],'LineWidth',1.5,'MarkerSize',8);
legend(ax,[h1 h2 h3],{'物理理论','理论＋耦合近似','处理峰值'}, ...
    'Location','southoutside','Orientation','horizontal','FontSize',30, ...
    'FontName','Microsoft YaHei');grid(ax,'on');
subtitleText=sprintf('零时延 Pearson r = %.6f（s，Hz）',rho);
xlim(ax,[0 3]);xticks(ax,0:.5:3);ylim(ax,[-span span]);yticks(ax,-span:tick:span);
title(ax,top,'FontSize',30,'FontWeight','normal','FontName','Microsoft YaHei');
subtitle(ax,subtitleText,'FontSize',30,'FontName','Microsoft YaHei');
ax.FontSize=30;ax.FontName='Microsoft YaHei';ax.LineWidth=1.2;ax.TickDir='out';
ax.XLabel.String='';ax.YLabel.String='';set(findall(fig,'Type','text'),'FontSize',30);
fonts=arrayfun(@(h) double(h.FontSize),findall(fig,'-property','FontSize'));
assert(all(abs(fonts-30)<1e-9)&&isempty(ax.XLabel.String)&&isempty(ax.YLabel.String));
end

function plot_overview(fig, scenes, kind)
mainTitles=["锥尖距离门慢时间—多普勒图（横向：s；纵向：Hz）", ...
    "锥尖物理多普勒轨迹（横向：s；纵向：Hz）", ...
    "锥尖距离起伏（横向：s；纵向：cm）"];
layout=tiledlayout(fig,2,2,'TileSpacing','compact','Padding','compact');
for ci=1:numel(scenes)
    one=scenes{ci};q=one.scene;ax=nexttile(layout,ci);hold(ax,'on');
    if kind==1
        db=10*log10(max(one.tipGatePower./max(one.tipGatePower,[],1),1e-4));
        imagesc(ax,one.tracks.receiveMidpointSec,one.dopplerHz,db);
        axis(ax,'xy');colormap(ax,'turbo');clim(ax,[-30 0]);ylim(ax,[-85 85]);
        h1=plot(ax,one.truth.slowTimeSec,one.truth.tipPhysicalDopplerHz,'w--','LineWidth',2);
        h2=plot(ax,one.tracks.receiveMidpointSec,one.tracks.extractedTipPeakHz,'k-','LineWidth',2);
        if ci==1,legend(ax,[h1 h2],{'物理真值','提取峰值'},'Location','southoutside', ...
            'Orientation','horizontal','FontSize',30,'FontName','Microsoft YaHei');end
        bar=colorbar(ax);bar.FontSize=30;bar.Ticks=[-30 -20 -10 0];
    elseif kind==2
        plot(ax,one.truth.slowTimeSec,one.truth.tipPhysicalDopplerHz, ...
            'Color',[.07 .32 .60],'LineWidth',2.2);ylim(ax,[-60 60]);grid(ax,'on');
    else
        plot(ax,one.truth.slowTimeSec,one.truth.tipRangeDeviationCm, ...
            'Color',[.07 .32 .60],'LineWidth',2.2);ylim(ax,[-3.3 3.3]);grid(ax,'on');
    end
    xlim(ax,[0 5]);xticks(ax,0:1:5);
    title(ax,sprintf('f_s = %g Hz,  f_p = %g Hz,  α = %g°', ...
        q.spinFrequencyHz,q.precessionFrequencyHz,q.precessionHalfAngleDeg), ...
        'FontSize',30,'FontWeight','normal','FontName','Microsoft YaHei');
    ax.FontSize=30;ax.FontName='Microsoft YaHei';ax.LineWidth=1.2;ax.TickDir='out';
    ax.XLabel.String='';ax.YLabel.String='';
end
sgtitle(layout,mainTitles(kind),'FontSize',30,'FontName','Microsoft YaHei','FontWeight','normal');
set(findall(fig,'Type','text'),'FontSize',30);
end
