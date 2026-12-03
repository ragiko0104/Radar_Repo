function mdCfg = md_zt_default_config(taskPreset, overrides)
%MD_ZT_DEFAULT_CONFIG 构建任务预设，递归合并配置并更新波形派生量。
%
% 功能说明：
%   帧时间以秒计，波形频率以 Hz 计，目标平动量采用 SI 单位。
%   标量子结构按字段合并，非标量场景数组整体替换。载频、波长及调频率由频带、
%   传播速度及脉宽确定。dtMd 字段对应 DT_MD_simulation 的 DT_MD_options。
%   target.preset 可取 rcs 或 rcs_cone；RCS 识别的默认波长与驻留时间跟随波形。
%
% 输入参数：
%   taskPreset - 可选，标量文本，默认 "ca_chain"；亦可传入已有的标量配置。
%   overrides  - 可选，1×1 struct，局部覆盖字段，默认空结构体。
% 输出参数：
%   mdCfg      - 1×1 struct，任务开关、波形、雷达、目标、测量和处理参数。

if nargin < 1 || isempty(taskPreset), taskPreset = "ca_chain"; end
if nargin < 2 || isempty(overrides), overrides = struct(); end
validateattributes(overrides, {'struct'}, {'scalar'});
explicit = overrides;
previous = struct();
if isstruct(taskPreset)
    validateattributes(taskPreset, {'struct'}, {'scalar'});
    previous = taskPreset;
    overrides = merge_fields(taskPreset, overrides);
    taskPreset = "ca_chain";
    if isfield(overrides, 'switches') && isfield(overrides.switches, 'task')
        taskPreset = overrides.switches.task;
    end
end
task = lower(string(taskPreset));
assert(isscalar(task) && ismember(task, ["ca_chain", "ten_targets", ...
    "resolution_2d", "tip_retest", "tip_identify", "spin_identify", "dt_md"]), ...
    'MD_ZT:UnknownTask', '未知的 MD_ZT 任务预设。');
mdCfg.switches = struct('task', task);
mdCfg.waveform = struct('fs', 1e9, 'fs_scope', 200e6, 'T', 1e-3, ...
    'Tr', 100e-6, 'fL', 11.8e9, 'fH', 17.8e9, 'propagationSpeed', 3e8, ...
    'Ta', 1e-3, 'Na', 32, 'startTimeSec', 0, 'nativeWorkers', 8, ...
    'generatePriorWaveform', false, 'recordPolicy', "TIGHT_EMPTY_TAIL");
mdCfg.radar = struct('position_I', [0 0 0], 'velocity_I', [0 0 0], 'dopplerSign', -1);
preset = scatterermodel.configs.cfg_legacy_ZXT4();
mdCfg.target = struct('preset', preset.name, 'spec', preset.spec, ...
    'range0M', 10050, 'velocityMps', 3468, 'accelerationMps2', -150, ...
    'attitude0YprRad', preset.initialAttitudeYprRad, 'goldenConfigPath', "", ...
    'rcsOverrides', struct());
mdCfg.measurement = struct('rangeModel', "centre", 'recordMode', "measured", ...
    'rangeSigmaM', 0.02, 'velocitySigmaMps', 0.3, 'seedBase', 9100);
mdCfg.ca = struct('durationSec', 5, 'frameStepSec', 0.1, 'beatOffsetHz', 20e6, ...
    'nPad', 8, 'rangeAlignmentMode', "INTEGER", 'rangeMigrationMode', "FFT2048_SINGLE", ...
    'phaseCompensationModes', "MODEL_CA", 'gateHalfWidthBins', 3, ...
    'scenes', struct([]), 'idealOnly', false);
switch task
    case "ca_chain"
        % 保留原识别实验从 Mach 换算到 m/s 的双精度初值。
        mdCfg.target.velocityMps = 10.2 * 340;
        mdCfg.ca.scenes = struct( ...
            'tag', {'prec_fp1_a10', 'prec_fp3_a5', 'prec_swing_w3', 'prec_swing_w5'}, ...
            'mode', {"coneSpin", "coneSpin", "coneSwingSpin", "coneSwingSpin"}, ...
            'fp', {1, 3, 1, 2}, 'alpha', {10, 5, 10, 20}, ...
            'fw', {0, 0, 1, 1}, 'A', {0, 0, 3, 5});
    case "ten_targets"
        mdCfg.measurement.seedBase = 7300;
        mdCfg.ca.durationSec = 2;
        mdCfg.ca.phaseCompensationModes = ["VARIANCE_UNIT", "MODEL_CV", "MODEL_CA"];
        mdCfg.ca.scenes = struct('tag', 'precession', 'mode', "coneSpin", ...
            'fs', 1, 'fp', 1, 'alpha', 20, 'A', 0, 'fw', 1);
    case "resolution_2d"
        mdCfg.measurement.seedBase = 22;
        mdCfg.ca.durationSec = 2;
        mdCfg.ca.scenes = struct('tag', {'ideal', 'precession', 'prec_nutation'}, ...
            'mode', {"spin", "coneSpin", "coneSwingSpin"}, 'fs', {0, 1, 1}, ...
            'fp', {0, 1, 1}, 'alpha', {0, 10, 10}, 'A', {0, 0, 5}, 'fw', {0, 0, 1});
