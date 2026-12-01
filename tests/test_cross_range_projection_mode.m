function tests = test_cross_range_projection_mode()
%TEST_CROSS_RANGE_PROJECTION_MODE 验证 ISAR 散射点评估与图像方位轴的 LOS 定标模式。
%
% 功能说明：
%   对 45° 初始姿态的 ZXT4 单目标运行成像链路，核对逐峰测量、汇总表和图窗坐标。
%
% 输入参数：
%   无。
%
% 输出参数：
%   tests - matlab.unittest 函数测试数组，可用 runtests 运行

tests = functiontests(localfunctions);
end

function setupOnce(testCase)
repoRoot = fileparts(fileparts(mfilename('fullpath')));
run(fullfile(repoRoot, 'startup_project.m'));
cfg = rv_isar_default_config();
cfg.targets.targetIndices = 1;
cfg.scatterer.modelTypes = @scatterermodel.configs.cfg_legacy_ZXT4;
cfg.isar.echoMode = "stopAndGo";
isarRes = isarpath_run(rv_isar_build_scene(cfg));
assertTrue(testCase, isarRes.post.valid(1));
g = isarRes.post.crossRangeGeometry(1);
factor = double(g.effectiveRateRadps) / norm(double(g.effectiveAngularVelocity_I(:)));
assertLessThan(testCase, abs(factor - sind(45)), 1e-10);
testCase.TestData.isarRes = isarRes;
testCase.TestData.factor = factor;
end

function test_assessment(testCase)
isarRes = testCase.TestData.isarRes;
factor = testCase.TestData.factor;
originalAxes = isarRes.post.crossAxisM;
[detail, summary, savedPath] = assess_isar_scatterers(isarRes);
legacyPost = rmfield(isarRes.post, 'crossRangeGeometry');
[losDetail, losSummary, losPath] = assess_isar_scatterers(legacyPost, ...
    struct('crossRangeProjectionMode', "effectiveLos"));
verifyEqual(testCase, detail, losDetail);
verifyEqual(testCase, summary, losSummary);
verifyEqual(testCase, savedPath, losPath);
verifyEqual(testCase, detail.crossRangeProjectionMode, "effectiveLos");
verifyEqual(testCase, size(summary), [1, 5]);
verifyEqual(testCase, summary.Properties.VariableNames, {'Target', 'ExpectedPeakCount', ...
    'DetectedPeakCount', 'ScattererRange3dBMeanM', 'ScattererCrossRange3dBMeanM'});

[scaledDetail, scaledSummary] = assess_isar_scatterers(isarRes, ...
    struct('crossRangeProjectionMode', "ignoreLosProjection"));
verifyEqual(testCase, scaledDetail.crossRangeProjectionMode, "ignoreLosProjection");
verifyEqual(testCase, scaledSummary.DetectedPeakCount, summary.DetectedPeakCount);
assertEqual(testCase, summary.DetectedPeakCount, 4);
verifyEqual(testCase, scaledSummary.ScattererRange3dBMeanM, summary.ScattererRange3dBMeanM);
verifyLessThan(testCase, abs(scaledSummary.ScattererCrossRange3dBMeanM - ...
    summary.ScattererCrossRange3dBMeanM * factor), 1e-10);
peaks = detail.peaks;
scaledPeaks = scaledDetail.peaks;
verifyEqual(testCase, scaledPeaks.peakRow, peaks.peakRow);
verifyEqual(testCase, scaledPeaks.peakColumn, peaks.peakColumn);
verifyLessThan(testCase, abs(scaledPeaks.crossRangeCoordinate - peaks.crossRangeCoordinate * factor), 1e-10);
verifyLessThan(testCase, abs(scaledPeaks.crossRange3dBWidth - peaks.crossRange3dBWidth * factor), 1e-10);
verifyEqual(testCase, isarRes.post.crossAxisM, originalAxes);
end

