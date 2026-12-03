function [name, audit, fit] = isar_tip_colour_overlay(one, out, rho)
%ISAR_TIP_COLOUR_OVERLAY 保存旧版锥尖彩色叠加图和拟合审计。
%
% 功能说明：
%   委派绘图后关闭临时图窗，保留同名 PNG 和 FIG。
% 输入参数：
%   one - 标量 struct，单场景锥尖提取结果。out - 标量文本，导出目录。
%   rho - 标量 double，前 3 s 相关系数。
% 输出参数：
%   name - 标量 string，PNG 路径。audit - 单行 table，含拟合误差 (Hz)。fit - 谐波拟合 struct。

root = fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'functions'));
ensure_md_zt_paths();
saveOpts = struct('enable',true,'dir',out,'dpi',120,'saveFig',true);
[fig, audit, fit, name] = plot_md_tip_colour_overlay(one, rho, struct('visible','off'), saveOpts);
close(fig);
end
