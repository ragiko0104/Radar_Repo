function simCfg = rcs_demo_lowspeed_config(overrides)
%RCS_DEMO_LOWSPEED_CONFIG 构造实验室低速转台的 RV 与 ISAR 演示配置。
%
% 功能说明：
%   在项目默认波形上选取第一个目标，以 0.25 Hz 绕体轴 Z 转动。
%   16 发脉冲首尾相隔 15 ms，累计转角为 1.35°。
%   legacy_ZXT4 与共享表混排时，两者的窄带回波功率相差约 24–30 dB。
%   两目标演示可保留局部 CFAR 检测结果，使用既有调用选项：
%     simCfg.targets.targetIndices = [1 2];
%     simCfg.scatterer.modelTypes = {"legacy_ZXT4"; "rcs"};
%     simCfg.switches.runMode = "both";
%     opts.rvOptions.cfarOverrides.peakAverageMode = 'NO';
%     result = rv_isar_run(simCfg, opts);
%
% 输入参数：
%   overrides - 可选 1×1 struct，递归覆盖任意配置字段，默认 struct()。
%
% 输出参数：
%   simCfg - 1×1 struct，可直接传入 rv_isar_run。距离单位 m，角速度 rad/s。

demo.targets = struct('R0', [10050; 20050], 'targetIndices', 1, ...
    'v_Mach', [0.05; 0.08], 'a_g', [0.1; 0.1]);
demo.scatterer.modelTypes = "rcs";
demo.isar = struct('Na', 16, 'bodyRotationMode', "constantBodyRate", ...
    'omegaBody_B', [0, 0, pi/2]);
if nargin >= 1 && ~isempty(overrides)
    validateattributes(overrides, {'struct'}, {'scalar'});
    demo = merge_fields(demo, overrides);
end
simCfg = rv_isar_default_config(demo);
end

function dst = merge_fields(dst, src)
names = fieldnames(src);
for k = 1:numel(names)
    name = names{k};
    if isfield(dst, name) && isstruct(dst.(name)) && isscalar(dst.(name)) && ...
            isstruct(src.(name)) && isscalar(src.(name))
        dst.(name) = merge_fields(dst.(name), src.(name));
    else
        dst.(name) = src.(name);
    end
end
end
