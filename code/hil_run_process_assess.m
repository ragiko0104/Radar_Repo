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
chain = extractBefore(string(hilCfg.tx.waveformType),"_");
if exist('rxChain','var') && ~isempty(rxChain), chain = string(rxChain); end
mustBeTextScalar(chain);
mustBeMember(chain,["rv","isar"]);

%% 后端计算。result、scene 可直接用于原评估与绘图总入口
result = struct('runMode',chain,'ranRV',chain=="rv",'ranISAR',chain=="isar", ...
    'priorSource',"truth",'priorMotion',struct('rangeM',scene.truth.R0(:), ...
    'velocityMps',scene.truth.v_radial0(:)),'rv',struct(),'isar',struct());
rxOptions = struct('useTimeOrigin',useTimeOrigin);
if result.ranRV
    result.rv = hil_process_rv_capture(dsoCapture,scene,hilCfg,rxOptions);
    result.priorSource = "rvMeasurement";
    % 首脉冲定义先验历元；多个 PRI 时仍为每目标一个初始距速值。
    result.priorMotion.rangeM = result.rv.measurement.calibratedRangeM(1,:).';
    result.priorMotion.velocityMps = result.rv.measurement.calibratedVelocityMps(1,:).';
    scene.cfgRV = result.rv.cfg;
else
    result.isar = hil_process_isar_capture(dsoCapture,scene,priorMotion,hilCfg,rxOptions);
    result.priorSource = result.isar.scene.priorSource;
    result.priorMotion.rangeM = result.isar.scene.priorRangeM;
    result.priorMotion.velocityMps = result.isar.scene.priorVelocityMps;
end

%% 评估表与图。原算子通过 save_output_artifact 按 enableSave 导出 CSV 和 PNG
hilSaveOpts = struct('enable',enableSave,'dir',saveDir);
hilTables = struct();
if doAssess
    assessOptions = struct('printSummary',true);
    if result.ranRV
        [~,hilTables.rv] = assess_rv_measurement(result.rv,assessOptions,hilSaveOpts);
    else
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
    else
        hilFigures(1) = plot_isar_hrrp_matrix(result.isar,plotOptions,hilSaveOpts);
        hilFigures(2) = plot_isar_images(result.isar,plotOptions,hilSaveOpts);
    end
    if strcmpi(figVisible,'off')
        close(hilFigures);
        hilFigures = gobjects(0);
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