function test_plot_axes(testCase)
isarRes = testCase.TestData.isarRes;
factor = testCase.TestData.factor;
originalAxes = isarRes.post.crossAxisM;
plotCfg = struct('visible', 'off');
[defaultData, defaultLimits] = read_plot_axis(isarRes, plotCfg);
plotCfg.crossRangeProjectionMode = "effectiveLos";
[losData, losLimits] = read_plot_axis(isarRes, plotCfg);
verifyEqual(testCase, defaultData, losData);
verifyEqual(testCase, defaultLimits, losLimits);
verifyEqual(testCase, losData([1, end]), originalAxes{1}([1, end]));
plotCfg.crossRangeProjectionMode = "ignoreLosProjection";
[scaledData, scaledLimits] = read_plot_axis(isarRes, plotCfg);
verifyLessThan(testCase, abs(scaledData - losData * factor), 1e-10);
verifyLessThan(testCase, abs(scaledLimits - losLimits * factor), 1e-10);
verifyEqual(testCase, isarRes.post.crossAxisM, originalAxes);
end

function [yData, yLimits] = read_plot_axis(isarRes, plotCfg)
fig = plot_isar_images(isarRes, plotCfg);
closeFigure = onCleanup(@() close(fig));
img = findobj(fig, 'Type', 'image');
assert(isscalar(img), '单目标图窗应包含一幅 ISAR 图像。');
yData = img.YData;
yLimits = ylim(ancestor(img, 'axes'));
end

function test_resolver_defaults_and_fallback(testCase)
isarRes = testCase.TestData.isarRes;
isarRes.post = rmfield(isarRes.post, 'crossRangeGeometry');
isarRes.post.crossAxisM{1} = single(isarRes.post.crossAxisM{1}(:));
axisM = isarRes.post.crossAxisM{1};
[defaultAxis, unitFactor, mode] = isar_resolve_cross_axis(isarRes.post, 1);
verifyEqual(testCase, defaultAxis, axisM);
verifyEqual(testCase, unitFactor, 1);
verifyEqual(testCase, mode, "effectiveLos");
for value = {[], '', "", 'EFFECTIVELOS'}
    [result, ~, mode] = isar_resolve_cross_axis(isarRes.post, 1, value{1});
    verifyEqual(testCase, result, axisM);
    verifyEqual(testCase, mode, "effectiveLos");
end
[scaledAxis, factor, mode] = isar_resolve_cross_axis(isarRes, 1, 'IGNORELOSPROJECTION');
verifyEqual(testCase, mode, "ignoreLosProjection");
verifyEqual(testCase, factor, testCase.TestData.factor);
verifyEqual(testCase, scaledAxis, double(axisM) .* factor);
end

function test_projection_errors(testCase)
isarRes = testCase.TestData.isarRes;
unsupported = 'RV_ISAR_Path:UnsupportedCrossRangeProjectionMode';
missingGeometry = 'RV_ISAR_Path:MissingCrossRangeGeometry';
cfg = struct('crossRangeProjectionMode', "unknown", 'visible', 'off');
verifyError(testCase, @() assess_isar_scatterers(isarRes, cfg), unsupported);
verifyError(testCase, @() plot_isar_images(isarRes, cfg), unsupported);
mode = "ignoreLosProjection";
cfg.crossRangeProjectionMode = mode;
legacyPost = rmfield(isarRes.post, 'crossRangeGeometry');
verifyError(testCase, @() assess_isar_scatterers(legacyPost, cfg), missingGeometry);
verifyError(testCase, @() plot_isar_images(legacyPost, cfg), missingGeometry);
verifyError(testCase, @() isar_resolve_cross_axis(isarRes, 2, mode), missingGeometry);

% post 含几何字段时，即使 scene 中的几何有效，也必须报告 post 数据错误。
for invalidRate = {0, -1, Inf, NaN, [1, 2]}
    isarRes.post.crossRangeGeometry(1).effectiveRateRadps = invalidRate{1};
    verifyError(testCase, @() isar_resolve_cross_axis(isarRes, 1, mode), missingGeometry);
end
isarRes.post.crossRangeGeometry = isarRes.scene.crossRangeGeometry;
for invalidOmega = {[0, 0, 0], [1, 2], [1, 2, NaN], [Inf, 0, 1]}
    isarRes.post.crossRangeGeometry(1).effectiveAngularVelocity_I = invalidOmega{1};
    verifyError(testCase, @() isar_resolve_cross_axis(isarRes, 1, mode), missingGeometry);
end
end
