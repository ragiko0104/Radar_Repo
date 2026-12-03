function [figs, savedPaths] = plot_md_tip_identification(result, plotOpts, saveOpts)
%PLOT_MD_TIP_IDENTIFICATION 绘制盲识别轨迹、参数误差、摆动幅度和可选噪声试验。
%
% 功能说明：
%   优先显示原实验的代表性场景。noiseOnly 可单独显示已有局部重拟合结果。
% 输入参数：
%   result - 标量 struct，md_identify_tip_mode_batch 的输出。
%   plotOpts - 可选，标量 struct，visible 默认 'on'，noiseOnly 默认 false。
%   saveOpts - 可选，标量 struct，共享保存选项，saveFig 可附加 FIG，多图时 fileName 为前缀。
% 输出参数：
%   figs - N×1 Figure 句柄。savedPaths - N×1 string，列出主格式的导出路径。

if nargin < 2 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 3 || isempty(saveOpts), saveOpts = struct(); end
visible = 'on';
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
assert(result.task == "tip_identify", 'MD_ZT:TaskMismatch', '需要 tip_identify 结果。');
names = ["tip_mode_track_fits"; "tip_mode_parameter_accuracy"; "tip_mode_swing_margin"; "tip_mode_noise_robustness"];
positions = [40 40 2200 1450; 40 40 2200 1450; 40 40 2200 1100; 40 40 2000 900];
kinds = 1:3;
if ~isempty(result.noiseStudy), kinds(end+1) = 4; end
if isfield(plotOpts, 'noiseOnly') && plotOpts.noiseOnly, kinds = kinds(kinds == 4); end
names = names(kinds);
figs = gobjects(numel(kinds),1);
savedPaths = strings(numel(kinds),1);
try
    for k = 1:numel(kinds)
        kind = kinds(k);
        fig = figure('Visible',visible,'Color','w','Position',positions(kind,:));
        figs(k) = fig;
        switch kind
            case 1
                plot_fits(fig, result.table, result.fits, result.configuration);
            case 2
                plot_parameters(fig, result.table);
            case 3
                plot_swing(fig, result.table, result.swingThresholdDeg, result.configuration);
            case 4
                plot_noise(fig, result.noiseStudy);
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

