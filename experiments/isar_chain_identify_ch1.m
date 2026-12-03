function out = isar_chain_identify_ch1(options)
%ISAR_CHAIN_IDENTIFY_CH1 运行全场 CA 盲识别实验并保存兼容的 CSV/MAT。
%
% 功能说明：
%   在 OutputDirectory 下创建独立运行目录，保存带测量来源标记的结果。
% 输入参数：
%   options - 可选，1×1 struct。OutputDirectory 默认项目结果目录；
%             DurationSec 默认 5 s，RangeModel 默认 centre，RecordMode 默认
%             measured，BeatOffsetHz 默认 20 MHz。空字段使用默认值。
% 输出参数：
%   out     - 1×1 struct，含 table、outputDirectory (string) 与 runInfo。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root, 'functions'));
ensure_md_zt_paths();
cfg = md_zt_default_config("ca_chain");
Tobs = opt(options, 'DurationSec', cfg.ca.durationSec);
cfg.ca.durationSec = Tobs;
cfg.ca.beatOffsetHz = opt(options, 'BeatOffsetHz', cfg.ca.beatOffsetHz);
cfg.measurement.rangeModel = lower(string(opt(options, 'RangeModel', cfg.measurement.rangeModel)));
cfg.measurement.recordMode = lower(string(opt(options, 'RecordMode', cfg.measurement.recordMode)));
parent = opt(options, 'OutputDirectory', fullfile(root, 'results', 'isar_chain_identify_ch1_20261123'));
scene = md_zt_build_scene(cfg);
scenes = scene.scenes;
m = scene.cfg.measurement;
runInfo = isar_ca_run_info(parent, mfilename, m.rangeModel, m.recordMode, m.rangeSigmaM, m.velocitySigmaMps);
runInfo.beatOffsetHz = cfg.ca.beatOffsetHz;
result = md_ca_run_chain(scene);
saveOpts = struct('enable', true, 'dir', runInfo.outputDirectory);
[~, tbl] = assess_md_ca_chain(result, struct('runInfo', runInfo), saveOpts);
save(fullfile(runInfo.outputDirectory, 'chain_identify_ch1.mat'), 'tbl', 'scenes', 'Tobs', 'runInfo');
out = struct('table', tbl, 'outputDirectory', runInfo.outputDirectory, 'runInfo', runInfo);
end

function value = opt(options, name, fallback)
if isfield(options, name) && ~isempty(options.(name))
    value = options.(name);
else
    value = fallback;
end
end
