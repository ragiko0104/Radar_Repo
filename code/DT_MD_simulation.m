%% DT_MD_simulation - 锥体回波、ISAR 与微多普勒仿真的兼容入口
% 在调用方工作区设置 DT_MD_options，然后 run('code/DT_MD_simulation.m')。
% DT_MD_results 与 DT_MD_summary 保留在工作区。历史默认值会显示并保存结果。
dtProjectRoot = fileparts(fileparts(mfilename('fullpath')));
run(fullfile(dtProjectRoot,'startup_project.m'));
if ~exist('DT_MD_options','var') || isempty(DT_MD_options), DT_MD_options = struct(); end
DT_MD_results = dt_md_run(DT_MD_options);
dtOptions = DT_MD_results.options;
dtOutputDirectory = "";
if dtOptions.SaveResults
    dtOutputDirectory = local_create_output_directory(fullfile(dtProjectRoot,'results','DT_MD_simulation'));
end
DT_MD_results.outputDirectory = dtOutputDirectory;
DT_MD_results.outputFiles = struct('matFile',"",'summaryCsv',"",'isarPng',"", ...
    'isarFig',"",'microDopplerPng',"",'microDopplerFig',"");
dtSaveOpts = struct('enable',dtOptions.SaveResults,'dir',dtOutputDirectory);
[~, DT_MD_summary, DT_MD_results.outputFiles.summaryCsv] = ...
    assess_dt_md(DT_MD_results, struct('printSummary',true), dtSaveOpts);
if dtOptions.ShowFigures
    dtSaveOpts.dpi = 200;
    dtSaveOpts.saveFig = true;
    [dtFigures, dtPlotPaths] = plot_dt_md_results(DT_MD_results, struct(), dtSaveOpts);
    if dtOptions.SaveResults
        [~, dtIsarStem] = fileparts(dtPlotPaths(1));
        [~, dtMicroStem] = fileparts(dtPlotPaths(2));
        DT_MD_results.outputFiles.isarPng = dtPlotPaths(1);
        DT_MD_results.outputFiles.isarFig = fullfile(dtOutputDirectory,dtIsarStem + ".fig");
        DT_MD_results.outputFiles.microDopplerPng = dtPlotPaths(2);
        DT_MD_results.outputFiles.microDopplerFig = fullfile(dtOutputDirectory,dtMicroStem + ".fig");
    end
end
if dtOptions.SaveResults
    DT_MD_results.outputFiles.matFile = fullfile(dtOutputDirectory,'DT_MD_results.mat');
    save(DT_MD_results.outputFiles.matFile,'DT_MD_results','DT_MD_summary','-v7.3');
    fprintf('\nResults saved to %s\n',dtOutputDirectory);
end

function outputDirectory = local_create_output_directory(baseDirectory)
stamp = string(datetime('now','Format','yyyyMMdd_HHmmss'));
outputDirectory = fullfile(baseDirectory,stamp);
suffix = 0;
while true
    [ok,msg,id] = mkdir(outputDirectory);
    if ~ok, error('RadarProject:DTMD:OutputDirectory','%s',msg); end
    if isempty(id), return; end
    if ~strcmp(id,'MATLAB:MKDIR:DirectoryExists')
        error('RadarProject:DTMD:OutputDirectory','%s',msg);
    end
    suffix = suffix + 1;
    outputDirectory = fullfile(baseDirectory,sprintf('%s_%03d',stamp,suffix));
end
end
