function [detail, tbl, savedPath] = assess_md_2d_resolution(result, assessCfg, saveOpts)
%ASSESS_MD_2D_RESOLUTION 汇总二维半功率宽度及其相对理论限值的比值。
%
% 功能说明：
%   距离宽度与 c/(2B) 比较，多普勒宽度与矩形孔径的半功率宽度比较。
% 输入参数：
%   result    - 1×1 struct，md_ca_measure_2d_resolution 的计算结果。
%   assessCfg - 可选，1×1 struct，printSummary 默认 false。
%   saveOpts  - 可选，1×1 struct，save_output_artifact 的保存参数，默认不保存。
% 输出参数：
%   detail    - 1×1 struct，含逐工况切片、rangeLimitM (m)、dopLimitHz (Hz)。
%   tbl       - 工况数×指标数 table，含距离宽度 (cm)、频率宽度 (Hz) 和比值。
%   savedPath - 标量 string，导出表格路径，未保存时为 ""。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "resolution_2d", 'MD_ZT:TaskMismatch', '需要 resolution_2d 结果。');
detail = struct('cuts', result.cuts, 'rangeLimitM', result.rangeLimitM, ...
    'dopLimitHz', result.dopLimitHz);
tbl = result.table;
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary, disp(tbl); end
savedPath = save_output_artifact(tbl, "table", saveOpts, "tip_2d_resolution");
end