end
mdCfg.identification = isar_tip_motion_cfg();
mdCfg.dtMd = struct('MotionModes', "ALL", 'RunProfile', "reference", ...
    'ShowFigures', true, 'SaveResults', true, 'AddNoise', true, 'SNRdB', 0, ...
    'RandomSeed', 20251107);
rcsPresets = ["rcs", "rcs_cone"];
isRcs = has_field(overrides, 'target', 'preset') && ...
    ismember(lower(string(overrides.target.preset)), rcsPresets);
if isRcs
    rcsDefaults = struct('waveform', struct('fL', 12e9, 'fH', 18e9), ...
        'identification', struct('tipLeverM', 0.874));
    scenes = mdCfg.ca.scenes;
    switch task
        case "ca_chain"
            [scenes.tag] = deal('prec_fp1_a6','prec_fp3_a5','prec_swing_w3','prec_swing_w4');
            scenes(3).fp = 1.5;
            [scenes.alpha] = deal(6,5,5,6);
            [scenes.A] = deal(0,0,3,4);
        case "ten_targets"
            scenes.alpha = 8;
        case "resolution_2d"
            [scenes.alpha] = deal(0,6,6);
            [scenes.A] = deal(0,0,4);
    end
    rcsDefaults.ca.scenes = scenes;
    switching = has_field(previous,'target','preset') && ...
        ~ismember(lower(string(previous.target.preset)), rcsPresets);
    if switching
        % 旧预设中的频带、几何与工况不能遮盖新预设；本次显式覆盖最后应用。
        mdCfg = merge_fields(mdCfg, previous);
        overrides = explicit;
    end
    mdCfg = merge_fields(mdCfg, rcsDefaults);
    syncLambda = ~has_field(overrides,'identification','lambdaM') || ...
        (~has_field(explicit,'identification','lambdaM') && ...
        has_field(previous,'waveform','lambda') && ...
        previous.identification.lambdaM == previous.waveform.lambda);
    syncDwell = ~has_field(overrides,'identification','dwellSec') || ...
        (~has_field(explicit,'identification','dwellSec') && ...
        has_field(previous,'waveform','Na') && has_field(previous,'waveform','Ta') && ...
        previous.identification.dwellSec == previous.waveform.Na * previous.waveform.Ta);
end
mdCfg = merge_fields(mdCfg, overrides);
validateattributes(mdCfg.target.rcsOverrides, {'struct'}, {'scalar'});
assert(strcmpi(mdCfg.switches.task, task), 'MD_ZT:TaskMismatch', ...
    'switches.task 与任务预设不一致。');
mdCfg.switches.task = task;
w = mdCfg.waveform;
for name = ["fs", "fs_scope", "Tr", "T", "Ta", "fL", "fH", "propagationSpeed"]
    validateattributes(w.(name), {'numeric'}, {'real','scalar','finite','positive'}, mfilename, name);
end
assert(w.fH > w.fL, 'MD_ZT:FrequencyBand', 'fH 必须大于 fL。');
validateattributes(w.Na, {'numeric'}, {'scalar','positive','integer'});
w.fc = (w.fH + w.fL) / 2;
w.lambda = w.propagationSpeed / w.fc;
w.kr = (w.fH - w.fL) / w.Tr;
mdCfg.waveform = w;
if isRcs
    if syncLambda, mdCfg.identification.lambdaM = w.lambda; end
    if syncDwell, mdCfg.identification.dwellSec = w.Na * w.Ta; end
end
mdCfg.radar.carrierFrequencyHz = w.fc;
mdCfg.radar.wavelengthM = w.lambda;
mdCfg.measurement.rangeModel = lower(string(mdCfg.measurement.rangeModel));
mdCfg.measurement.recordMode = lower(string(mdCfg.measurement.recordMode));
assert(isscalar(mdCfg.measurement.rangeModel) && ...
    ismember(mdCfg.measurement.rangeModel, ["centre", "tip"]), ...
    'ISAR:Chain:RangeModel', 'RangeModel must be "centre" or "tip".');
assert(isscalar(mdCfg.measurement.recordMode) && ...
    ismember(mdCfg.measurement.recordMode, ["measured", "exact"]), ...
    'ISAR:Chain:RecordMode', 'RecordMode must be "measured" or "exact".');
end

function tf = has_field(s, group, name)
tf = isfield(s, group) && isfield(s.(group), name);
end

function base = merge_fields(base, patch)
names = fieldnames(patch);
for i = 1:numel(names)
    key = names{i};
    value = patch.(key);
    if isstruct(value) && isscalar(value) && isfield(base, key) && ...
            isstruct(base.(key)) && isscalar(base.(key))
        base.(key) = merge_fields(base.(key), value);
    else
        base.(key) = value;
    end
end
end
