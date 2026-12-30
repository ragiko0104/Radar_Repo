function result = bench_mirror_compare(base,before,after,fit,folder)
%BENCH_MIRROR_COMPARE 比较同批基线和独立复测，分别报告带内与带外影响。
%
% 功能说明
%   对比实测镜像的绝对投影功率、相对主峰、主峰幅度和相位。仿真单独标记。
% 输入参数
%   base、before、after、fit - 波形计划、基线、复测和拟合。folder - 输出目录。
% 输出参数
%   result - 标量结构。正的 imageReductionDb 表示镜像减弱。
f = before.beatMHz;
m = base.meta;
use = f>=m.fitBandMHz(1) & f<=m.fitBandMHz(2);
p = @(x) 10*log10(max(x,realmin));
main = [before.mainV2(:,1) after.mainV2];
img = [before.imageV2(:,1) after.imageV2];
side = p(img)-p(main);
change = diff(p(main),1,2);
phase = rad2deg(angle(exp(1i*(after.mainPhaseRad-before.mainPhaseRad(:,1)))));
suppression = -diff(p(img),1,2);
dbc = p(sum(img(use,:),1))-p(sum(main(use,:),1));
result = struct('batchId',m.batchId,'simulated',m.simulated,'bandMHz',m.fitBandMHz, ...
    'beforeDbc',dbc(1),'afterDbc',dbc(2),'predictedReductionDb',fit.predictedReductionDb, ...
    'imageReductionDb',-diff(p(sum(img(use,:),1))),'minReductionDb',min(suppression(use)), ...
    'maxMainChangeDb',max(abs(change(use))),'maxRelativePhaseDeg',max(abs(phase(use))), ...
    'worstOutsideIncreaseDb',max(-suppression(~use)),'gainLimited',fit.gainLimited);
result.meetsTrialGoal = result.imageReductionDb>=15 && result.maxMainChangeDb<=1 ...
    && result.maxRelativePhaseDeg<=5 && result.worstOutsideIncreaseDb<=3;
save(fullfile(folder,'verification.mat'),'result','after');
writelines(string(jsonencode(result,'PrettyPrint',true)),fullfile(folder,'verification.json'),'Encoding','UTF-8');
writetable(table(f,side(:,1),side(:,2),suppression,change,phase, ...
    'VariableNames',{'beatMHz','beforeDbc','afterDbc','suppressionDb','mainDb','phaseDeg'}), ...
    fullfile(folder,'verification.csv'));
fig = figure('Visible','off','Color','white','Position',[10 10 1120 660]);
guard = onCleanup(@() close(fig));
t = tiledlayout(fig,2,2,'TileSpacing','compact','Padding','compact');
if m.simulated, kind = '离线仿真'; else, kind = '示波器文件复测'; end
title(t,sprintf('%s    |    14.8 GHz 换路前，45–55 MHz 内镜像降低 %.1f dB',kind,result.imageReductionDb));
curves = {side,suppression,change,phase};
names = {'镜像相对主峰 (dBc)','镜像降低量 (dB)','主峰幅度变化 (dB)','主峰相对相位变化 (°)'};
for j = 1:4
    ax = nexttile(t);
    plot(ax,f,curves{j},'LineWidth',1.75);
    grid(ax,'on');
    xlim(ax,[min(f) max(f)]);
    xline(ax,m.fitBandMHz,':','HandleVisibility','off');
    if j==1
        legend(ax,{'基线','抵消后'},'Location','best');
    else
        yline(ax,0,'Color',[.4 .5 .6]);
    end
    ylabel(ax,names{j});
    xlabel(ax,'标称差频 (MHz)');
end
exportgraphics(fig,fullfile(folder,'verification.png'),'Resolution',150);
end
