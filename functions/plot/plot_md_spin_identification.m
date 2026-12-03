function [figs, savedPaths] = plot_md_spin_identification(result, plotOpts, saveOpts)
%PLOT_MD_SPIN_IDENTIFICATION 绘制自旋频率扫描与四轨拟合图。
%
% 功能说明：
%   逐场景比较真值与频率最优解，并叠加四点观测和预测。
% 输入参数：
%   result - 标量 struct，md_identify_spin_batch 的输出。
%   plotOpts - 可选，标量 struct，visible 默认 'on'。
%   saveOpts - 可选，标量 struct，共享导出选项；多图时 fileName 为前缀。
% 输出参数：
%   figs - 2×1 Figure 句柄。savedPaths - 2×1 string，未导出时为空字符串。

if nargin < 2 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 3 || isempty(saveOpts), saveOpts = struct(); end
visible = 'on';
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
assert(result.task == "spin_identify", 'MD_ZT:TaskMismatch', '需要 spin_identify 结果。');
names = ["spin_scan_objective"; "spin_tracks_vs_model"];
positions = [40 40 2300 1400; 40 40 2200 1200];
figs = gobjects(2,1);
savedPaths = strings(2,1);
try
    for k = 1:2
        fig = figure('Visible',visible,'Color','w','Position',positions(k,:));
        figs(k) = fig;
        if k == 1
            plot_scan(fig, result.table, result.scans);
        else
            plot_tracks(fig, result.table, result.tracks);
        end
        oneSave = saveOpts;
        if numel(names) > 1 && isfield(saveOpts, 'fileName') && ~isempty(saveOpts.fileName)
            [~, base, ext] = fileparts(string(saveOpts.fileName));
            oneSave.fileName = base + "_" + names(k) + ext;
        end
        savedPaths(k) = save_output_artifact(fig, "figure", oneSave, names(k));
        if strlength(savedPaths(k)) > 0 && isfield(saveOpts, 'saveFig') && saveOpts.saveFig
            [~, stem, ext] = fileparts(savedPaths(k));
            if ~strcmpi(ext, '.fig')
                save_output_artifact(fig, "figure", struct('enable',true,'dir',saveOpts.dir,'format','fig'), stem);
            end
        end
    end
catch err
    close(figs(isgraphics(figs)));
    rethrow(err);
end
end

function plot_scan(fig, T, scans)
font = 'Microsoft YaHei';
layout = tiledlayout(fig, max(2,ceil(height(T)/3)), 3, 'TileSpacing', 'compact', 'Padding', 'compact');
for c = 1:height(T)
    ax = nexttile(layout, c);
    semilogy(ax, scans{c}.fs, scans{c}.rss, '-', 'Color', [0.00 0.45 0.35], ...
        'LineWidth', 2.4);
    hold(ax, 'on');
    xline(ax, scans{c}.truth, '--', 'Color', [0.85 0.33 0.10], 'LineWidth', 2);
    xline(ax, T.estSpinHz(c), ':', 'Color', [0.07 0.32 0.60], 'LineWidth', 2);
    grid(ax, 'on');
    ax.FontSize = 18;
    ax.FontName = font;
    xlim(ax, [0 5]);
    title(ax, sprintf('%s（折叠 %.1f×）', char(T.caseId(c)), T.foldCount(c)), ...
        'FontSize', 20, 'FontName', font, 'FontWeight', 'normal', 'Interpreter', 'none');
    if c == 1
        legend(ax, {'目标函数', '真值 f_s', '估计 f_s'}, 'FontSize', 16, ...
            'FontName', font, 'Location', 'best');
    end
end
sgtitle(layout, '自旋频率扫描：橙色真值、蓝色估计，纵轴为四轨联合残差 (Hz)', ...
    'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
end

function plot_tracks(fig, T, tracks)
font = 'Microsoft YaHei';
layout = tiledlayout(fig, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
for c = 1:min(4, height(T))
    ax = nexttile(layout, c);
    hold(ax, 'on');
    cols = lines(4);
    tr = tracks{c};
    for k = 1:4
        plot(ax, tr.t, tr.y(:, k), '.', 'Color', cols(k, :), 'MarkerSize', 8);
        plot(ax, tr.t, tr.pred(:, k), '-', 'Color', cols(k, :), 'LineWidth', 1.6);
    end
    grid(ax, 'on');
    xlim(ax, [0 5]);
    ax.FontSize = 18;
    ax.FontName = font;
    title(ax, sprintf('%s：实测(点) / 预测(线)', char(T.caseId(c))), ...
        'FontSize', 20, 'FontName', font, 'FontWeight', 'normal', 'Interpreter', 'none');
    if c == 1
        legend(ax, {'P1', 'P1 模型', 'P2', 'P2 模型', 'P3', 'P3 模型', 'P4', 'P4 模型'}, ...
            'FontSize', 14, 'FontName', font, 'NumColumns', 2, 'Location', 'best');
    end
end
sgtitle(layout, '四散射点慢时间峰值轨迹与联合模型', 'FontSize', 26, ...
    'FontName', font, 'FontWeight', 'normal');
end
