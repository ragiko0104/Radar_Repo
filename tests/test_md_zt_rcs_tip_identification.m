function test_md_zt_rcs_tip_identification()
%TEST_MD_ZT_RCS_TIP_IDENTIFICATION 验证共享钝头锥体电磁回波的轨迹和盲识别。
%
% 功能说明：
%   以实验室低速平动、真实 FEKO 表及 TIME_SCALE 回波，检查视角、全场峰值、
%   隔离通道标记、物理真值以及两种微动模式的识别误差。
% 输入参数：
%   无。
% 输出参数：
%   无。通过时打印相关系数及估计结果，失败时抛出断言。

root = fileparts(fileparts(mfilename('fullpath')));
oldPath = path;
restorePath = onCleanup(@() path(oldPath));
run(fullfile(root,'startup_project.m'));
target = struct('preset',"rcs",'range0M',1200,'velocityMps',20,'accelerationMps2',2);
patch = struct('target',target);
cfg = md_zt_default_config("ca_chain",struct('target',struct('preset',"rcs")));
assert(cfg.waveform.fL == 12e9 && cfg.waveform.fH == 18e9);
assert(cfg.identification.tipLeverM == 0.874 && cfg.identification.lambdaM == 0.02);
assert(cfg.identification.dwellSec == cfg.waveform.Na * cfg.waveform.Ta);
% 用 CA 默认多普勒栅格检验同频大幅摆动，轨迹由解析模型直接生成。
slowTimeSec = (0:cfg.ca.frameStepSec:2).';
extractedTipPeakHz = isar_tip_motion_doppler(slowTimeSec,[1 5 3 1 0 0],cfg.identification);
binHz = 1 / (cfg.ca.nPad * cfg.identification.dwellSec);
sameRate = md_identify_tip_mode_batch(table(slowTimeSec,extractedTipPeakHz), ...
    struct('Cfg',cfg.identification,'DopplerBinHz',binHz));
