function out = isar_multi_frame_10targets_v2(options)
%ISAR_MULTI_FRAME_10TARGETS_V2 运行黄金十目标 CA 实验并导出逐帧本振审计。
%
% 功能说明：
%   每次创建独立运行目录，输出旧版 CSV 汇总、逐帧 CSV 和 v7.3 MAT 图像。
% 输入参数：
%   options - 可选，1×1 struct。OutputDirectory 默认项目结果目录；
%             DurationSec 默认 2 s，RecordMode 默认 measured，
%             GoldenConfigPath 默认项目自带的十目标 JSON。
% 输出参数：
%   out     - 1×1 struct，含 table、outputDirectory (string) 与 runInfo。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root, 'functions'));
ensure_md_zt_paths();
cfg = md_zt_default_config("ten_targets");
cfg.ca.durationSec = opt(options, 'DurationSec', cfg.ca.durationSec);
cfg.measurement.recordMode = opt(options, 'RecordMode', cfg.measurement.recordMode);
cfg.target.goldenConfigPath = opt(options, 'GoldenConfigPath', cfg.target.goldenConfigPath);
parent = opt(options, 'OutputDirectory', fullfile(root, 'results', 'isar_multi_frame_10targets_v2_20261123'));
scene = md_zt_build_scene(cfg);
m = scene.cfg.measurement;
runInfo = isar_ca_run_info(parent, mfilename, m.rangeModel, m.recordMode, m.rangeSigmaM, m.velocitySigmaMps);
runInfo.goldenConfigPath = string(scene.golden.sourcePath);
result = md_ca_run_ten_targets(scene);
saveOpts = struct('enable', true, 'dir', runInfo.outputDirectory);
[detail, tbl] = assess_md_ten_targets(result, struct('runInfo', runInfo), saveOpts);
loAudit = detail.loAudit;
save_output_artifact(loAudit, "table", saveOpts, "lo_audit_per_frame");
img = result.images;
fd = result.fd;
ranges = result.ranges;
accR = result.accR;
velR = result.velR;
Tobs = result.durationSec;
save(fullfile(runInfo.outputDirectory, 'multi_frame_10targets_v2.mat'), ...
    'img', 'tbl', 'fd', 'ranges', 'accR', 'velR', 'Tobs', 'runInfo', 'loAudit', '-v7.3');
out = struct('table', tbl, 'outputDirectory', runInfo.outputDirectory, 'runInfo', runInfo);
end

function value = opt(options, name, fallback)
if isfield(options, name) && ~isempty(options.(name))
    value = options.(name);
else
    value = fallback;
end
end
