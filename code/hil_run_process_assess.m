%% 实采处理配置。开关可在运行前独立设置
if isempty(which('hil_process_rv_capture'))
    run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end
if ~exist('hilCfg','var'), hilCfg = hil_default_config(); end
if ~exist('scene','var'), scene = rv_isar_build_scene(hilCfg.simCfg); end
if ~exist('doAssess','var'), doAssess = true; end
if ~exist('doPlot','var'), doPlot = false; end
if ~exist('enableSave','var'), enableSave = false; end
if ~exist('figVisible','var'), figVisible = 'off'; end
if ~exist('saveDir','var')
    saveDir = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results','hil');
end
if ~exist('useTimeOrigin','var'), useTimeOrigin = false; end
if ~exist('priorMotion','var'), priorMotion = []; end
% rxChain = "isar";  % 可覆盖波形推断。历史记录使用采集时的 hilCfg、scene 和先验
% captureMatPath = "D:/data/record.mat"; % 非空路径优先于工作区 dsoCapture
if exist('captureMatPath','var') && ~isempty(captureMatPath) && strlength(string(captureMatPath)) > 0
    dsoCapture = load_frame(captureMatPath);
elseif ~exist('dsoCapture','var')
    error('hil:MissingCapture','请先运行 hil_run_dso_rx 或设置 captureMatPath。');
end
%% 后端计算。result、scene 可直接用于原评估与绘图总入口
rxOptions = struct('useTimeOrigin',useTimeOrigin);
chain = extractBefore(string(hilCfg.tx.waveformType),"_");
if chain == "composite"
    mode = string(hilCfg.rx.compositeSliceMode);
    if exist('rxChain','var') && ~isempty(rxChain)
        mode = string(rxChain);
        if ismember(mode,["rv","isar"]), mode = mode+"_only"; end
    end
    mustBeTextScalar(mode);
    mustBeMember(mode,["both","rv_only","isar_only","auto"]);
    rxOptions.compositeSliceMode = mode;
    rxOptions.captureStartsAtFrame = false;
    if exist('captureStartsAtFrame','var'), rxOptions.captureStartsAtFrame = captureStartsAtFrame; end
    rate = dsoCapture.sampleRateHz;
    if rate >= 40e9-16*eps(40e9)
        result = hil_process_rf_direct_capture(dsoCapture,scene,priorMotion,hilCfg,rxOptions);
    elseif any(abs(rate-[200e6,1e9]) <= 16*eps([200e6,1e9]))
        result = process_baseband_frame(dsoCapture,scene,priorMotion,hilCfg,rxOptions);
    else
        error('hil:CaptureRate','不支持的复合采集采样率 %.12g Hz。',rate);
    end
else
    if exist('rxChain','var') && ~isempty(rxChain), chain = string(rxChain); end
    mustBeTextScalar(chain);
    mustBeMember(chain,["rv","isar"]);
    result = struct('runMode',chain,'ranRV',chain=="rv",'ranISAR',chain=="isar", ...
        'priorSource',"truth",'priorMotion',struct('rangeM',scene.truth.R0(:), ...
        'velocityMps',scene.truth.v_radial0(:)),'rv',struct(),'isar',struct());
    if result.ranRV
        result.rv = hil_process_rv_capture(dsoCapture,scene,hilCfg,rxOptions);
        result.priorSource = "rvMeasurement";
        result.priorMotion.rangeM = result.rv.measurement.calibratedRangeM(1,:).';
        result.priorMotion.velocityMps = result.rv.measurement.calibratedVelocityMps(1,:).';
        scene.cfgRV = result.rv.cfg;
    else
        result.isar = hil_process_isar_capture(dsoCapture,scene,priorMotion,hilCfg,rxOptions);
        result.priorSource = result.isar.scene.priorSource;
        result.priorMotion.rangeM = result.isar.scene.priorRangeM;
        result.priorMotion.velocityMps = result.isar.scene.priorVelocityMps;
    end
end

%% 评估表与图。原算子通过 save_output_artifact 按 enableSave 导出 CSV 和 PNG
hilSaveOpts = struct('enable',enableSave,'dir',saveDir);
hilTables = struct();
if doAssess
    assessOptions = struct('printSummary',true);
    if result.ranRV
        [~,hilTables.rv] = assess_rv_measurement(result.rv,assessOptions,hilSaveOpts);
    end
    if result.ranISAR
        [~,hilTables.dispersion] = assess_isar_dispersion(result.isar,assessOptions,hilSaveOpts);
        [~,hilTables.rcmc] = assess_isar_rcmc(result.isar,assessOptions,hilSaveOpts);
        [~,hilTables.image] = assess_isar_image(result.isar,assessOptions,hilSaveOpts);
        assessOptions.expectedPeakCount = cellfun(@(s) size(s.rangeM,1),result.isar.scattererState);
        [~,hilTables.scatterers] = assess_isar_scatterers(result.isar,assessOptions,hilSaveOpts);
        hilTables.summary = join(join(join(hilTables.dispersion,hilTables.rcmc,'Keys','Target'), ...
            hilTables.image,'Keys','Target'),hilTables.scatterers,'Keys','Target');
        save_output_artifact(hilTables.summary,"table",hilSaveOpts,'assess_isar_summary');
    end
