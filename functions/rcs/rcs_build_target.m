function [target, resolvedCfg] = rcs_build_target(motion, opts)
%RCS_BUILD_TARGET 用刚体参考骨架承载频率与视角复散射表。
%
% 功能说明：
%   以底面圆心为体坐标原点，构造一个轴向前端和三个底缘点。
%   骨架用于几何显示和运动学，回波由所选极化的整目标复增益给出。
%   默认分离锥尖与锥底等剩余散射，仅将锥尖的几何相位对齐后插值。
%
% 输入参数：
%   motion - 1×1 struct，公共库刚体运动参数，位置 m，速度 m/s。
%   opts - 可选 1×1 struct。dataset 为内存表，workbookPath 为工作簿路径，
%     均省略时读共享表。polarization 默认 theta，rfSampleRateHz 默认 50e9 Hz，
%     intraPulseModel 默认 TIME_SCALE，aspectInterpMethod 默认 scattererAligned，
%     另可选 complexLinear（复数线性插值）或 nearest（最近邻）。
%     outOfRangePolicy 默认 error，timeScaleOptions 默认 struct()。
%     initialAttitudeYprRad 默认 [-3*pi/4,0,0]，依次为偏航、俯仰、滚转 (rad)。
%
% 输出参数：
%   target - 1×1 struct，符合 scatterermodel 接口的四点刚体。
%   resolvedCfg - 1×1 struct，保存在 target.metadata.rcs 的完整生效配置。

if nargin < 2 || isempty(opts), opts = struct(); end
validateattributes(motion, {'struct'}, {'scalar'});
validateattributes(opts, {'struct'}, {'scalar'});
source = [];
if isfield(opts, 'dataset') && ~isempty(opts.dataset)
    source = opts.dataset;
elseif isfield(opts, 'workbookPath')
    source = opts.workbookPath;
end
ds = rcs_load_dataset(source);
cfg = struct('enabled', true, 'dataset', ds, 'polarization', "theta", ...
    'rfSampleRateHz', 50e9, 'intraPulseModel', "TIME_SCALE", ...
    'aspectInterpMethod', "scattererAligned", 'outOfRangePolicy', "error", ...
    'coneAxisBody', [0, -1, 0], 'timeScaleOptions', struct(), ...
    'initialAttitudeYprRad', [-3*pi/4, 0, 0]);
for name = ["polarization","rfSampleRateHz","intraPulseModel","aspectInterpMethod", ...
        "outOfRangePolicy","timeScaleOptions","initialAttitudeYprRad"]
    if isfield(opts, name) && ~isempty(opts.(name))
        cfg.(name) = opts.(name);
    end
end
cfg.polarization = string(validatestring(cfg.polarization, {'theta','phi'}));
cfg.intraPulseModel = string(validatestring(cfg.intraPulseModel, {'TIME_SCALE','FROZEN'}));
cfg.aspectInterpMethod = string(validatestring(cfg.aspectInterpMethod, ...
    {'scattererAligned','complexLinear','nearest'}));
cfg.outOfRangePolicy = string(validatestring(cfg.outOfRangePolicy, {'error','clamp'}));
validateattributes(cfg.timeScaleOptions, {'struct'}, {'scalar'});
validateattributes(cfg.initialAttitudeYprRad, {'numeric'}, {'real','finite','vector','numel',3});
cfg.initialAttitudeYprRad = reshape(double(cfg.initialAttitudeYprRad), 1, 3);
validateattributes(cfg.rfSampleRateHz, {'numeric'}, {'real','finite','scalar','>',2*ds.frequencyHz(end)});
cfg.rfSampleRateHz = double(cfg.rfSampleRateHz);
df = ds.frequencyHz(2) - ds.frequencyHz(1);
bins = round(ds.frequencyHz / df);
assert(round(cfg.rfSampleRateHz/df)*df == cfg.rfSampleRateHz && ...
    all(bins*df == ds.frequencyHz) && all(diff(bins) == 1), ...
    'RV_ISAR_Path:InvalidRcsFrequencyGrid', '频率轴必须落在连续 DFT 栅格上，fsRf/df 必须为整数。');
angles = [0; 120; 240];
rim = ds.geometry.baseRadiusM .* [cosd(angles), zeros(3,1), sind(angles)];
motion.attitude0YprRad = cfg.initialAttitudeYprRad;
target = scatterermodel.createRigidPointCloudTarget([0, -ds.geometry.lengthM, 0; rim], ...
    1, motion, struct('GroupKeys', "rcs", 'GroupNames', "RCS"));
target.metadata.rcs = cfg;
resolvedCfg = cfg;
end