function plot_fits(fig, T, fits, cfg)
font = 'Microsoft YaHei';
cTruth = [0.07 0.32 0.60];
cFit = [0.00 0.45 0.35];
pick = ["R1_s3_p3_a1_w0", "R2_s2_p3p5_a7_w0", "R3_s2_p3p5_a5_w3", "R3_s2_p3p5_a7_w5"];
if ~any(ismember(pick, string(T.caseId))), pick = string(T.caseId(1:min(4,height(T)))); end
layout = tiledlayout(fig, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
for k = 1:numel(pick)
    s = find(strcmp(string(T.caseId), pick(k)), 1);
    if isempty(s)
        continue;
    end
    f = fits{s};
    ax = nexttile(layout, k);
    hold(ax, 'on');
    tf = linspace(0, 5, 2001)';
    yPred = isar_tip_motion_doppler(tf, f.best.theta, cfg, ...
        f.best.theta(7) + f.best.theta(8) * (tf - mean(f.t)));
    truthTheta = [T.truthFpHz(s), T.truthAlphaDeg(s), T.truthSwingAmpDeg(s), ...
        T.truthSwingFreqHz(s), 0, 0, 0, 0];
    yTruth = isar_tip_motion_doppler(tf, truthTheta, cfg, ...
        f.best.theta(7) + f.best.theta(8) * (tf - mean(f.t)));
    plot(ax, tf, yTruth, '--', 'Color', cTruth, 'LineWidth', 2.2);
    plot(ax, tf, yPred, '-', 'Color', cFit, 'LineWidth', 2.4);
    plot(ax, f.t, f.y, 'o', 'Color', [0.85 0.33 0.10], 'MarkerFaceColor', 'w', ...
        'MarkerSize', 7, 'LineWidth', 1.2);
    grid(ax, 'on');
    xlim(ax, [0 5]);
    ylim(ax, [min(f.y) - 5, max(f.y) + 5]);
    title(ax, sprintf('%s：%s（A=%.2f°）', char(T.caseId(s)), ...
        pretty_model(T.decidedMode(s)), T.estSwingAmpDeg(s)), ...
        'FontSize', 26, 'FontWeight', 'normal', 'FontName', font, 'Interpreter', 'none');
    ax.FontSize = 24;
    ax.FontName = font;
    ax.LineWidth = 1.2;
    if k == 1
        legend(ax, {'物理真值', '盲识别模型', '提取峰值'}, 'Location', 'northoutside', ...
            'Orientation', 'horizontal', 'FontSize', 24, 'FontName', font);
    end
end
sgtitle(layout, '锥尖慢时间轨迹：盲识别模型与物理真值', 'FontSize', 30, ...
    'FontName', font, 'FontWeight', 'normal');
set(findall(fig, 'Type', 'text'), 'FontName', font);
end

function plot_parameters(fig, T)
font = 'Microsoft YaHei';
cFit = [0.00 0.45 0.35];
layout = tiledlayout(fig, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

ax = nexttile(layout, 1);
plot(ax, T.truthFpHz, T.estFpHz, 'o', 'MarkerSize', 10, 'MarkerFaceColor', cFit, ...
    'MarkerEdgeColor', 'none');
hold(ax, 'on');
lims = [0.5 4.5];
plot(ax, lims, lims, 'k--', 'LineWidth', 1.4);
grid(ax, 'on');
xlim(ax, lims); ylim(ax, lims);
title(ax, '进动频率 f_p (Hz)', 'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
ax.FontSize = 24; ax.FontName = font;

ax = nexttile(layout, 2);
plot(ax, T.truthAlphaDeg, T.estAlphaDeg, 'o', 'MarkerSize', 10, ...
    'MarkerFaceColor', cFit, 'MarkerEdgeColor', 'none');
hold(ax, 'on');
lims = [0 8];
plot(ax, lims, lims, 'k--', 'LineWidth', 1.4);
grid(ax, 'on');
xlim(ax, lims); ylim(ax, lims);
title(ax, '进动半锥角 α (°)', 'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
ax.FontSize = 24; ax.FontName = font;

ax = nexttile(layout, 3);
semilogy(ax, T.truthSwingAmpDeg + 0.01, T.estSwingAmpDeg + 0.01, 'o', ...
    'MarkerSize', 10, 'MarkerFaceColor', cFit, 'MarkerEdgeColor', 'none');
hold(ax, 'on');
plot(ax, [0.01 10], [0.01 10], 'k--', 'LineWidth', 1.4);
grid(ax, 'on');
xlim(ax, [0.01 10]); ylim(ax, [0.01 10]);
title(ax, '摆动幅度 A (°)，log 轴', 'FontSize', 26, 'FontName', font, ...
    'FontWeight', 'normal');
ax.FontSize = 24; ax.FontName = font;

ax = nexttile(layout, 4);
m = T.truthSwingFreqHz > 0;
plot(ax, T.truthSwingFreqHz(m), T.estSwingFreqHz(m), 'o', 'MarkerSize', 10, ...
    'MarkerFaceColor', cFit, 'MarkerEdgeColor', 'none');
hold(ax, 'on');
lims = [0.5 1.5];
plot(ax, lims, lims, 'k--', 'LineWidth', 1.4);
grid(ax, 'on');
xlim(ax, lims); ylim(ax, lims);
title(ax, '摆动频率 f_w (Hz)', 'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
ax.FontSize = 24; ax.FontName = font;

sgtitle(layout, '盲识别参数与理论先验对比（虚线为理想一致线）', 'FontSize', 30, ...
    'FontName', font, 'FontWeight', 'normal');
set(findall(fig, 'Type', 'text'), 'FontName', font);
end

function plot_swing(fig, T, thresholdDeg, cfg)
font = 'Microsoft YaHei';
ax = axes(fig);
comp = max(T.swingComponentHz, 1e-4);
bar(ax, comp, 'FaceColor', [0.55 0.72 0.85], 'EdgeColor', 'none');
hold(ax, 'on');
% The decision threshold in Doppler terms: a swing of thresholdDeg at 1 Hz
% with no precession, so only the swing term contributes.
thresholdHz = isar_tip_motion_doppler((0:0.001:5)', ...
    [1, 0, thresholdDeg, 1, 0, 0, 0, 0], cfg);
thresholdHz = max(abs(thresholdHz));   % single-sided amplitude of a sinusoid
yline(ax, thresholdHz, '--', 'Color', [0.85 0.33 0.10], 'LineWidth', 2);
set(ax, 'YScale', 'log');
grid(ax, 'on');
ax.YMinorGrid = 'off';
xlim(ax, [0.4 height(T) + 0.6]);
ylim(ax, [1e-4 100]);
ax.XTick = 1:height(T);
ax.XTickLabel = cellstr(T.caseId);
ax.XTickLabelRotation = 40;
ax.FontSize = 20;
ax.FontName = font;
ylabel(ax, '拟合摆动分量幅度 (Hz)', 'FontSize', 24, 'FontName', font);
title(ax, sprintf('拟合摆动分量幅度（虚线为历史 %.2f° 参考值）', thresholdDeg), ...
    'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
end

function plot_noise(fig, Tn)
font = 'Microsoft YaHei';
layout = tiledlayout(fig, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
names = unique(Tn.caseId, 'stable');
cols = lines(numel(names));
for panel = 1:2
    ax = nexttile(layout, panel);
    hold(ax, 'on');
    for k = 1:numel(names)
        sub = Tn(Tn.caseId == names(k), :);
        if panel == 1
            errorbar(ax, sub.noiseRmsHz, sub.alphaStdDeg, sub.alphaStdDeg, '-o', ...
                'Color', cols(k, :), 'LineWidth', 2, 'MarkerFaceColor', cols(k, :));
        else
            errorbar(ax, sub.noiseRmsHz, sub.ampStdDeg, sub.ampStdDeg, '-o', ...
                'Color', cols(k, :), 'LineWidth', 2, 'MarkerFaceColor', cols(k, :));
        end
    end
    set(ax, 'XScale', 'log', 'YScale', 'log');
    grid(ax, 'on');
    ax.FontSize = 22;
    ax.FontName = font;
    xlabel(ax, '叠加到提取轨迹的白噪声标准差 (Hz)', 'FontSize', 22, 'FontName', font);
    if panel == 1
        ylabel(ax, '半锥角估计标准差 (°)', 'FontSize', 22, 'FontName', font);
        title(ax, '进动半锥角 α', 'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
    else
        ylabel(ax, '摆动幅度估计标准差 (°)', 'FontSize', 22, 'FontName', font);
        title(ax, '摆动幅度 A', 'FontSize', 26, 'FontName', font, 'FontWeight', 'normal');
    end
end
legend(nexttile(layout, 1), cellstr(names), 'Location', 'northwest', ...
    'FontSize', 20, 'FontName', font);
sgtitle(layout, '参数估计精度随提取噪声的变化（局部重拟合）', 'FontSize', 28, ...
    'FontName', font, 'FontWeight', 'normal');
end

function s = pretty_model(name)
switch lower(char(name))
    case 'precession'
        s = '纯进动';
    case 'precession+swing'
        s = '进动+摆动';
    case 'swing'
        s = '纯摆动';
    otherwise
        s = '静止';
end
end
