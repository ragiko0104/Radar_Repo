%% HIL_RUN_LO_DELAY_EVAL 从 UXR 或文件评测合路本振，保留调用方工作区。
% 功能说明：
%   dso_live 配置并单次触发，dso_panel 读取面板记录，file 读取离线文件。
% 输入参数：
%   以下工作区变量均可预设。在线默认 40 GSa/s、1.2 ms；32 个 PRI 可设
%   captureDurationSec = 32.5e-3。预设 hilCfg 可指定仪器地址、通道和触发。
%   evalCfg、loadOptions 分别透传给评测和文件加载函数。
% 输出参数：
%   loDelayCapture、loDelayReport 分别为标准采集记录和整帧报告。可独立
%   启用保存 capture.mat 和评测结果；保存报告时默认同时绘制并导出 PNG。

if ~exist('sourceMode','var'), sourceMode = "dso_live"; end
if ~exist('inputFilePath','var'), inputFilePath = ""; end
if ~exist('loadOptions','var'), loadOptions = struct(); end
if ~exist('evalCfg','var'), evalCfg = struct(); end
if ~exist('hilCfg','var'), hilCfg = []; end
if ~exist('mockWaveform','var'), mockWaveform = []; end
if ~exist('captureDurationSec','var'), captureDurationSec = []; end
if ~exist('enableSaveCapture','var'), enableSaveCapture = false; end
if ~exist('enableSaveReport','var'), enableSaveReport = false; end

[loDelayCapture,loDelayReport] = run_evaluation(sourceMode,inputFilePath,loadOptions, ...
    evalCfg,hilCfg,mockWaveform,captureDurationSec,enableSaveCapture,enableSaveReport);

function [capture,report] = run_evaluation(mode,path,loadOpt,cfg,hw,mock,duration,saveCapture,saveReport)
root = fileparts(fileparts(mfilename('fullpath')));
if isempty(which('hil_eval_lo_delays')) || isempty(which('signal.Peak_fit'))
    run(fullfile(root,'startup_project.m'));
end
mode = string(validatestring(mode,{'dso_live','dso_panel','file'}));
if mode=="file"
    capture = hil_load_dso_waveform(path,loadOpt);
else
    if isempty(hw), hw = hil_default_config(struct('dso',struct('sampleRateHz',40e9))); end
    if ~isempty(duration), hw.dso.captureDurationSec = duration; end
    if isempty(hw.dso.captureDurationSec), hw.dso.captureDurationSec = 1.2e-3; end
    capture = read_scope(hw,mock,mode=="dso_live",cfg);
    capture.format = mode;
    capture = hil_load_dso_waveform(capture);
