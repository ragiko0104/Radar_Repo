function [detail, tbl, savedPath] = assess_md_ca_chain(result, assessCfg, saveOpts)
%ASSESS_MD_CA_CHAIN 汇总逐工况盲识别结果与全场诊断量。
%
% 功能说明：
%   可用 runInfo 为汇总表打标，并按共享保存接口导出。
% 输入参数：
%   result    - 1×1 struct，md_ca_run_chain 输出。
%   assessCfg - 可选，1×1 struct，runInfo 默认空，printSummary 默认 false。
%   saveOpts  - 可选，1×1 struct，save_output_artifact 的保存参数，默认不保存。
% 输出参数：
%   detail    - 1×1 struct，含逐帧多普勒轨迹 (Hz)、能量比和识别结果。
%   tbl       - 工况数×指标数 table，含频率 (Hz)、角度 (deg) 和加速度 (m/s²)。
%   savedPath - 标量 string，导出文件路径，未保存时为 ""。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "ca_chain", 'MD_ZT:TaskMismatch', '需要 ca_chain 结果。');
detail = struct('scenes', result.scenes, 'tracks', result.tracks, ...
    'identifications', result.identifications, 'tipRatios', result.tipRatios);
tbl = result.table;
if isfield(assessCfg, 'runInfo') && ~isempty(assessCfg.runInfo)
    tbl = isar_ca_tag_summary(tbl, assessCfg.runInfo);
end
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary, disp(tbl); end
savedPath = save_output_artifact(tbl, "table", saveOpts, "chain_identify_ch1");
end
