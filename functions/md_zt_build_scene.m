function scene = md_zt_build_scene(mdCfgOrTask, overrides)
%MD_ZT_BUILD_SCENE 展开配置中的帧轴、理论分辨率与各 CA 工况的散射目标。
%
% 功能说明：
%   十目标的位置、速度、加速度与拍频取自指定黄金记录；目标只构建一次。
%   已构建的场景可直接复用，传入配置覆盖时重新构建。
% 输入参数：
%   mdCfgOrTask - 可选，标量任务名、1×1 配置或场景 struct，默认 "ca_chain"。
%   overrides   - 可选，1×1 struct，格式同 md_zt_default_config，默认无覆盖。
% 输出参数：
%   scene       - 1×1 struct，含 cfg、waveform、sensor、targetSpec、目标与工况，
%                 Na×1 脉冲相对时间和 Nf×1 帧时刻 (s)、nf×1 多普勒轴 (Hz)、
%                 距离 (m) 及多普勒 (Hz) 理论限值。ten_targets 另含 golden。

if nargin < 1 || isempty(mdCfgOrTask), mdCfgOrTask = "ca_chain"; end
if nargin < 2 || isempty(overrides), overrides = struct(); end
if isstruct(mdCfgOrTask) && isfield(mdCfgOrTask, 'cfg') && isfield(mdCfgOrTask, 'tFrames')
    if isempty(fieldnames(overrides))
        scene = mdCfgOrTask;
        return
    end
    mdCfgOrTask = mdCfgOrTask.cfg;
