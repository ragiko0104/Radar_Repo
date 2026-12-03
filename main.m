%% main - MD_ZT 纯计算总入口
% 初次运行时在下方选择 mdCfg.switches.task，再按需覆盖该任务的参数。
% 也可以先在工作区用 md_zt_default_config("任务名", overrides) 准备 mdCfg，
% 然后运行 main。切换预设时重新构建 mdCfg，以载入对应的默认工况。
% 用 mdCfg = md_zt_default_config(mdCfg, struct('target',struct('preset',"rcs"))) 切换到 RCS 电磁回波。
% 计算后工作区保留 result 与 scene，可分别运行
%   run('code/assess_md_zt_results.m')   % 评估与表格导出
%   run('code/plot_md_zt_results.m')     % 绘图与图形导出

run(fullfile(fileparts(mfilename('fullpath')), 'startup_project.m'));
if ~exist('mdCfg','var') || isempty(mdCfg)
    mdCfg = struct();
    mdCfg.switches.task = "ca_chain";
    % 可选 ca_chain、ten_targets、resolution_2d、tip_retest、tip_identify、
    % spin_identify、dt_md。预设参数集中在 config/md_zt_default_config.m。
    mdCfg = md_zt_default_config(mdCfg.switches.task);
    switch mdCfg.switches.task
        case "ca_chain"
            % 快速示例：第一个工况，11 帧。完整预设有 4 个工况，每个 51 帧。
            mdCfg.ca.scenes = mdCfg.ca.scenes(1);
            mdCfg.ca.durationSec = 1;
            mdCfg.waveform.nativeWorkers = 1;
        case "dt_md"
            mdCfg.dtMd.MotionModes = "spin";
            mdCfg.dtMd.RunProfile = "smoke";
        case "resolution_2d"
            mdCfg.ca.idealOnly = true;
            mdCfg.ca.durationSec = 0.2;
        case "ten_targets"
            mdCfg.ca.durationSec = 0.2;
        case "tip_retest"
            mdCfg.trackOptions = struct('DurationSec',1,'NativeWorkers',1);
        case "tip_identify"
            % mdCfg.trackResult = tracksFromRetest;  % 或设置 mdCfg.ResultDirectory
        case "spin_identify"
            % 默认使用合成工况，可设置 mdCfg.Cases、TrackFile 或 multiPointResult。
    end
end
[result, scene] = md_zt_run(mdCfg);
