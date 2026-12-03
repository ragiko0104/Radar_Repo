function [fig, savedPath] = plot_md_2d_resolution(result, plotOpts, saveOpts)
%PLOT_MD_2D_RESOLUTION 绘制指定工况中间帧的距离与多普勒半功率剖面。
%
% 功能说明：
%   将两个穿峰切片归一化为 dB，标注插值宽度，可按需导出 PNG。
% 输入参数：
%   result   - 1×1 struct，md_ca_measure_2d_resolution 的计算结果。
%   plotOpts - 可选，1×1 struct，visible 默认 'on'，fontName 默认
%              'Microsoft YaHei'，sceneTag 默认最后一个工况（标准工况为 prec_nutation）。
%   saveOpts - 可选，1×1 struct，共享保存参数 enable/dir/fileName/format/dpi。
% 输出参数：
%   fig       - 标量 Figure 句柄，包含距离 (bin) 和多普勒 (Hz) 两幅剖面。
%   savedPath - 标量 string，未导出时为 ""。

if nargin < 2 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 3, saveOpts = struct(); end
assert(result.task == "resolution_2d", 'MD_ZT:TaskMismatch', '需要 resolution_2d 结果。');
tag = result.cuts(end).sceneTag;
font = 'Microsoft YaHei';
visible = 'on';
if isfield(plotOpts, 'sceneTag'), tag = string(plotOpts.sceneTag); end
if isfield(plotOpts, 'fontName'), font = plotOpts.fontName; end
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
index = find([result.cuts.sceneTag] == tag);
assert(isscalar(index), 'MD_ZT:SceneTag', '需要唯一的场景标签：%s。', tag);
cut = result.cuts(index);
fig = figure('Visible', visible, 'Color', 'w', 'Position', [60 60 1500 620]);
try
    ax = subplot(1, 2, 1, 'Parent', fig);
    plot(ax, (1:numel(cut.rangeCut)) - cut.c0, 20 * log10(cut.rangeCut / max(cut.rangeCut) + eps), ...
        'LineWidth', 2, 'Color', [0.10 0.36 0.65]);
    style_cut(ax, [-15 15], '距离单元偏移', ...
        sprintf('距离向剖面（−3 dB 宽 %.2f cm）', cut.rangeFwhm * 100), font);
    ax = subplot(1, 2, 2, 'Parent', fig);
    plot(ax, cut.fd, 20 * log10(cut.dopCut / max(cut.dopCut) + eps), ...
        'LineWidth', 2, 'Color', [0.10 0.52 0.42]);
    style_cut(ax, [-200 200], '多普勒 / Hz', ...
        sprintf('方位向剖面（−3 dB 宽 %.1f Hz）', cut.dopFwhm), font);
    savedPath = save_output_artifact(fig, "figure", saveOpts, "tip_2d_cuts_" + tag);
catch err
    close(fig);
    rethrow(err);
end
end

function style_cut(ax, limits, xLabel, heading, font)
grid(ax, 'on');
xlim(ax, limits);
ylim(ax, [-40 2]);
set(ax, 'FontName', font, 'FontSize', 16);
xlabel(ax, xLabel, 'FontName', font, 'FontSize', 18);
ylabel(ax, '归一化幅度 / dB', 'FontName', font, 'FontSize', 18);
title(ax, heading, 'FontName', font, 'FontSize', 18);
end