end
cfg = md_zt_default_config(mdCfgOrTask, overrides);
w = cfg.waveform;
ca = cfg.ca;
validateattributes(ca.nPad, {'numeric'}, {'scalar','integer','positive'});
validateattributes(ca.frameStepSec, {'numeric'}, {'scalar','real','finite','positive'});
validateattributes(ca.durationSec, {'numeric'}, {'scalar','real','finite','nonnegative'});
validateattributes(w.startTimeSec, {'numeric'}, {'scalar','real','finite'});
validateattributes(ca.gateHalfWidthBins, {'numeric'}, {'scalar','integer','nonnegative'});
validateattributes(cfg.measurement.rangeSigmaM, {'numeric'}, {'scalar','real','finite','nonnegative'});
validateattributes(cfg.measurement.velocitySigmaMps, {'numeric'}, {'scalar','real','finite','nonnegative'});
scene.cfg = cfg;
scene.task = cfg.switches.task;
scene.waveform = w;
scene.sensor = cfg.radar;
scene.targetSpec = cfg.target.spec;
scene.tLocal = (0:w.Na - 1).' * w.Ta;
scene.nPad = ca.nPad;
scene.nf = w.Na * ca.nPad;
scene.fd = ((0:scene.nf - 1).' - floor(scene.nf / 2)) / (scene.nf * w.Ta);
scene.tFrames = w.startTimeSec + (0:ca.frameStepSec:ca.durationSec).';
scene.rangeLimitM = w.propagationSpeed / (2 * (w.fH - w.fL));
scene.dopLimitHz = 0.885893 / (w.Na * w.Ta);
scene.scenes = ca.scenes;
if ~ismember(scene.task, ["ca_chain", "ten_targets", "resolution_2d"]), return; end

assert(scene.task == "ca_chain" || cfg.measurement.rangeModel == "centre", ...
    'ISAR:Chain:RangeModel', '十目标与分辨率实验使用质心测距记录。');
if scene.task == "resolution_2d" && ca.idealOnly
    scene.scenes = scene.scenes(string({scene.scenes.tag}) == "ideal");
end
assert(~isempty(scene.scenes), 'MD_ZT:NoScenes', '所选 CA 工况为空。');
phaseModes = upper(string(ca.phaseCompensationModes(:).'));
if scene.task == "ten_targets"
    assert(isequal(sort(phaseModes), sort(["VARIANCE_UNIT", "MODEL_CV", "MODEL_CA"])), ...
        'MD_ZT:PhaseModes', '十目标比较需要特显点、CV 和 CA 三种方案。');
else
    assert(isscalar(phaseModes), 'MD_ZT:PhaseModes', '每个工况需要一个相位补偿方案。');
end
scene.frameOpts = struct('rangeAlignmentMode', ca.rangeAlignmentMode, ...
    'rangeMigrationMode', ca.rangeMigrationMode, 'phaseCompensationMode', phaseModes(1));
scene.recordOpts = struct('Mode', cfg.measurement.recordMode, ...
    'RangeSigmaM', cfg.measurement.rangeSigmaM, 'VelocitySigmaMps', cfg.measurement.velocitySigmaMps);

if scene.task == "ten_targets"
    assert(isscalar(scene.scenes), 'MD_ZT:GoldenScene', '黄金目标共用一个微动工况。');
    scene.golden = isar_golden_target_config(char(cfg.target.goldenConfigPath));
    ranges = scene.golden.rangeM;
    speeds = scene.golden.velocityMps;
    accelerations = scene.golden.accelerationMps2;
    caseIndex = ones(size(ranges));
else
    caseIndex = 1:numel(scene.scenes);
    validateattributes(cfg.target.range0M, {'numeric'}, {'scalar','real','finite','positive'});
    validateattributes(cfg.target.velocityMps, {'numeric'}, {'scalar','real','finite'});
    validateattributes(cfg.target.accelerationMps2, {'numeric'}, {'scalar','real','finite'});
    ranges = repmat(cfg.target.range0M, size(caseIndex));
    speeds = repmat(cfg.target.velocityMps, size(caseIndex));
    accelerations = repmat(cfg.target.accelerationMps2, size(caseIndex));
end
isRcs = ismember(lower(string(cfg.target.preset)), ["rcs", "rcs_cone"]);
if isRcs
    rcsOpts = cfg.target.rcsOverrides;
    source = [];
    if isfield(rcsOpts, 'dataset') && ~isempty(rcsOpts.dataset)
        source = rcsOpts.dataset;
    elseif isfield(rcsOpts, 'workbookPath')
        source = rcsOpts.workbookPath;
    end
    rcsOpts.dataset = rcs_load_dataset(source);
    if ~isfield(rcsOpts, 'initialAttitudeYprRad')
        rcsOpts.initialAttitudeYprRad = cfg.target.attitude0YprRad;
    end
    geometry = rcsOpts.dataset.geometry;
    if all(isfield(geometry, {'lengthM','noseRadiusM'}))
        leverM = geometry.lengthM - geometry.noseRadiusM;
        if abs(leverM - cfg.identification.tipLeverM) <= eps(leverM)
            scene.rcsTipLeverM = leverM;
        end
    end
end
for i = 1:numel(caseIndex)
    q = scene.scenes(caseIndex(i));
    motion = struct('type', 'accelerated', 'p0_I', [ranges(i) 0 0], ...
        'v0_I', [speeds(i) 0 0], 'a0_I', [accelerations(i) 0 0], ...
        'attitude0YprRad', cfg.target.attitude0YprRad);
    if isRcs
        base = rcs_build_target(motion, rcsOpts);
        % 工厂会把内存表规范化为匿名数据，保留首次加载的工作簿来源。
        base.metadata.rcs.dataset = rcsOpts.dataset;
    else
        spec = scene.targetSpec;
        if scene.task == "resolution_2d" && strcmp(q.tag, 'ideal')
            spec.alpha0 = [1; 0; 0; 0];
        end
        targetOverrides = struct('spec', spec, 'initialAttitudeYprRad', motion.attitude0YprRad);
        base = scatterermodel.createTarget(cfg.target.preset, motion, struct('Overrides', targetOverrides));
    end
    work = struct('startTimeSec', w.startTimeSec, 'bodyRotationMode', q.mode, ...
        'spinFrequencyHz', 1, 'precessionFrequencyHz', q.fp, ...
        'precessionHalfAngleDeg', q.alpha, 'swingFrequencyHz', q.fw, ...
        'swingAngleMinDeg', -q.A, 'swingAngleMaxDeg', q.A);
    if isfield(q, 'fs'), work.spinFrequencyHz = q.fs; end
    [scene.targets(i), scene.applied(i)] = isar_apply_micro_motion(base, work);
end
end
