function [detail, tbl, savedPath] = assess_md_spin_identification(result, assessCfg, saveOpts)
%ASSESS_MD_SPIN_IDENTIFICATION 评估逐场景自旋识别结果。
%
% 功能说明：
%   比较自旋检验与物理真值，统计频率误差和基点多普勒越过奈奎斯特界限的场景数。
% 输入参数：
%   result - 1×1 struct，md_identify_spin_batch 的结果。
%   assessCfg - 可选，标量 struct，printSummary 默认 false。
%   saveOpts - 可选，标量 struct，save_output_artifact 保存选项，默认不导出。
% 输出参数：
%   detail - 标量 struct，含频率 RMS/最大绝对误差 (Hz)、判决正确数、场景数和混叠比例。
%   tbl - N×V table，N 个场景的完整识别汇总。savedPath - 标量 string，默认空路径。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "spin_identify", 'MD_ZT:TaskMismatch', '需要 spin_identify 结果。');
tbl = result.table;
detail = struct('spinRmsErrorHz', sqrt(mean(tbl.errSpinHz.^2)), ...
    'spinMaxAbsErrorHz', max(abs(tbl.errSpinHz)), ...
    'decisionCorrectCount', nnz(tbl.spinDetected == (tbl.truthSpinHz > 0)), ...
    'nScene', height(tbl), 'aliasedCount', nnz(tbl.aliased), ...
    'aliasedFraction', mean(tbl.aliased), 'maxFoldCount', max(tbl.foldCount));
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary
    disp(tbl(:, {'caseId','truthSpinHz','estSpinHz','Fstat','spinDetected','foldCount'}));
    fprintf('自旋 RMS %.4f Hz，最大绝对误差 %.4f Hz，判决正确 %d/%d，混叠 %d/%d\n', ...
        detail.spinRmsErrorHz, detail.spinMaxAbsErrorHz, detail.decisionCorrectCount, ...
        detail.nScene, detail.aliasedCount, detail.nScene);
end
savedPath = save_output_artifact(tbl, "table", saveOpts, "spin_identification");
end
