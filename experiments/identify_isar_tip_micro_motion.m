function result = identify_isar_tip_micro_motion(options)
%IDENTIFY_ISAR_TIP_MICRO_MOTION 运行锥尖盲模式识别并保存原实验表格与图件。
%
% 功能说明：
%   从各组 CSV 读取轨迹，保存参数、误差和 MAT 汇总；按旧默认值执行局部噪声试验。
% 输入参数：
%   options - 可选，标量 struct，OutputDirectory 指定导出目录，GenerateFigures 默认 true。
%             ResultDirectory、Scenes、SwingPromotionF、NoiseTrials 传给计算层，NoiseStudy 默认 true。
% 输出参数：
%   result - 标量 struct，保留原实验的配置、识别表与逐场景拟合结果。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
outDir = char(opt(options, 'OutputDirectory', fullfile(root, 'results', 'isar_tip_motion_identification_20261021')));
saveOpts = struct('enable',true,'dir',outDir,'dpi',120);
resultDir = char(opt(options,'ResultDirectory',fullfile(root,'results','isar_tip_motion_retest_20261020')));
options.NoiseStudy = opt(options,'NoiseStudy',true);
core = md_identify_tip_mode_batch(resultDir, options);
[detail, ~] = assess_md_tip_identification(core, struct('printSummary',true), saveOpts);
save_output_artifact(detail.errorTable, "table", saveOpts, "identification_errors");
summary = rmfield(core,{'task','noiseStudy'});
summary.resultDirectory = resultDir;
summary.outputDirectory = outDir;
summary = orderfields(summary, {'configuration','parsimonyF','swingPromotionF','swingThresholdDeg', ...
    'resultDirectory','outputDirectory','table','fits','nScene','modeAccuracy','fpRmsErrorHz', ...
    'alphaRmsErrorDeg','alphaMaxAbsErrorDeg','swingAmpRmsErrorDeg'});
save(fullfile(outDir,'identification_summary.mat'),'summary');
result = summary;
if options.NoiseStudy, result.noiseStudy = core.noiseStudy; end
if ~isempty(core.noiseStudy)
    save_output_artifact(core.noiseStudy, "table", saveOpts, "noise_robustness");
end
% The original noise study produced its figure independently of GenerateFigures.
saveOpts.saveFig = true;
noiseOnly = ~opt(options,'GenerateFigures',true);
if ~noiseOnly || ~isempty(core.noiseStudy)
    close(plot_md_tip_identification(core, struct('visible','off','noiseOnly',noiseOnly), saveOpts));
end
fprintf('DONE %s\n',outDir);
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
