function test_md_zt_modular_run()
%TEST_MD_ZT_MODULAR_RUN 验证轻量任务的纯计算分发与两个脚本入口。
%
% 功能说明：
%   用理想点、单场景四轨和 spin/smoke 验证输出、文件与图窗契约；
%   在独立的函数工作区执行脚本，对照同一随机种子的 DT_MD 数值结果。
% 输入参数：
%   无。
% 输出参数：
%   无。通过时打印 PASS，失败时抛出异常。

root = fileparts(fileparts(mfilename('fullpath')));
oldPath = path;
restorePath = onCleanup(@() path(oldPath));
run(fullfile(root, 'startup_project.m'));
before = run_state(root);
cleanFigures = onCleanup(@() delete_new_figures(before.figures));

options = struct('ca', struct('durationSec', 0.2, 'idealOnly', true), ...
    'waveform', struct('Na', 8, 'nativeWorkers', 1));
[res, scene] = md_zt_run("resolution_2d", options);
check_state(root, before, "resolution_2d");
assert(res.task == scene.task && scene.task == "resolution_2d");
assert(isequal(scene.tFrames, [0; 0.1; 0.2]) && isscalar(res.cuts));
assert(res.cuts.sceneTag == "ideal" && string(res.table.scene) == "ideal");
assert(isfinite(res.cuts.rangeFwhm) && res.cuts.rangeFwhm > 0);
assert(isfinite(res.cuts.dopFwhm) && res.cuts.dopFwhm > 0);

cases = table("unit_spin", 1, 1, 3, 0, 0, 'VariableNames', ...
    {'caseId','spinFrequencyHz','precessionFrequencyHz','precessionHalfAngleDeg', ...
     'swingAmplitudeDeg','swingFrequencyHz'});
spin = md_zt_run("spin_identify", struct('Cases', cases));
check_state(root, before, "spin_identify");
assert(spin.task == "spin_identify" && isequal(spin.table.caseId, cases.caseId));
assert(spin.table.spinDetected && abs(spin.table.estSpinHz - cases.spinFrequencyHz) < 0.02);

% 直接把四点结果的锥尖列传给识别核，使用仅存在于内存中的 caseId。
one = spin.tracks{1};
tracks = table(repmat(cases.caseId, numel(one.t), 1), one.t, one.y(:,1), ...
    'VariableNames', {'caseId','receiveMidpointSec','extractedTipPeakHz'});
tip = md_zt_run("tip_identify", struct('trackResult', struct('cases', cases, 'tracks', tracks)));
check_state(root, before, "tip_identify");
assert(tip.task == "tip_identify" && isequal(tip.table.caseId, cases.caseId));
assert(tip.table.modeCorrect && isequal(tip.fits{1}.y, tracks.extractedTipPeakHz));

% 纯计算即使收到旧版显示和保存开关也仅返回数据。
dtOpts = struct('MotionModes', "spin", 'RunProfile', "smoke");
dt = md_zt_run("dt_md", dtOpts);
check_state(root, before, "dt_md");
assert(dt.task == "dt_md" && isequal(dt.summary.Mode, "spin") && dt.config.runProfile == "smoke");
assert(numel(dt.pulseTimeSec) == 64 && all(isfinite(dt.modes.isar.image), 'all'));

[fromMain, mainScene] = run_main(root, md_zt_default_config("dt_md", struct('dtMd', dtOpts)));
check_state(root, before, "main");
assert(mainScene.task == "dt_md" && mainScene.cfg.dtMd.MotionModes == "spin");
compare_dt(fromMain, dt);

dtOpts.ShowFigures = false;
dtOpts.SaveResults = false;
direct = dt_md_run(dtOpts);
check_state(root, before, "dt_md_run");
[legacy, summary] = run_legacy(root, dtOpts);
check_state(root, before, "DT_MD_simulation");
assert(legacy.outputDirectory == "" && all(structfun(@(p) strlength(p) == 0, legacy.outputFiles)));
assert(isequaln(summary, direct.summary));
compare_dt(legacy, direct);
fprintf('PASS test_md_zt_modular_run\n');
end

function [actual, builtScene] = run_main(root, mdCfg) %#ok<INUSD>
run(fullfile(root, 'main.m'));
actual = result;
builtScene = scene;
end

function [actual, summary] = run_legacy(root, DT_MD_options) %#ok<INUSD>
run(fullfile(root, 'code', 'DT_MD_simulation.m'));
actual = DT_MD_results;
summary = DT_MD_summary;
end

function compare_dt(actual, expected)
assert(actual.task == expected.task && isequaln(actual.summary, expected.summary));
assert(isequal(actual.pulseTimeSec, expected.pulseTimeSec));
assert(isequaln(actual.modes.hrrf.aligned, expected.modes.hrrf.aligned));
assert(isequaln(actual.modes.microDopplerSignal, expected.modes.microDopplerSignal));
assert(isequaln(actual.modes.isar.image, expected.modes.isar.image));
end

function state = run_state(root)
state.cwd = pwd;
entries = dir(state.cwd);
state.entries = sort(string({entries.name}));
outputs = dir(fullfile(root, 'results', '**', '*'));
state.outputs = sort(fullfile(string({outputs.folder}), string({outputs.name})));
state.figures = findall(groot, 'Type', 'figure');
end

function check_state(root, before, task)
after = run_state(root);
assert(isequal(before, after), '%s 改变了工作目录、文件列表或图窗。', task);
end

function delete_new_figures(original)
figs = findall(groot, 'Type', 'figure');
delete(figs(~ismember(figs, original)));
end