assert(sameRate.model == "H3" && ~sameRate.ladder.unresolvedSwing);
for task = ["ca_chain","ten_targets","resolution_2d"]
    base = md_zt_default_config(task);
    switched = md_zt_default_config(base,patch);
    assert(isequaln(switched,md_zt_default_config(task,patch)));
    scene = md_zt_build_scene(switched);
    assert(abs(scene.rcsTipLeverM - 0.874) < eps);
    for k = 1:numel(scene.targets)
        obj = scene.targets(k);
        assert(obj.metadata.rcs.enabled && obj.metadata.rcs.intraPulseModel == "TIME_SCALE");
        assert(strcmpi(obj.metadata.rcs.dataset.sourcePath, ...
            fullfile(matlab_research_lib_root,'docs','rcs_data','RCS_data.xlsx')));
        [~,kin] = rcs_eval_aspect_gain(obj,scene.sensor,(0:0.05:1).');
        assert(all(kin.phiDeg >= 35-1e-10 & kin.phiDeg <= 55+1e-10));
    end
end

% 两个工况使用短脉宽以缩短逐发 50 GSa/s 仿真，距离向窗长和 FFT 同比例缩放。
waveform = struct('Na',8,'nativeWorkers',1,'Tr',12.5e-6,'postprocess', ...
    struct('timeWindowSamples',2500,'rangeFftPoints',4096,'timeMarginSamples',16));
scenes = struct('tag',{'bench_prec','bench_swing'},'mode',{"coneSpin","coneSwingSpin"}, ...
    'fp',{2,2},'alpha',{6,5},'fw',{0,1},'A',{0,3});
patch.target.preset = "RCS_CONE";
patch.waveform = waveform;
patch.ca = struct('scenes',scenes,'durationSec',1.5,'frameStepSec',0.1,'nPad',16);
patch.measurement = struct('recordMode',"exact",'rangeModel',"tip");
bench = md_zt_default_config("ca_chain",patch);
assert(isequal(bench.ca.scenes,scenes) && bench.identification.dwellSec == 0.008);
custom = patch;
custom.waveform.fL = 12.5e9;
custom.identification = struct('lambdaM',0.025,'dwellSec',0.012,'tipLeverM',0.8);
different = md_zt_default_config(md_zt_default_config("ca_chain"),custom);
assert(different.waveform.fL == 12.5e9 && different.identification.lambdaM == 0.025);
assert(different.identification.dwellSec == 0.012 && different.identification.tipLeverM == 0.8);
assert(isequaln(different,md_zt_default_config(different)));
resampled = md_zt_default_config(bench,struct('waveform',struct('fL',13e9,'Na',12)));
assert(resampled.identification.lambdaM == resampled.waveform.lambda);
assert(resampled.identification.dwellSec == 0.012);

[chain,chainScene] = md_ca_run_chain(bench);
assert(~chain.hasIsolatedTipChannel && all(chain.tipRatios == 0,'all'));
T = chain.table;
disp(T(:,{'scene','mode','fp','alpha','A','fw'}));
assert(isequal(string(T.mode),["precession";"precession+swing"]));
assert(all(abs(T.fp - [scenes.fp].') < 0.05) && all(abs(T.alpha - [scenes.alpha].') < 0.8));
assert(all(abs(T.A - [scenes.A].') < 0.8) && abs(T.fw(2) - scenes(2).fw) < 0.1);
for k = 1:numel(scenes)
    t = chainScene.tFrames;
    [~,kin] = rcs_eval_aspect_gain(chainScene.targets(k),chainScene.sensor,t);
    r = target.range0M + target.velocityMps*t + 0.5*target.accelerationMps2*t.^2 ...
        - 0.874*cosd(kin.phiDeg);
    coef = polyfit(t,r,2);
    assert(abs(T.aHat(k)-2*coef(1)) < 1e-9);
end

cases = table("bench_prec",1,"coneSpin",1,2,6,0,0,'VariableNames', ...
    {'caseId','family','mode','spinFrequencyHz','precessionFrequencyHz', ...
    'precessionHalfAngleDeg','swingAmplitudeDeg','swingFrequencyHz'});
options = struct('Cases',cases,'DurationSec',1.2,'FrameIndices',1:13, ...
    'WaveformOverrides',waveform,'TargetRange0M',1200,'TargetVelocityMps',20, ...
    'TargetAccelerationMps2',2);
target.rcsOverrides = struct('intraPulseModel',"TIME_SCALE");
direct = options;
direct.TargetPreset = target.preset;
direct.RcsOverrides = target.rcsOverrides;
trackRes = md_track_extract_tip(direct);
X = trackRes.tracks;
assert(~trackRes.hasIsolatedChannels && height(X) == 13 && all(isfinite(X.extractedTipPeakHz)));
assert(all(isnan(X.isolatedTipPeakHz)) && all(isnan(X.tailInducedPeakDifferenceHz)));
assert(all(isnan(X.tailLeakageRelativeTipDb)) && ~any(X.tipMainPeakInGate));
assert(all(trackRes.sceneResults{1}.isolatedTipGatePower == 0,'all'));
assert(isnan(trackRes.summary.minimumTipTailRangeSeparationM));
assert(all(X.tipGateRelativePriorCentreM >= -0.85 & X.tipGateRelativePriorCentreM <= -0.36));
assert(all(trackRes.truth.tipRelativeCentreRangeM > -0.76 & trackRes.truth.tipRelativeCentreRangeM < -0.50));
C = corrcoef(X.extractedTipPeakHz,X.physicalTipMidpointHz);
fprintf('RCS track correlation %.6f\n',C(1,2));
assert(C(1,2) > 0.99);
id = md_identify_tip_mode_batch(trackRes);
assert(id.configuration.tipLeverM == 0.874 && id.configuration.lambdaM == 0.02);
assert(id.configuration.dwellSec == 0.008 && id.table.modeCorrect);
assert(abs(id.table.errFpHz) < 0.05 && abs(id.table.errAlphaDeg) < 0.8);
viaRun = md_zt_run("tip_identify",struct('trackResult',trackRes));
assert(isequaln(viaRun.configuration,id.configuration) && isequaln(viaRun.table,id.table));
explicitCfg = trackRes.identificationCfg;
explicitCfg.tipLeverM = 0.8;
overrideId = md_zt_run("tip_identify",struct('trackResult',trackRes,'Cfg',explicitCfg));
assert(overrideId.configuration.tipLeverM == explicitCfg.tipLeverM);
% 复用刚算的检查点验证统一入口的预设和电磁选项透传。
one = trackRes.sceneResults{1};
options.CheckpointLoader = @(~) one;
[replayed,used] = md_zt_run("tip_retest",struct('target',target,'trackOptions',options));
assert(used.cfg.trackOptions.TargetPreset == "rcs" && isequaln(replayed.tracks,X));
assert(isequal(used.cfg.trackOptions.RcsOverrides,target.rcsOverrides));
% 包装器从临时目录读取同一检查点，沿用生成它时的波形和并行度。
outDir = tempname;
mkdir(outDir);
cleanDir = onCleanup(@() rmdir(outDir,'s'));
save(fullfile(outDir,one.scene.caseId+"_tip_result.mat"),'one');
direct.OutputDirectory = outDir;
direct.NativeWorkers = waveform.nativeWorkers;
direct.GenerateFigures = false;
wrapped = run_isar_tip_slowtime_tracks(direct);
assert(isequaln(wrapped.tracks,X) && isequaln(wrapped.identificationCfg,trackRes.identificationCfg) ...
    && ~wrapped.hasIsolatedChannels);
fprintf('PASS test_md_zt_rcs_tip_identification (fp %.5f Hz, alpha %.4f deg)\n', ...
    id.table.estFpHz,id.table.estAlphaDeg);
end
