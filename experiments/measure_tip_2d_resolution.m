function out = measure_tip_2d_resolution(options)
%MEASURE_TIP_2D_RESOLUTION 运行锥尖分辨率计量并导出兼容的汇总和切片图。
%
% 功能说明：
%   将 CSV/MAT 写入指定目录，完整三工况实验另存进动加摆动工况的 PNG。
% 输入参数：
%   options - 可选，1×1 struct。IdealOnly 默认 false；OutputDirectory 默认
%             项目结果目录，单理想点实验默认使用其中的 ideal_only 子目录。
% 输出参数：
%   out     - 1×1 struct，含 table、rangeLimitM (m)、dopLimitHz (Hz)、
%             outputDirectory (string)。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root, 'functions'));
ensure_md_zt_paths();
cfg = md_zt_default_config("resolution_2d");
cfg.ca.idealOnly = opt(options, 'IdealOnly', cfg.ca.idealOnly);
defaultDir = fullfile(root, 'results', 'tip_2d_resolution_20261124');
if cfg.ca.idealOnly, defaultDir = fullfile(defaultDir, 'ideal_only'); end
outDir = string(opt(options, 'OutputDirectory', defaultDir));
result = md_ca_measure_2d_resolution(cfg);
rangeLimitM = result.rangeLimitM;
dopLimitHz = result.dopLimitHz;
saveOpts = struct('enable', true, 'dir', outDir);
[~, tbl] = assess_md_2d_resolution(result, [], saveOpts);
save(fullfile(outDir, 'tip_2d_resolution.mat'), 'tbl', 'rangeLimitM', 'dopLimitHz');
if ~cfg.ca.idealOnly
    saveOpts.dpi = 180;
    fig = plot_md_2d_resolution(result, struct('visible', 'off', 'sceneTag', 'prec_nutation'), saveOpts);
    close(fig);
end
out = struct('table', tbl, 'rangeLimitM', rangeLimitM, ...
    'dopLimitHz', dopLimitHz, 'outputDirectory', outDir);
end

function value = opt(options, name, fallback)
if isfield(options, name) && ~isempty(options.(name))
    value = options.(name);
else
    value = fallback;
end
end
