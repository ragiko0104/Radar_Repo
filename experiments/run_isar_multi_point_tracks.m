function result = run_isar_multi_point_tracks(options)
%RUN_ISAR_MULTI_POINT_TRACKS 提取四个散射点的慢时间轨迹并保存兼容表格。
%
% 功能说明：
%   将逐场景 P1…P4 峰值及工况写入 CSV、MAT 与日志。
% 输入参数：
%   options - 可选，标量 struct，Cases 工况表、DurationSec (s)、FrameIndices、NativeWorkers（默认 8）、
%             OutputDirectory。GenerateFigures 保留原接口。
% 输出参数：
%   result - 标量 struct，含原实验的轨迹、工况、配置与 outputDirectory。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
out = char(opt(options,'OutputDirectory',fullfile(root,'results','isar_multi_point_tracks_20261021')));
if ~isfolder(out), mkdir(out); end
diary(fullfile(out,'run_log.txt'));
diaryGuard = onCleanup(@() diary('off'));
timer = tic;
options.NativeWorkers = opt(options,'NativeWorkers',8);
options.Verbose = true;
saveOpts = struct('enable',true,'dir',out,'dpi',120);
core = md_track_extract_multi_point(options);
save_output_artifact(core.tracks, "table", saveOpts, "multi_point_tracks");
save_output_artifact(core.cases, "table", saveOpts, "multi_point_cases");
result = rmfield(core,'task');
result.outputDirectory = string(out);
result = orderfields(result, {'cases','tracks','outputDirectory','configuration','processing', ...
    'gateHalfWidthBins','channelOrder'});
save(fullfile(out,'multi_point_tracks.mat'),'result');
fprintf('DONE %s | %.1f s\n',out,toc(timer));
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
