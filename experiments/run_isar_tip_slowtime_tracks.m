function result = run_isar_tip_slowtime_tracks(options)
%RUN_ISAR_TIP_SLOWTIME_TRACKS 提取锥尖轨迹并保存兼容的断点、表格与图组。
%
% 功能说明：
%   按 caseId 复用门策略、帧序列及频率坐标一致的断点，新场景完成后保存断点。
% 输入参数：
%   options - 可选，标量 struct，Cases 工况表、DurationSec (s)、FrameIndices、NativeWorkers（默认 8）、
%             OutputDirectory。Resume 和 GenerateFigures 默认 true，可指定 SavedDopplerHalfSpanHz 及 CaseCompletedFcn。
% 输出参数：
%   result - 标量 struct，含原实验的轨迹、工况、配置与 outputDirectory。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
out = char(opt(options,'OutputDirectory',fullfile(root,'results','isar_tip_slowtime_20261020')));
if ~isfolder(out), mkdir(out); end
diary(fullfile(out,'run_log.txt'));
diaryGuard = onCleanup(@() diary('off'));
timer = tic;
options.NativeWorkers = opt(options,'NativeWorkers',8);
options.Verbose = true;
saveOpts = struct('enable',true,'dir',out,'dpi',120);
options.CheckpointLoader = @(q) load_checkpoint(q, out);
options.CheckpointSaver = @(one) save_checkpoint(one, out);
core = md_track_extract_tip(options);
save_output_artifact(core.tracks, "table", saveOpts, "tip_extracted_tracks");
save_output_artifact(core.audits, "table", saveOpts, "waveform_audit");
save_output_artifact(core.truth, "table", saveOpts, "tip_geometry_tracks");
save_output_artifact(core.summary, "table", saveOpts, "tip_extraction_summary");
result = rmfield(core,{'task','sceneResults','audits','truth'});
result.outputDirectory = string(out);
result = orderfields(result, {'configuration','processing','cases','summary','tracks','outputDirectory', ...
    'rangeGatePolicy','displayNormalizedPerCpi','typicalPointCompensationEnabled','slowTimeMeanRemoved','durationSec', ...
    'identificationCfg','hasIsolatedChannels'});
save(fullfile(out,'summary.mat'),'result');
if opt(options,'GenerateFigures',true)
    saveOpts.saveFig = true;
    close(plot_md_tip_comparison(core, struct('visible','off'), saveOpts));
end
disp(result.summary);
fprintf('DONE %s | %.1f s\n',out,toc(timer));
end

function one = load_checkpoint(q, out)
one = [];
file = fullfile(out, q.caseId+"_tip_result.mat");
if isfile(file)
    cached = load(file,'one');
    one = cached.one;
end
end

function save_checkpoint(one, out)
% Publish a complete MAT so an interrupted save cannot replace a usable checkpoint.
pendingFile = [tempname(out), '.mat'];
guard = onCleanup(@() discard_pending(pendingFile));
save(pendingFile, 'one');
movefile(pendingFile, fullfile(out,one.scene.caseId+"_tip_result.mat"), 'f');
end

function discard_pending(file)
if isfile(file), delete(file); end
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
