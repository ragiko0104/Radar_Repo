%% 实测会话后处理。可在运行前设置 sessionDir 和 evalOptions。
% 示例：evalOptions = struct('targetIds',0,'enablePlot',true,'enableSave',true);
if ~exist('sessionDir','var')
    sessionDir = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results','measured_session');
end
if ~exist('evalOptions','var'), evalOptions = struct(); end
% 仅 measuredSessionResult 为结果变量。启动脚本、保存选项及图窗均在局部作用域处理。
measuredSessionResult = evaluate_session(sessionDir,evalOptions,fileparts(fileparts(mfilename('fullpath'))));

function result = evaluate_session(folder,options,root)
if isempty(which('md_zt_eval_measured_session')) || isempty(which('isarpath_prior_phase'))
    run(fullfile(root,'startup_project.m'));
end
if ~isfield(options,'enablePlot'), options.enablePlot = true; end
if ~isfield(options,'enableSave'), options.enableSave = false; end
hidePlots = options.enableSave && ~options.enablePlot;
if hidePlots
    options.enablePlot = true;
    options.figureVisible = 'off';
end
result = md_zt_eval_measured_session(folder,options);
fprintf('\n实测会话 %s\n逐目标加速度拟合与微动识别（距离 m，时间 s，多普勒 Hz，角度 °）\n',folder);
disp(result.summaryTable);
if options.enableSave
    if hidePlots, guard = onCleanup(@() delete(result.figureHandles)); end
    if ~isfield(options,'saveDir') || isempty(options.saveDir), options.saveDir = folder; end
    if ~isfolder(options.saveDir), mkdir(options.saveDir); end
    writetable(result.summaryTable,fullfile(options.saveDir,'measured_md_zt_summary.csv'), ...
        'Encoding','UTF-8');
    names = ["measured_md_zt_tracks.png","measured_md_zt_summary.png"];
    for k = 1:numel(names)
        exportgraphics(result.figureHandles(k),fullfile(options.saveDir,names(k)),'Resolution',160);
    end
    if hidePlots, result.figureHandles = gobjects(0); end
end
end
