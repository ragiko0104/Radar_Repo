%% UXR 单通道采集入口
if isempty(which('hil_dso_connect'))
    run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
end
if ~exist('hilCfg','var'), hilCfg = hil_default_config(); end
% hilCfg.dso.ipAddress = "169.254.0.10";
% hilCfg.dso.channel = 1; hilCfg.dso.sampleRateHz = 1e9; % 或 200e6
% hilCfg.dso.triggerSource = "EXT";       % EXT/AUX、CHAN2 或 IMMEDIATE
% hilCfg.dso.useMock = true;              % 可在工作区提供 mockWaveform.voltageV
if ~exist('enableSaveCapture','var'), enableSaveCapture = false; end
if ~exist('mockWaveform','var'), mockWaveform = []; end

%% 读取一帧。可预设 captureSavePath，文件中变量名为 capture
dsoOptions = struct();
if enableSaveCapture
    if ~exist('captureSavePath','var') || strlength(string(captureSavePath)) == 0
        root = fileparts(fileparts(mfilename('fullpath')));
        dsoOptions.saveMatPath = fullfile(root,'results',"capture_"+ ...
            string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))+".mat");
    else
        dsoOptions.saveMatPath = captureSavePath;
    end
end
dsoCapture = read_frame(hilCfg,mockWaveform,dsoOptions);

function capture = read_frame(cfg,waveform,options)
conn = hil_dso_connect(cfg,waveform);
guard = onCleanup(conn.close);
capture = hil_dso_capture(conn,cfg,options);
end
