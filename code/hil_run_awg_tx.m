%% M8195A 发射入口。运行前可在工作区覆盖以下配置
if isempty(which('hil_default_config'))
    run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end
if ~exist('hilCfg','var'), hilCfg = hil_default_config(); end
% hilCfg.tx.waveformType = "rv_bb_200m";  % rv_rf / isar_rf / rv_bb_200m / isar_if_200m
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
    case {"rv_bb_200m","isar_if_200m"}
        chain = extractBefore(kind,"_");
        if chain == "isar" && cfg.rx.loMode == "shared_lo"
            % Phase 1 按逐目标频偏生成本振。令它们的起始时刻一致，即合成共享本振的拍频。
            rangeM = scene.truth.R0(:);
            if ~isempty(prior), rangeM = prior.rangeM(:); end
            tau = 2*rangeM/scene.cfgISAR.propagationSpeed;
            start = cfg.rx.sharedLoStartSec;
            if isempty(start)
                bias = cfg.rx.sharedBeatOffsetHz;
                if isempty(bias), bias = scene.cfgISAR.frequencyBiasHz(1); end
                validateattributes(bias,{'numeric'},{'scalar','finite','real'});
                start = tau(1)-bias/scene.cfgISAR.kr;
            end
            validateattributes(start,{'numeric'},{'scalar','finite','real'});
            offsets = scene.cfgISAR.kr*(tau-start);
            if any(abs(offsets) >= scene.cfgISAR.fs_scope/2)
                error('hil:BeatOutsideNyquist','共享本振的有效拍频超出 200 MSa/s 可采带宽。');
            end
            scene.cfgISAR.frequencyBiasHz = offsets;
            scene.cfgISAR.frequencyBiasPatternHz = offsets.';
            scene.cfgISAR.timeBiasSec = tau-start;
        end
        sig = hil_generate_200m_signals(scene,cfg,struct('which',chain,'priorMotion',prior));
        stream = hil_stream_resample_to_awg(sig.(chain).realSignal,hil_plan_waveforms(scene,cfg),cfg);
        if keepGolden, golden = sig.(chain).(chain+"Result"); end
        clear sig
    otherwise
        error('hil:WaveformType','不支持的波形 %s。',kind);
end
plan = stream.plan;
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
info = hil_awg_stream_upload(conn,stream,cfg);
if cfg.awg.useMock, info.mockSnapshot = conn.snapshot(); end
end
