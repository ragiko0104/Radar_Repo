%% assess_md_zt_results - 评估工作区中的 MD_ZT 计算结果
% 先运行 main 或 md_zt_run。输出 assessDetail、assessTable、assessSavedPath。
% 可在下方修改默认值，或在工作区预置 saveDir、enableSave、saveFormat、printSummary。

assert(exist('result','var') == 1 && isstruct(result) && isscalar(result) && isfield(result,'task'), ...
    'MD_ZT:MissingResult', '请先运行 main 或 md_zt_run，生成工作区变量 result。');
mdProjectRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(which('assess_dt_md')), run(fullfile(mdProjectRoot,'startup_project.m')); end

assessSaveOpts = struct('dir', fullfile(mdProjectRoot,'results','assess'), ...
    'enable', false, 'format', 'csv');
assessCfg = struct('printSummary', true);
if exist('saveDir','var'), assessSaveOpts.dir = saveDir; end
if exist('enableSave','var'), assessSaveOpts.enable = enableSave; end
if exist('saveFormat','var'), assessSaveOpts.format = saveFormat; end
if exist('printSummary','var'), assessCfg.printSummary = printSummary; end

switch string(result.task)
    case "ca_chain"
        assessFcn = @assess_md_ca_chain;
    case "ten_targets"
        assessFcn = @assess_md_ten_targets;
    case "resolution_2d"
        assessFcn = @assess_md_2d_resolution;
    case "tip_retest"
        assessFcn = @local_assess_tracks;
    case "tip_identify"
        assessFcn = @assess_md_tip_identification;
    case "spin_identify"
        assessFcn = @assess_md_spin_identification;
    case "dt_md"
        assessFcn = @assess_dt_md;
    otherwise
        error('MD_ZT:UnknownTask', '无法评估任务 %s。', string(result.task));
end
[assessDetail, assessTable, assessSavedPath] = assessFcn(result, assessCfg, assessSaveOpts);

function [detail, tbl, savedPath] = local_assess_tracks(result, cfg, saveOpts)
tbl = result.summary;
detail = struct('audits',result.audits,'rangeGatePolicy',result.rangeGatePolicy);
if cfg.printSummary, disp(tbl); end
savedPath = save_output_artifact(tbl, "table", saveOpts, "tip_retest_summary");
end
