function [detail, tbl, savedPath] = assess_dt_md(result, assessCfg, saveOpts)
%ASSESS_DT_MD 校验并汇总 DT_MD 各模式的转速、微多普勒及成像指标。
%
% 功能说明：
%   按历史 CSV 的列顺序整理汇总表，核对每行与模式目录的对应关系。
% 输入参数：
%   result    - 1×1 struct，dt_md_run 的结果，亦可传入旧版 DT_MD_results。
%   assessCfg - 可选，1×1 struct，printSummary 默认 false。
%   saveOpts  - 可选，1×1 struct，共享保存参数，默认不导出，默认文件名 DT_MD_summary。
% 输出参数：
%   detail    - 1×1 struct，含按表格顺序排列的模式、微多普勒测量和图像质量。
%   tbl       - 模式数×11 table，转速单位 r/min，带宽 Hz，距离及宽度 m。
%   savedPath - 标量 string，未保存时为 ""。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3 || isempty(saveOpts), saveOpts = struct(); end
validateattributes(result, {'struct'}, {'scalar'});
validateattributes(assessCfg, {'struct'}, {'scalar'});
assert(~isfield(result,'task') || isequal(string(result.task),"dt_md"), ...
    'MD_ZT:TaskMismatch', '需要 dt_md 结果。');
columns = {'Mode','Name','TruthRpm','EstimatedRpm','RpmErrorPercent', ...
    'MicroDopplerBandwidthHz','HarmonicFitR2','MeanPeakRangeM','IsarEntropy', ...
    'Range3dBWidthM','CrossRange3dBWidthM'};
assert(istable(result.summary) && ~isempty(result.modes) && ...
    all(ismember(columns, result.summary.Properties.VariableNames)), ...
    'MD_ZT:DtSummary', 'DT_MD 汇总表缺少指标或模式。');
tbl = result.summary(:, columns);
assert(isequal(tbl.Mode, reshape([result.modes.mode],[],1)) && ...
    isequal(tbl.Name, reshape([result.modes.displayName],[],1)), ...
    'MD_ZT:DtSummary', '汇总表的行与结果中的模式名称或顺序不一致。');
for k = 3:numel(columns)
    validateattributes(tbl.(columns{k}), {'numeric'}, {'real','column'}, mfilename, columns{k});
end
isar = [result.modes.isar];
detail = struct('mode', tbl.Mode, 'microDoppler', reshape([result.modes.microDoppler],[],1), ...
    'isarQuality', reshape([isar.quality],[],1));
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary, disp(tbl); end
savedPath = save_output_artifact(tbl, "table", saveOpts, "DT_MD_summary");
end
