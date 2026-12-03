function test_md_zt_plot_and_assess()
%TEST_MD_ZT_PLOT_AND_ASSESS 验证按任务分发的评估、隐藏图窗与文件导出。
%
% 功能说明：
%   对照各任务的汇总表和图窗数量，回读共享保存函数写出的 CSV 与 PNG。
%   临时目录和本次创建的图窗在断言失败时也会自动清理。
% 输入参数：
%   无。
% 输出参数：
%   无。通过时打印 PASS，失败时抛出异常。

root = fileparts(fileparts(mfilename('fullpath')));
oldPath = path;
restorePath = onCleanup(@() path(oldPath));
run(fullfile(root, 'startup_project.m'));
tmpDir = tempname;
mkdir(tmpDir);
cleanDir = onCleanup(@() rmdir(tmpDir, 's'));
original = findall(groot, 'Type', 'figure');
cleanFigures = onCleanup(@() delete_new_figures(original));

% 用已知剖面独立检验后处理层，完整的理想点回波在 modular_run 中验证。
cut = struct('sceneTag', "ideal", 'rangeCut', [0.1 0.5 1 0.5 0.1], ...
    'c0', 3, 'fd', (-2:2).' * 10, 'dopCut', [0.1; 0.8; 1; 0.8; 0.1], ...
    'rangeFwhm', 0.025, 'dopFwhm', 24);
widths = table("ideal", 2.5, 24, 'VariableNames', {'scene','rangeFwhmCm','dopFwhmHz'});
res = struct('task', "resolution_2d", 'cuts', cut, 'rangeLimitM', 0.025, ...
    'dopLimitHz', 25, 'table', widths);
saveOpts = struct('enable', true, 'dir', tmpDir);
[detail, tbl, csv] = assess_md_2d_resolution(res, struct(), saveOpts);
[fig, png] = plot_md_2d_resolution(res, struct('visible', 'off'), saveOpts);
assert(isequal(detail.cuts, cut) && isequal(tbl, widths) && strcmp(fig.Visible, 'off'));
assert(csv == fullfile(tmpDir, 'tip_2d_resolution.csv'));
assert(png == fullfile(tmpDir, 'tip_2d_cuts_ideal.png'));
assert(isequal(readtable(csv, 'TextType', 'string'), widths));
info = imfinfo(png);
assert(strcmpi(info.Format, 'png') && info.Width > 0 && info.Height > 0);
delete(fig);
detail = check_dispatch(root, res, widths, 1);
assert(detail.dopLimitHz == res.dopLimitHz && detail.rangeLimitM == res.rangeLimitM);

cases = table("R2_s2_p2_a5_w0", 2, 2, 5, 0, 0, 'VariableNames', ...
    {'caseId','spinFrequencyHz','precessionFrequencyHz','precessionHalfAngleDeg', ...
     'swingAmplitudeDeg','swingFrequencyHz'});
tracks = readtable(fullfile(root, 'tests', 'fixtures', 'isar_tip_R2_s2_p2_a5_w0.csv'));
tracks.caseId = repmat(cases.caseId, height(tracks), 1);
tip = md_identify_tip_mode_batch(struct('cases', cases, 'tracks', tracks), ...
    struct('SwingPromotionF', 40));
detail = check_dispatch(root, tip, tip.table, 3);
assert(detail.nScene == 1 && detail.modeCorrectCount == 1 && detail.modeAccuracy == 1);
assert(isequal(detail.errorTable.caseId, cases.caseId));

spin = md_identify_spin_batch(cases);
detail = check_dispatch(root, spin, spin.table, 2);
assert(detail.nScene == 1 && detail.spinRmsErrorHz == abs(spin.table.errSpinHz));
assert(detail.decisionCorrectCount == nnz(spin.table.spinDetected) && ...
    detail.aliasedCount == nnz(spin.table.aliased));

dt = dt_md_run(struct('MotionModes', "spin", 'RunProfile', "smoke"));
detail = check_dispatch(root, dt, dt.summary, 2);
assert(detail.mode == "spin" && isequaln(detail.isarQuality, dt.modes.isar.quality));

chain = struct('task', "ca_chain", 'scenes', cases, 'tracks', tracks, ...
    'identifications', tip.table, 'tipRatios', 0.5, 'table', tip.table);
detail = check_dispatch(root, chain, chain.table, 0);
assert(isequal(detail.tracks, tracks) && detail.tipRatios == chain.tipRatios);
ten = struct('task', "ten_targets", 'stats', widths, 'loAudit', table(20e6), 'table', widths);
detail = check_dispatch(root, ten, ten.table, 0);
assert(isequal(detail.loAudit, ten.loAudit));

% 轨迹复测分支只消费现有的功率、轨迹与审计字段，构造一个三时刻样例。
sample = tracks(1:3, :);
truth = table(sample.receiveMidpointSec, sample.extractedTipPeakHz, [0; 0.1; 0], ...
    'VariableNames', {'slowTimeSec','tipPhysicalDopplerHz','tipRangeDeviationCm'});
one = struct('scene', cases, 'tracks', sample, 'truth', truth, ...
    'tipGatePower', eye(3), 'dopplerHz', [-50; 0; 50]);
retest = struct('task', "tip_retest", 'sceneResults', {{one}}, ...
    'summary', cases, 'audits', table(3), 'rangeGatePolicy', "test");
detail = check_dispatch(root, retest, cases, 3);
assert(isequal(detail.audits, retest.audits) && detail.rangeGatePolicy == retest.rangeGatePolicy);
assert(isequal(findall(groot, 'Type', 'figure'), original));
fprintf('PASS test_md_zt_plot_and_assess\n');
end

function detail = check_dispatch(root, result, expectedTable, figureCount)
% 每次在新工作区调用两个实际脚本，防止读到前一个分支残留的输出。
printSummary = false; %#ok<NASGU>
figVisible = 'off'; %#ok<NASGU>
before = findall(groot, 'Type', 'figure');
run(fullfile(root, 'code', 'assess_md_zt_results.m'));
assert(isequaln(assessTable, expectedTable) && assessSavedPath == "");
detail = assessDetail;
run(fullfile(root, 'code', 'plot_md_zt_results.m'));
assert(numel(plotFigs) == figureCount && numel(plotSavedPaths) == figureCount);
assert(all(plotSavedPaths == "") && all(isgraphics(plotFigs, 'figure')));
for k = 1:numel(plotFigs)
    assert(strcmp(plotFigs(k).Visible, 'off') && ~isempty(findall(plotFigs(k), 'Type', 'axes')));
end
delete(plotFigs);
assert(isequal(findall(groot, 'Type', 'figure'), before), '%s 有额外的图窗。', result.task);
end

function delete_new_figures(original)
figs = findall(groot, 'Type', 'figure');
delete(figs(~ismember(figs, original)));
end
