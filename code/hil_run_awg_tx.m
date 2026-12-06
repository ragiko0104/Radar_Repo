%% M8195A 发射入口。运行前可在工作区覆盖以下配置
if isempty(which('hil_default_config'))
    run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end
if ~exist('hilCfg','var'), hilCfg = hil_default_config(); end
% hilCfg.tx.waveformType = "composite_rf";  % 或 composite_200m 及四种单链
% hilCfg.tx.frameEpochsSec = [0 1.9];      % 绝对历元，播放时连续拼接
% hilCfg.simCfg.targets.targetIndices = 1; % [1 2] 选择两个目标，[] 选择全部
% hilCfg.awg.markerMode = "ch3_ch4";       % ch3 帧同步，ch3_ch4 加 PRI 同步，none 仅模拟量
% hilCfg.awg.ipAddress = "169.254.213.173";
% hilCfg.awg.useMock = true;              % 实验室实机为 false
if ~exist('keepGoldenRef','var'), keepGoldenRef = false; end
if ~exist('priorMotion','var'), priorMotion = []; end % 可选 ISAR 先验，[] 使用场景真值

%% 规划、生成、流式上传；局部作用域确保异常及正常返回均关闭本次 VISA 会话
scene = rv_isar_build_scene(hilCfg.simCfg);
[txStreamPlan,awgUploadInfo,goldenRef] = upload_frame(scene,hilCfg,priorMotion,keepGoldenRef);

function [plan,info,golden] = upload_frame(scene,cfg,prior,keepGolden)
golden = [];
kind = string(cfg.tx.waveformType);
switch kind
    case "isar_rf"
        stream = hil_stream_isar_rf(scene,cfg,struct('priorMotion',prior));
    case "rv_rf"
        stream = hil_stream_rv_rf(scene,cfg);
    case "composite_rf"
        stream = hil_stream_composite_rf(scene,cfg,struct('priorMotion',prior));
    case {"rv_bb_200m","isar_if_200m","composite_200m"}
        chain = extractBefore(kind,"_");
        opts = struct('which',chain,'priorMotion',prior,'applySharedLo',true,'includeStream',true);
        sig = hil_generate_200m_signals(scene,cfg,opts);
        stream = sig.(chain).stream;
        if keepGolden
            if chain == "composite"
                golden = sig.composite.frames;
            else
                golden = sig.(chain).(chain+"Result");
            end
        end
        clear sig
    otherwise
        error('hil:WaveformType','不支持的波形 %s。',kind);
end
plan = stream.plan;
if strlength(plan.awgMemoryWarning) > 0, warning('hil:AwgMemory', '%s',plan.awgMemoryWarning); end
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
info = hil_awg_stream_upload(conn,stream,cfg);
if cfg.awg.useMock, info.mockSnapshot = conn.snapshot(); end
end
