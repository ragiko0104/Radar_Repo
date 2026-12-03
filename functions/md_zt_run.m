function [result, scene] = md_zt_run(mdCfgOrTask, options)
%MD_ZT_RUN 按任务预设、配置或已构建场景运行 MD_ZT 计算。
%
% 功能说明：
%   构建或复用场景，调用对应计算核。CA 和锥尖提取仅复用已有进程池，
%   没有进程池时串行计算。锥尖提取支持读取检查点，保存与绘图回调由实验脚本管理。
% 输入参数：
%   mdCfgOrTask - 可选，标量任务名（默认 "ca_chain"）、1×1 配置或场景 struct。
%   options     - 可选，1×1 struct，优先于配置中的同名字段。
%     ca_chain、ten_targets、resolution_2d 使用配置覆盖，如 waveform、ca。
%     tip_retest 使用 trackOptions，默认采用 md_track_extract_tip 的参数。
%     tip_identify 使用 trackResult 或 ResultDirectory，支持识别核的筛选和拟合参数。
%     spin_identify 使用 multiPointResult、TrackFile 或合成工况表 Cases。
%     dt_md 使用 dtMd 子结构，也可直接传旧版 DT_MD_options。
% 输出参数：
%   result - 1×1 struct，含实际任务名 task 及对应计算核的所有输出字段。
%   scene  - 1×1 struct，本次运行的场景与配置，格式同 md_zt_build_scene。

if nargin < 1 || isempty(mdCfgOrTask), mdCfgOrTask = "ca_chain"; end
if nargin < 2 || isempty(options), options = struct(); end
validateattributes(options, {'struct'}, {'scalar'});
if ~isstruct(mdCfgOrTask)
    mdCfgOrTask = md_zt_default_config(mdCfgOrTask);
end
validateattributes(mdCfgOrTask, {'struct'}, {'scalar'});
if isfield(mdCfgOrTask, 'cfg'), base = mdCfgOrTask.cfg; else, base = mdCfgOrTask; end
if isfield(base,'switches') && isfield(base.switches,'task') && ...
        strcmpi(base.switches.task,'dt_md') && ~isempty(fieldnames(options)) && ~isfield(options,'dtMd')
    options = struct('dtMd', options);
end
scene = md_zt_build_scene(mdCfgOrTask, options);
cfg = scene.cfg;
task = scene.task;
if ismember(task, ["ca_chain","ten_targets","resolution_2d"])
    scene.waveform.nativeWorkers = local_workers(scene.waveform.nativeWorkers);
    scene.cfg.waveform.nativeWorkers = scene.waveform.nativeWorkers;
end
switch task
    case "ca_chain"
        result = md_ca_run_chain(scene);
    case "ten_targets"
        result = md_ca_run_ten_targets(scene);
    case "resolution_2d"
        result = md_ca_measure_2d_resolution(scene);
    case "tip_retest"
        trackOpts = local_option(cfg, 'trackOptions', struct());
        validateattributes(trackOpts, {'struct'}, {'scalar'});
        if ismember(lower(string(cfg.target.preset)), ["rcs","rcs_cone"]) && ~isfield(trackOpts,'TargetPreset')
            trackOpts.TargetPreset = cfg.target.preset;
            if ~isfield(trackOpts,'RcsOverrides') && ~isempty(fieldnames(cfg.target.rcsOverrides))
                trackOpts.RcsOverrides = cfg.target.rcsOverrides;
            end
        end
        for hook = ["CheckpointSaver","CaseCompletedFcn"]
            assert(isempty(local_option(trackOpts,hook,[])), 'MD_ZT:TrackCallback', ...
                '实验回调 %s 请传给 md_track_extract_tip；统一入口仅执行计算。', hook);
        end
        waveform = local_option(trackOpts,'WaveformOverrides',struct());
        trackOpts.NativeWorkers = local_workers(local_option(trackOpts,'NativeWorkers', ...
            local_option(waveform,'nativeWorkers',1)));
        scene.cfg.trackOptions = trackOpts;
        result = md_track_extract_tip(trackOpts);
    case "tip_identify"
        trackResult = local_option(cfg,'trackResult',[]);
        if isfield(cfg,'Cfg') || ~isstruct(trackResult) || ~isfield(trackResult,'identificationCfg')
            cfg.Cfg = local_option(cfg, 'Cfg', cfg.identification);
        end
        result = md_identify_tip_mode_batch(trackResult, cfg);
    case "spin_identify"
        result = md_identify_spin_batch(local_option(cfg,'multiPointResult',[]), cfg);
    case "dt_md"
        result = dt_md_run(cfg);
    otherwise
        error('MD_ZT:UnknownTask', '未知的 MD_ZT 任务 %s。', task);
end
result.task = task;
end

function workers = local_workers(workers)
if workers > 1
    pool = [];
    if ~isempty(which('gcp')), pool = gcp('nocreate'); end
    if isempty(pool) || isa(pool,'parallel.ThreadPool'), workers = 1; end
end
end

function value = local_option(options, key, fallback)
value = fallback;
if isfield(options,key) && ~isempty(options.(key)), value = options.(key); end
end