end
if saveCapture || saveReport
    base = fullfile(root,'results');
    if ~isfolder(base), mkdir(base); end
    folder = fullfile(base,"lo_delay_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
    if isfolder(folder), folder = string(tempname(base)); end
    mkdir(folder);
    if saveCapture, save(fullfile(folder,'capture.mat'),'capture','-v7.3'); end
end
if ~isfield(cfg,'enablePlot'), cfg.enablePlot = logical(saveReport); end
report = hil_eval_lo_delays(capture,cfg);
print_report(report);
if saveReport, save_report(folder,report); end
if saveCapture || saveReport, fprintf('结果目录 %s\n',folder); end
end

function capture = read_scope(hw,mock,configure,cfg)
if configure
    defaults = rv_isar_default_config();
    band = [defaults.isar.fL defaults.isar.fH];
    if isfield(cfg,'fStartHz'), band(1) = cfg.fStartHz; end
    if isfield(cfg,'fStopHz'), band(2) = cfg.fStopHz; end
    if hw.dso.sampleRateHz<=2*max(band)
        error('hil:LoNyquist','在线采样率须大于 %.6g GSa/s；请设置 hilCfg.dso.sampleRateHz。',2*max(band)/1e9);
    end
end
conn = hil_dso_connect(hw,mock);
guard = onCleanup(conn.close);
if configure
    % 显式设置时长时现有采集接口保留面板水平位置。在线模式从触发沿开始。
    conn.writeLine(':TIMebase:REFerence LEFT');
    conn.writeLine(':TIMebase:POSition 0');
end
capture = hil_dso_capture(conn,hw,struct('configureInstrument',configure));
end

function print_report(r)
w = r.waveformInfo;
fprintf('\n%.6g GSa/s -> %.6g GSa/s (M=%d)，%d 点，%d 个 PRI\n', ...
    w.sampleRateHz/1e9,w.fsBbHz/1e9,w.decimationFactor,w.numSamples,w.numPulses);
for p = r.perPulse
    fprintf('\nPRI %d   公共偏置 %+.4f ns   匹配 %d   缺失 %d   多余 %d\n', ...
        p.pulseIndex,p.commonOffsetSec*1e9,p.matchedCount,p.missingCount,p.extraCount);
    fprintf('%4s %10s %13s %13s %11s %11s %10s %10s %9s %9s %9s  %s\n', ...
        'ID','R(m)','Expected(us)','Measured(us)','Abs(ns)','Rel(ns)','AbsR(m)','RelR(m)', ...
        'Peak(V)','Rel(dB)','SNR(dB)','Status');
    t = p.targetTable;
    for i = 1:height(t)
        fprintf('%4d %10.2f %13.6f %13.6f %+11.4f %+11.4f %+10.4f %+10.4f %9.4g %9.2f %9.2f  %s\n', ...
            t.targetIndex(i),t.targetRangeM(i),t.expectedStartSec(i)*1e6,t.measuredStartSec(i)*1e6, ...
            t.absErrorSec(i)*1e9,t.relErrorSec(i)*1e9,t.absEquivRangeErrorM(i),t.equivRangeErrorM(i), ...
            t.peakAmpV(i),t.relAmpDb(i),t.snrDb(i),t.status(i));
    end
    x = p.extraPeaksTable;
    for i = 1:height(x)
        fprintf('  EXTRA  %12.6f µs   %9.4g V   SNR %7.2f dB\n', ...
            x.measuredStartSec(i)*1e6,x.peakAmpV(i),x.snrDb(i));
    end
end
if numel(r.perPulse)>1
    fprintf('\n跨脉冲抖动\n%4s %12s %12s %12s %8s\n','ID','MeanRel(ns)','StdRel(ns)','PkPk(ns)','Pass');
    t = r.targetSummaryTable;
    for i = 1:height(t)
        fprintf('%4d %+12.4f %12.4f %12.4f %8d\n',t.targetIndex(i),t.meanRelErrorSec(i)*1e9, ...
            t.stdRelErrorSec(i)*1e9,t.peakToPeakJitterSec(i)*1e9,t.passedPulseCount(i));
    end
end
fprintf('%s\n=== 整帧本振时延评测结论: %s ===\n',r.summaryReason,r.verdict);
end

function save_report(folder,report)
if ~isempty(report.figureHandle)
    exportgraphics(report.figureHandle,fullfile(folder,'diagnostics.png'),'Resolution',160);
end
report.figureHandle = [];
save(fullfile(folder,'report.mat'),'report','-v7.3');
writetable(report.targetSummaryTable,fullfile(folder,'summary.csv'));
targets = cell(numel(report.perPulse),1);
extras = targets;
for p = report.perPulse
    t = p.targetTable;
    t.pulseIndex = repmat(p.pulseIndex,height(t),1);
    t.commonOffsetSec = repmat(p.commonOffsetSec,height(t),1);
    targets{p.pulseIndex} = t;
    x = p.extraPeaksTable;
    x.pulseIndex = repmat(p.pulseIndex,height(x),1);
    extras{p.pulseIndex} = x;
end
writetable(vertcat(targets{:}),fullfile(folder,'targets.csv'));
writetable(vertcat(extras{:}),fullfile(folder,'extra_peaks.csv'));
end
