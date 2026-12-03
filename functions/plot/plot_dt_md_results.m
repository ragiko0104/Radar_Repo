function [figs, savedPaths] = plot_dt_md_results(result, plotOpts, saveOpts)
%PLOT_DT_MD_RESULTS 绘制 DT_MD 各模式的 ISAR 与微多普勒对比图。
%
% 功能说明：
%   每种图按结果中的模式顺序排布，复用公共库的成像及频谱显示函数。
% 输入参数：
%   result   - 1×1 struct，dt_md_run 的结果或旧版 DT_MD_results。
%   plotOpts - 可选，1×1 struct，visible 默认 'on'，which 可选 "both"（默认）、
%              "isar" 或 "microDoppler"。
%   saveOpts - 可选，1×1 struct，共享保存参数，默认不保存。启用后默认保存 PNG，
%              saveFig=true 时另存同名 FIG，多图时 fileName 作为前缀。
% 输出参数：
%   figs       - F×1 Figure 句柄，两图均选时 ISAR 在前。
%   savedPaths - F×1 string，每幅图的主格式路径，未保存时对应元素为 ""。

if nargin < 2 || isempty(plotOpts), plotOpts = struct(); end
if nargin < 3 || isempty(saveOpts), saveOpts = struct(); end
validateattributes(result, {'struct'}, {'scalar'});
validateattributes(plotOpts, {'struct'}, {'scalar'});
validateattributes(saveOpts, {'struct'}, {'scalar'});
assert(~isfield(result,'task') || isequal(string(result.task),"dt_md"), ...
    'MD_ZT:TaskMismatch', '需要 dt_md 结果。');
visible = 'on';
selection = "both";
if isfield(plotOpts, 'visible'), visible = plotOpts.visible; end
if isfield(plotOpts, 'which'), selection = lower(string(plotOpts.which)); end
kinds = ["isar"; "microdoppler"];
assert(isscalar(selection) && ismember(selection, ["both"; kinds]), ...
    'MD_ZT:PlotSelection', 'which 应为 both、isar 或 microDoppler。');
stems = ["DT_MD_ISAR_comparison"; "DT_MD_microDoppler_comparison"];
selected = selection == "both" | kinds == selection;
kinds = kinds(selected);
stems = stems(selected);
modes = result.modes;
assert(~isempty(modes), 'MD_ZT:NoModes', '至少需要一个模式。');
nCols = ceil(sqrt(numel(modes)));
nRows = ceil(numel(modes)/nCols);
figs = gobjects(numel(kinds),1);
savedPaths = strings(numel(kinds),1);
try
    for k = 1:numel(kinds)
        fig = figure('Visible',visible,'Color','w','Position',[100 80 1250 850]);
        figs(k) = fig;
        layout = tiledlayout(fig,nRows,nCols,'TileSpacing','compact','Padding','compact');
        if kinds(k) == "isar"
            fig.Name = 'DT_MD_simulation - ISAR comparison';
            ax = gobjects(1,numel(modes));
            for j = 1:numel(modes), ax(j) = nexttile(layout); end
            isar = [modes.isar];
            plotting.draw_isar_img({isar.image}, {isar.absoluteRangeAxisM}, ...
                {isar.equivalentCrossRangeAxisM}, 'Axes',ax, 'ApplyFftshiftDim1',false, ...
                'NormalizeDb',true, 'CLimDb',[-40 0], 'Titles',[modes.displayName], ...
                'XLabel','Absolute range / m', 'YLabel','Equivalent cross range / m', ...
                'ColorbarLabel','Normalized amplitude / dB');
        else
            fig.Name = 'DT_MD_simulation - micro-Doppler comparison';
            title(layout,'Conical-target micro-Doppler comparison');
            for j = 1:numel(modes)
                ax = nexttile(layout);
                plotting.spectrogram_microDoppler(modes(j).microDopplerSignal, ...
                    1/result.config.pulseRepetitionIntervalSec, (result.config.pulseCount-1)/24);
                clim(ax,[-40 0]);
                micro = modes(j).microDoppler;
                title(ax,sprintf('%s | %.1f r/min | BW %.1f Hz', modes(j).displayName, ...
                    micro.equivalentRpm,micro.microDopplerBandwidthHz),'Interpreter','none');
            end
        end
        oneSave = saveOpts;
        if numel(kinds) > 1 && isfield(saveOpts,'fileName') && ~isempty(saveOpts.fileName)
            [~, base, ext] = fileparts(string(saveOpts.fileName));
            oneSave.fileName = base + "_" + stems(k) + ext;
        end
        savedPaths(k) = save_output_artifact(fig, "figure", oneSave, stems(k));
        if savedPaths(k) ~= "" && isfield(saveOpts,'saveFig') && saveOpts.saveFig
            [~, stem, ext] = fileparts(savedPaths(k));
            if ~strcmpi(ext,'.fig')
                oneSave.fileName = stem + ".fig";
                save_output_artifact(fig, "figure", oneSave, stem);
            end
        end
    end
catch err
    close(figs(isgraphics(figs)));
    rethrow(err);
end
end
