function [detail, tbl, savedPath] = assess_md_ten_targets(result, assessCfg, saveOpts)
%ASSESS_MD_TEN_TARGETS 汇总黄金目标主瓣宽度与逐帧本振审计。
%
% 功能说明：
%   返回三种方案的宽度汇总和独立的逐帧审计，可为汇总表附加运行标记。
% 输入参数：
%   result    - 1×1 struct，md_ca_run_ten_targets 的计算结果。
%   assessCfg - 可选，1×1 struct，runInfo 默认空，printSummary 默认 false。
%   saveOpts  - 可选，1×1 struct，save_output_artifact 的保存参数，默认不保存。
% 输出参数：
%   detail    - 1×1 struct，含逐目标 stats 与逐帧 loAudit 表 (Hz、m、s)。
%   tbl       - 目标数×指标数 table，含特显点、CV、CA 的 FWHM (Hz)。
%   savedPath - 标量 string，导出汇总表路径，未保存时为 ""。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "ten_targets", 'MD_ZT:TaskMismatch', '需要 ten_targets 结果。');
detail = struct('stats', result.stats, 'loAudit', result.loAudit);
tbl = result.table;
if isfield(assessCfg, 'runInfo') && ~isempty(assessCfg.runInfo)
    tbl = isar_ca_tag_summary(tbl, assessCfg.runInfo);
end
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary, disp(tbl); end
savedPath = save_output_artifact(tbl, "table", saveOpts, "multi_frame_10targets_v2");
end
