function Tn = identify_isar_tip_noise_study(T, fits, outDir, cfg, trials)
%IDENTIFY_ISAR_TIP_NOISE_STUDY 导出已有锥尖拟合的局部噪声试验。
%
% 功能说明：
%   复用逐场景拟合初值，保存噪声表、PNG 和 FIG。
% 输入参数：
%   T - N×V 识别表。fits - N×1 cell，与 T 逐行对应。
%   outDir - 标量文本，导出目录。cfg - 标量识别配置 struct。
%   trials - 可选，正整数，各噪声级重复次数，默认 8。
% 输出参数：
%   Tn - 场景与噪声级组合数×指标数 table，误差单位 Hz 或 °。

root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
if nargin < 5 || isempty(trials), trials = 8; end
source = struct('table',T,'fits',{fits});
core = md_identify_tip_mode_batch(source, struct('Cfg',cfg,'NoiseStudy',true,'NoiseTrials',trials));
Tn = core.noiseStudy;
if isempty(Tn), return; end
saveOpts = struct('enable',true,'dir',outDir,'dpi',120,'saveFig',true);
save_output_artifact(Tn, "table", saveOpts, "noise_robustness");
close(plot_md_tip_identification(core, struct('visible','off','noiseOnly',true), saveOpts));
end
