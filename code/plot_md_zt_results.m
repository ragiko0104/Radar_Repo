%% plot_md_zt_results - 绘制工作区中 MD_ZT 计算结果的任务专属图
% 先运行 main 或 md_zt_run。输出 plotFigs、plotSavedPaths，图窗由调用方关闭。
% 可在下方修改默认值，或在工作区预置 saveDir、enableSave、saveFormat、saveDpi、figVisible。

assert(exist('result','var') == 1 && isstruct(result) && isscalar(result) && isfield(result,'task'), ...
    'MD_ZT:MissingResult', '请先运行 main 或 md_zt_run，生成工作区变量 result。');
mdProjectRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(which('plot_dt_md_results')), run(fullfile(mdProjectRoot,'startup_project.m')); end

plotSaveOpts = struct('dir', fullfile(mdProjectRoot,'results','plots'), ...
    'enable', false, 'format', 'png', 'dpi', 300);
plotOpts = struct('visible', 'on');
if exist('saveDir','var'), plotSaveOpts.dir = saveDir; end
if exist('enableSave','var'), plotSaveOpts.enable = enableSave; end
if exist('saveFormat','var'), plotSaveOpts.format = saveFormat; end
if exist('saveDpi','var'), plotSaveOpts.dpi = saveDpi; end
if exist('figVisible','var'), plotOpts.visible = figVisible; end

switch string(result.task)
    case "resolution_2d"
        plotFcn = @plot_md_2d_resolution;
    case "tip_retest"
        plotFcn = @plot_md_tip_comparison;
    case "tip_identify"
        plotFcn = @plot_md_tip_identification;
    case "spin_identify"
        plotFcn = @plot_md_spin_identification;
    case "dt_md"
        plotFcn = @plot_dt_md_results;
    case {"ca_chain","ten_targets"}
        plotFcn = [];
        fprintf('%s 的汇总表可通过 code/assess_md_zt_results.m 查看，本任务没有专属图。\n', result.task);
    otherwise
        error('MD_ZT:UnknownTask', '无法绘制任务 %s。', string(result.task));
end
if isempty(plotFcn)
    plotFigs = gobjects(0,1);
    plotSavedPaths = strings(0,1);
else
    [plotFigs, plotSavedPaths] = plotFcn(result, plotOpts, plotSaveOpts);
end
