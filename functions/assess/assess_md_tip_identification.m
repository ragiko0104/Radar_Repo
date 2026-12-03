function [detail, tbl, savedPath] = assess_md_tip_identification(result, assessCfg, saveOpts)
%ASSESS_MD_TIP_IDENTIFICATION 评估逐场景锥尖微动模式识别结果。
%
% 功能说明：
%   按完整模式标签评分，统计频率和幅角误差；摆频误差仅统计定义了真值的场景。
% 输入参数：
%   result - 1×1 struct，md_identify_tip_mode_batch 的结果。
%   assessCfg - 可选，标量 struct，printSummary 默认 false。
%   saveOpts - 可选，标量 struct，save_output_artifact 保存选项，默认不导出。
% 输出参数：
%   detail - 标量 struct，含准确率、参数 RMS/最大绝对误差（Hz、°）和精简 errorTable。
%   tbl - N×V table，N 个场景的完整识别汇总。savedPath - 标量 string，默认空路径。

if nargin < 2 || isempty(assessCfg), assessCfg = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "tip_identify", 'MD_ZT:TaskMismatch', '需要 tip_identify 结果。');
tbl = result.table;
detail = struct('nScene', height(tbl), 'modeCorrectCount', nnz(tbl.modeCorrect), ...
    'modeAccuracy', result.modeAccuracy, 'fpRmsErrorHz', result.fpRmsErrorHz, ...
    'fpMaxAbsErrorHz', max(abs(tbl.errFpHz)), 'alphaRmsErrorDeg', result.alphaRmsErrorDeg, ...
    'alphaMaxAbsErrorDeg', result.alphaMaxAbsErrorDeg, ...
    'swingAmpRmsErrorDeg', result.swingAmpRmsErrorDeg, ...
    'swingAmpMaxAbsErrorDeg', max(abs(tbl.errSwingAmpDeg)), ...
    'swingFreqRmsErrorHz', sqrt(mean(tbl.errSwingFreqHz.^2, 'omitnan')), ...
    'swingFreqMaxAbsErrorHz', max(abs(tbl.errSwingFreqHz), [], 'omitnan'));
detail.errorTable = tbl(:, {'caseId', 'truthTipMode', 'decidedMode', 'estFpHz', 'errFpHz', 'errFpPct', ...
    'estAlphaDeg', 'errAlphaDeg', 'errAlphaPct', 'estSwingAmpDeg', 'errSwingAmpDeg', ...
    'estSwingFreqHz', 'errSwingFreqHz', 'modeCorrect'});
if isfield(assessCfg, 'printSummary') && assessCfg.printSummary
    disp(detail.errorTable);
    fprintf('模式正确 %d/%d，进动频率 RMS %.4f Hz，半锥角 RMS %.4f°，摆幅 RMS %.4f°\n', ...
        detail.modeCorrectCount, detail.nScene, detail.fpRmsErrorHz, detail.alphaRmsErrorDeg, detail.swingAmpRmsErrorDeg);
end
savedPath = save_output_artifact(tbl, "table", saveOpts, "identified_parameters");
end