end
hilFigures = gobjects(0);
if doPlot
    plotOptions = struct('visible',figVisible,'c',scene.constants.c);
    if result.ranRV
        hilFigures(1) = plot_rv_time_frequency(result.rv,plotOptions,hilSaveOpts);
        hilFigures(2) = plot_rv_pulse_compression(result.rv,plotOptions,hilSaveOpts);
    end
    if result.ranISAR
        hilFigures(end+1) = plot_isar_hrrp_matrix(result.isar,plotOptions,hilSaveOpts);
        hilFigures(end+1) = plot_isar_images(result.isar,plotOptions,hilSaveOpts);
    end
    if strcmpi(figVisible,'off')
        close(hilFigures);
        hilFigures = gobjects(0);
    end
end

function result = process_baseband_frame(capture,scene,prior,cfg,opts)
mode = opts.compositeSliceMode;
if mode == "auto"
    error('hil:AmbiguousSlice','请按分机箱接线指定 rv_only、isar_only 或 both。');
end
[plan,source] = hil_plan_waveforms(scene,cfg);
idx = cfg.rx.frameIndex;
validateattributes(idx,{'numeric'},{'scalar','integer','positive','<=',height(plan.frames)});
validateattributes(opts.captureStartsAtFrame,{'logical','numeric'},{'scalar','binary'});
epoch = plan.frames.epochSec(idx);
offset = plan.rvDurationSec + cfg.tx.rvIsarGapSec;
start = plan.frames.offsetSamples(idx)/plan.fsAwgHz;
if opts.captureStartsAtFrame || numel(capture.voltageV)/capture.sampleRateHz < 1.5*(offset+plan.isarDurationSec)
    start = 0;
end
rvScene = source.atEpoch("rv",epoch);
isarScene = source.atEpoch("isar",epoch+offset);
result = struct('runMode',erase(mode,"_only"),'ranRV',mode~="isar_only",'ranISAR',mode~="rv_only", ...
    'priorSource',"truth",'priorMotion',[],'rv',struct(),'isar',struct(), ...
    'frameIndex',idx,'frameEpochSec',epoch,'frameStartSec',start,'sliceMode',mode, ...
    'sceneRv',rvScene,'sceneIsar',isarScene);
if result.ranRV
    opts.segmentOffsetSec = start;
    result.rv = hil_process_rv_capture(capture,rvScene,cfg,opts);
    m = result.rv.measurement;
    result.priorMotion = struct('rangeM',m.calibratedRangeM(1,:).', ...
        'velocityMps',m.calibratedVelocityMps(1,:).');
    result.priorSource = "rvMeasurement";
end
if result.ranISAR
    opts.segmentOffsetSec = start+offset;
    if ~isempty(prior)
        validateattributes(prior,{'struct'},{'scalar'});
        result.priorSource = "supplied";
    elseif result.ranRV && cfg.rx.useRvPriorForIsar && m.matchedCount(1) == numel(isarScene.targets) ...
            && all(isfinite([result.priorMotion.rangeM;result.priorMotion.velocityMps]))
        prior = result.priorMotion;
        prior.rangeM = prior.rangeM + offset*prior.velocityMps;
    else
        result.priorSource = "truth";
    end
    isar = hil_process_isar_capture(capture,isarScene,prior,cfg,opts);
    isar.cfg.bodyRotationMode = scene.cfgISAR.bodyRotationMode;
    isar.cfg.omegaBody_B = scene.cfgISAR.omegaBody_B;
    isar.scene.cfg = isar.cfg;
    isar.targetsISAR = source.targets;
    isar.scene.targetsISAR = source.targets;
    isar.motion = source.motion;
    isar.scene.microMotion = source.motion;
    isar.post.microMotion = source.motion;
    result.isar = isar;
    result.priorMotion = struct('rangeM',isar.scene.priorRangeM,'velocityMps',isar.scene.priorVelocityMps);
end
end

function capture = load_frame(path)
names = who('-file',path);
if ismember('capture',names)
    data = load(path,'capture');
    capture = data.capture;
elseif ismember('dsoCapture',names)
    data = load(path,'dsoCapture');
    capture = data.dsoCapture;
else
    error('hil:CaptureMatVariable','采集文件中缺少 capture 或 dsoCapture。');
end
end
