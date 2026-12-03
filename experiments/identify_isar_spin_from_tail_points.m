function result = identify_isar_spin_from_tail_points(options)
%IDENTIFY_ISAR_SPIN_FROM_TAIL_POINTS 运行四点自旋识别并导出原实验结果。
%
% 功能说明：
%   支持合成轨迹或 TrackFile，按原约定保存 CSV、MAT 和两幅可选 PNG。
% 输入参数：
%   options - 可选，标量 struct，OutputDirectory 指定导出目录，GenerateFigures 默认 true。
%             Cases、TrackFile、NoiseHz (Hz)、NoiseSeed 传给识别计算层。
% 输出参数：
%   result - 标量 struct，保留原实验的配置、识别表与逐场景拟合结果。

if nargin < 1 || isempty(options), options = struct(); end
root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
outDir = char(opt(options, 'OutputDirectory', fullfile(root, 'results', 'isar_spin_tail_points_20261021')));
saveOpts = struct('enable',true,'dir',outDir,'dpi',120);
core = md_identify_spin_batch([], options);
assess_md_spin_identification(core, struct('printSummary',true), saveOpts);
summary = rmfield(core,'task');
save(fullfile(outDir,'spin_identification.mat'),'summary');
if opt(options,'GenerateFigures',true)
    close(plot_md_spin_identification(core, struct('visible','off'), saveOpts));
end
result = summary;
fprintf('DONE %s\n',outDir);
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
