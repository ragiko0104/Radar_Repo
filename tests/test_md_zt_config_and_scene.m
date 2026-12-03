function test_md_zt_config_and_scene()
%TEST_MD_ZT_CONFIG_AND_SCENE 验证任务预设、场景复用和测量先验的来源检查。
%
% 功能说明：
%   核对七种预设、局部覆盖后的波形与雷达参数，以及三种 CA 场景的物理输入。
% 输入参数：
%   无。
% 输出参数：
%   无。通过时打印 PASS，失败时抛出异常。

root = fileparts(fileparts(mfilename('fullpath')));
oldPath = path;
restorePath = onCleanup(@() path(oldPath));
run(fullfile(root, 'startup_project.m'));

for task = ["ca_chain","ten_targets","resolution_2d","tip_retest", ...
        "tip_identify","spin_identify","dt_md"]
    cfg = md_zt_default_config(task);
    assert(cfg.switches.task == task);
    check_frequencies(cfg);
end

base = md_zt_default_config("ca_chain");
patch = struct('waveform', struct('fH', 16e9, 'Tr', 80e-6), ...
    'measurement', struct('recordMode', "EXACT"));
cfg = md_zt_default_config(base, patch);
assert(cfg.waveform.fH == 16e9 && cfg.waveform.Tr == 80e-6);
assert(cfg.waveform.fL == base.waveform.fL && cfg.measurement.recordMode == "exact");
assert(cfg.measurement.rangeSigmaM == base.measurement.rangeSigmaM);
assert(isequal(cfg.target, base.target) && isequal(cfg.ca, base.ca));
check_frequencies(cfg);

expect_error(@() md_zt_default_config("unknown"), 'MD_ZT:UnknownTask');
for upperHz = [base.waveform.fL, base.waveform.fL - 1]
    invalid = struct('waveform', struct('fH', upperHz));
    expect_error(@() md_zt_default_config(base, invalid), 'MD_ZT:FrequencyBand');
end
expect_error(@() md_zt_default_config(base, struct('measurement', ...
    struct('rangeModel', "invalid"))), 'ISAR:Chain:RangeModel');
expect_error(@() md_zt_default_config(base, struct('measurement', ...
    struct('recordMode', "invalid"))), 'ISAR:Chain:RecordMode');

chain = md_zt_build_scene(cfg);
assert(chain.task == "ca_chain" && numel(chain.targets) == 4);
assert(isequal(chain.scenes, cfg.ca.scenes) && chain.recordOpts.Mode == "exact");
assert(isequal(chain.tFrames, (0:cfg.ca.frameStepSec:cfg.ca.durationSec).'));
assert(numel(chain.tLocal) == cfg.waveform.Na && numel(chain.fd) == cfg.waveform.Na * cfg.ca.nPad);
assert(isequal(chain.sensor, cfg.radar) && isequaln(md_zt_build_scene(chain), chain));

ten = md_zt_build_scene("ten_targets");
golden = jsondecode(fileread(fullfile(root, 'config', 'golden_10targets_config.json')));
assert(isequal(ten.golden.targetId, 0:9) && numel(ten.targets) == 10);
assert(isequal(ten.golden.beatOffsetHz(:), golden.frequency_bias_hz(:)));
for k = 1:numel(ten.targets)
    motion = ten.targets(k).payload.motion;
    assert(isequal(motion.positionFcn(0), [golden.range_m(k) 0 0]));
    assert(isequal(motion.velocityFcn(0), [golden.radial_velocity_mps(k) 0 0]));
    assert(isequal(motion.accelerationFcn(0), [golden.radial_acceleration_mps2(k) 0 0]));
end
assert(isequaln(md_zt_build_scene(ten), ten));

resolution = md_zt_build_scene("resolution_2d");
assert(isequal(string({resolution.scenes.tag}), ["ideal","precession","prec_nutation"]));
ideal = md_zt_build_scene(resolution, struct('ca', struct('idealOnly', true)));
assert(isscalar(ideal.targets) && string(ideal.scenes.tag) == "ideal");
assert(isequal(ideal.targets.payload.alpha0(:), [1; 0; 0; 0]));
assert(isequaln(md_zt_build_scene(ideal), ideal));

rec = isar_cone_measurement_record([0; 0.1; 0.2], [20; 20.1; 20.2], ...
    ones(3,1), struct('Mode', "exact"));
prior = isar_cone_processing_prior(rec, 1, 0, cfg.ca.beatOffsetHz, chain.waveform);
frame = @(echo, phase) md_ca_synthesize_frame(chain.targets(1), chain.sensor, ...
    chain.waveform, echo, phase, chain.tLocal, chain.frameOpts);
for field = ["range","velocity","acceleration"]
    forged = prior;
    forged.sources.(field) = 'scene-truth';
    expect_error(@() frame(forged, prior), 'MD_ZT:RecordPrior');
    expect_error(@() frame(prior, forged), 'MD_ZT:RecordPrior');
end
fprintf('PASS test_md_zt_config_and_scene\n');
end

function check_frequencies(cfg)
w = cfg.waveform;
assert(w.fc == (w.fL + w.fH) / 2 && w.lambda == w.propagationSpeed / w.fc);
assert(w.kr == (w.fH - w.fL) / w.Tr);
assert(cfg.radar.carrierFrequencyHz == w.fc && cfg.radar.wavelengthM == w.lambda);
end

function expect_error(action, expectedId)
try
    action();
catch err
    if ~strcmp(err.identifier, expectedId), rethrow(err); end
    return
end
error('MD_ZT:TestExpectedError', '预期的错误 %s 未触发。', expectedId);
end
