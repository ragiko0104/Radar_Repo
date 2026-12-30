function result = bench_oeo_scope(source,opts)
%BENCH_OEO_SCOPE 用 AUX 触发的 CH2 单次记录评估自由运行 OEO 的时序和射频重复性。
%
% 功能说明：
%   先采一个完整 PRI，再以 1.24 ms 固定窗逐次覆盖相邻两脉冲。只操作 DSOZ592A。
%   默认 mock，file 只回放已保存原码，只有 live 访问示波器。无分段或强制触发。
% 输入参数：
%   source - mock / file / live，默认 mock。file 须提供 InputDir。
%   opts - 可选名称值参数。Shots 为跟踪的脉冲对数，SpanSec 为首末请求的最短间隔（秒）。
%   OutputRoot 为结果父目录，DsoIp 为仪器地址。ShowFigure 控制过程显示。
% 输出参数：
%   result - 标量结构，含目录、汇总、全景测量、逐次测量表和局部频率矩阵。
arguments
    source (1,1) string {mustBeMember(source,["mock","file","live"])} = "mock"
    opts.InputDir (1,1) string = ""
    opts.OutputRoot (1,1) string = fullfile(pwd,'results')
    opts.DsoIp (1,1) string = "192.168.1.3"
    opts.Shots (1,1) double {mustBeInteger,mustBeInRange(opts.Shots,2,64)} = 8
    opts.SpanSec (1,1) double {mustBeFinite,mustBeInRange(opts.SpanSec,0,600)} = 5.2
    opts.ShowFigure (1,1) logical = false
end
live = source=="live";
replay = source=="file";
simulated = source=="mock";
count = opts.Shots;
if replay
    assert(isfolder(opts.InputDir),'oeo:Replay','InputDir 须指向一次带原码的会话。');
    files = dir(fullfile(opts.InputDir,'shot_*.mat'));
    count = numel(files);
    assert(count>=1 && count<=64,'oeo:Replay','没有可回放的跟踪记录。');
end
session = fullfile(opts.OutputRoot,"sync_"+source+"_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
assert(~isfolder(session) && mkdir(session),'oeo:Output','无法创建独立输出目录。');
fprintf('OEO_SCOPE_DIR=%s\n',session);
d = struct('ipAddress',opts.DsoIp,'interface',"inst0",'visaAddress',"",'channel',2, ...
    'timeoutSec',30,'readChunkSamples',1000000,'sampleRateHz',40e9,'triggerSource',"AUX", ...
    'triggerSlope',"NEG",'triggerLevelV',0.4,'waveformFormat',"WORD",'useMock',simulated, ...
    'singleChannelOnly',false,'segmentCount',1);
conn = [];
if live
    conn = hil_dso_connect(struct('dso',d));
    guard = onCleanup(conn.close);
    id = strip(string(conn.query('*IDN?')));
    assert(contains(upper(id),"DSOZ592A"),'oeo:ScopeId','型号不符，请核对现场 profile。');
    fprintf('SCOPE=%s\n',id);
    conn.writeLine(':SYSTem:HEADer OFF');
    conn.writeLine(':STOP');
    conn.writeLine(':ACQuire:AVERage OFF');
    assert(str2double(conn.query(':ACQuire:AVERage?'))==0 && ...
        ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
        'oeo:Average','请检查示波器平均采集模式和 SCPI 状态。');
end
timer = tic;
freqGHz = nan(2*count,17);
reference = NaN;
if opts.ShowFigure, fig = figure('Name','OEO CH2 / AUX','NumberTitle','off'); end
for j = 0:count
    if j==0
        name = "survey.mat";
        d.captureDurationSec = 1.02e-3;
        d.timebasePositionSec = 0;
    else
        name = string(sprintf('shot_%03d.mat',j));
        d.captureDurationSec = 1.24e-3;
        d.timebasePositionSec = reference-20e-6;
    end
    if replay
        tmp = load(fullfile(opts.InputDir,name),'capture');
        c = tmp.capture;
        if j==0, simulated = c.simulated; end
        assert(c.simulated==simulated && c.shot==j && strcmp(c.sessionId,session_id_of(opts.InputDir)), ...
            'oeo:Replay','记录类型、编号或来源不一致。');
    else
        if live && j>1
            pause(max(0,firstRequest+opts.SpanSec*(j-1)/(count-1)-toc(timer)));
        end
        requestSec = toc(timer);
        if simulated
            c = mock_record(d,j,count,opts.SpanSec);
            requestSec = max(0,j-1)*opts.SpanSec/(count-1);
        else
            c = hil_dso_capture(conn,struct('dso',d),struct('rawOutput',true));
            c.instrument = id;
            assert(strcmpi(strip(string(conn.query(':TRIG:EDGE:SOUR?'))),"AUX") && ...
                startsWith(upper(strip(string(conn.query(':TRIG:EDGE:SLOP?')))),"NEG") && ...
                startsWith(upper(strip(string(conn.query(':ACQ:MODE?')))),"RTIM"), ...
                'oeo:Trigger','采集后触发源、极性或 RTIM 读回不符合要求。');
        end
        c.requestSec = requestSec;
        c.simulated = simulated;
        c.shot = j;
        c.sessionId = session_id_of(session);
        save_record(fullfile(session,name),c);
    end
    if j==0
        [survey,overview] = bench_oeo_measure(c);
        reference = survey.delayUs*1e-6;
        fprintf('AUX -> CH2 %.6f us (mod 1 ms), width %.6f us, contrast %.1f dB\n', ...
            survey.delayUs,survey.widthUs,survey.contrastDb);
        assert(~survey.clipRisk,'oeo:Clip','全景记录接近满幅。请核对 CH2 量程和衰减后重采。');
    else
        if j==1, firstRequest = c.requestSec; end
        [pair,detail,points] = measure_pair(c,reference,j,c.requestSec-firstRequest);
        rows(2*j-1:2*j) = pair;
        freqGHz(2*j-1:2*j,:) = points;
        dp = angle(exp(1i*pi/180*(pair(2).phaseDeg-pair(1).phaseDeg)))*180/pi;
        fprintf('%3d/%d  edge %+9.3f ns   PRI error %+9.3f ns   phase step %+7.2f deg   valid %d/%d\n', ...
            j,count,pair(1).deltaNs,pair(2).deltaNs-pair(1).deltaNs,dp,pair(1).rfValid,pair(2).rfValid);
        if opts.ShowFigure && isgraphics(fig) && j>=2
            render_debug(fig,overview,struct2table(rows),freqGHz(1:2*j,:),simulated);
        end
    end
    clear c tmp
end
if live, clear guard, end
data = struct2table(rows);
assert(all(diff(data.hostSec)>=0),'oeo:Time','主机观测时间倒退。');
pairs = pair_metrics(data);
summary = summarize(data,pairs,simulated,source);
result = struct('sessionDir',session,'source',source,'summary',summary,'survey',survey, ...
    'shots',data,'pairs',pairs,'gateUs',detail.gateUs,'freqGHz',freqGHz,'overview',overview);
writetable(data,fullfile(session,'shots.csv'));
writetable(pairs,fullfile(session,'pairs.csv'));
writetable(array2table([data.shot data.pulse freqGHz],'VariableNames',["shot" "pulse" compose("GHz_at_%dus",detail.gateUs.')]), ...
    fullfile(session,'sweep.csv'));
save(fullfile(session,'result.mat'),'result');
fid = fopen(fullfile(session,'summary.json'),'w','n','UTF-8');
assert(fid>0,'oeo:Save','无法保存结果。');
closer = onCleanup(@()fclose(fid));
fprintf(fid,'%s\n',jsonencode(summary,PrettyPrint=true));
clear closer
if ~opts.ShowFigure || ~isgraphics(fig)
    fig = figure('Visible','off');
    plotGuard = onCleanup(@()close(fig));
end
render_debug(fig,overview,data,freqGHz,simulated);
exportgraphics(fig,fullfile(session,'overview.png'),'Resolution',140);
fprintf('OEO_SCOPE_FINISHED source=%s simulated=%d records=%d usablePulses=%d\n',source,simulated,count,summary.usable);
disp(summary)
end

function [rows,detail,freq] = measure_pair(c,originSec,shot,hostSec)
%MEASURE_PAIR 在同一单发记录的两个固定时间窗内测量相邻脉冲。
% 功能说明：把第二窗折回恰好 1 ms，保留实际采样间隔及亚采样余量。
% 输入参数：c 为示波器原码结构，originSec 为扫描起点，shot 为记录号，hostSec 为主机时刻。
% 输出参数：rows 为两条测量结构，detail 为局部频率信息，freq 为 2×17 的 GHz 矩阵。
stride = round(1e-3/c.xinc);
n = min(round(240e-6/c.xinc),numel(c.rawWord)-stride);
assert(n*c.xinc>=235e-6,'oeo:Memory','双脉冲记录不完整，请检查 40 GSa/s 和 50 Mpts 存储设置。');
freq = nan(2,17);
for k = 1:2
    offset = (k-1)*stride;
    part = c;
    part.rawWord = c.rawWord(offset+(1:n));
    part.timeOriginSec = c.timeOriginSec+(offset*c.xinc-(k-1)*1e-3);
    [q,detail] = bench_oeo_measure(part,originSec);
    q.shot = shot;
    q.pulse = k;
    q.hostSec = hostSec;
    rows(k) = q; %#ok<AGROW>
    freq(k,:) = detail.freqGHz.';
end
end

function pairs = pair_metrics(d)
%PAIR_METRICS 相邻脉冲的实际 PRI、频差和固定时刻相位差。
% 功能说明：只在同一条示波器记录内部配对，不跨两次武装。
% 输入参数：d 为每两行对应一个记录的表。
% 输出参数：pairs 为每个记录一行的表，含 ns、µs、kHz 和度。
a = d(1:2:end,:);
b = d(2:2:end,:);
pairs = a(:,{'shot','hostSec'});
pairs.priErrorNs = b.deltaNs-a.deltaNs;
pairs.priUs = 1000+pairs.priErrorNs/1000;
pairs.deltaKHz = (b.centerMHz-a.centerMHz)*1000;
pairs.deltaPhaseDeg = angle(exp(1i*(b.phaseDeg-a.phaseDeg)*pi/180))*180/pi;
pairs.rfValid = a.rfValid & b.rfValid;
pairs.deltaKHz(~pairs.rfValid) = NaN;
pairs.deltaPhaseDeg(~pairs.rfValid) = NaN;
end

function name = session_id_of(path)
%SESSION_ID_OF 从目录提取当前会话标识。
% 功能说明：防止拼接不同会话的原码。
% 输入参数：path 为目录名。
% 输出参数：name 为目录末级名。
[~,name] = fileparts(strip(string(path),'right',filesep));
end

function save_record(path,capture)
%SAVE_RECORD 原样保存波形头、原码、请求时刻与命令。
% 功能说明：每次读回后先保存再分析，便于复查异常输入。
% 输入参数：path 为新 MAT 路径，capture 为仪器返回结构。
% 输出参数：无。
assert(~isfile(path),'oeo:Exists','拒绝覆盖已有记录。');
save(path,'capture','-v7.3','-nocompression');
end

function c = mock_record(d,j,count,span)
%MOCK_RECORD 在内存中生成跨 PRI 的 12–18 GHz 模拟射频并走示波器数据读取链。
% 功能说明：加入亚采样时基偏差、噪声以及相对 AUX 的 0–2 ns 漂移。
% 输入参数：d 为示波器配置，j 为记录号，count 为抽测次数，span 为模拟时长（s）。
% 输出参数：c 为原码采集结构，标记为模拟数据。
n = ceil(d.captureDurationSec*d.sampleRateHz);
start = d.timebasePositionSec+sin(j)*0.38/d.sampleRateHz;
drift = max(0,j-1)/(count-1)*2e-9;
rngLocal = RandStream('mt19937ar','Seed',743+j);
v = 0.002*randn(rngLocal,n,1,'single');
for a = 1:500000:n
    ii = (a:min(a+499999,n))';
    t = mod(start+(ii-1)/d.sampleRateHz-928.5e-6-drift,1e-3);
    on = t<200e-6;
    u = t(on);
    % 保持两脉冲包络间隔，注入交替 ±90° 初相变化，检验定时与相位能否区分。
    second = (j>0) & (ii(on)-1)/d.sampleRateHz>1e-3;
    jump = (-1)^j*double(second)*pi/2;
    v(ii(on)) = v(ii(on))+single(0.12*cos(2*pi*(12e9*u+15e12*u.^2)+0.27+jump));
end
wave = struct('voltageV',v,'xorg',start,'yinc',1e-5);
mock = hil_dso_connect(struct('dso',d),wave);
guard = onCleanup(mock.close);
c = hil_dso_capture(mock,struct('dso',d),struct('rawOutput',true));
assert(~any(contains(upper(c.scpiLog),["TTAG","SEGMENTED","TRIGGER:FORCE"]),'all'));
c.simulatedSpanSec = span;
end

function s = summarize(d,pairs,simulated,source)
%SUMMARIZE 汇总抽测记录，不将请求序号解释为连续脉冲号。
% 功能说明：边沿和中心频率独立统计。只对合格射频记录计算固定时刻的相位集中度。
% 输入参数：d 为逐次测量表，pairs 为脉冲对表，simulated 为模拟标志，source 为采集来源。
% 输出参数：s 为汇总结构。
good = d.rfValid;
s = struct('source',source,'simulated',simulated,'continuousCapture',false,'records',height(pairs),'pulses',height(d), ...
    'usable',nnz(good),'requestSpanSec',d.hostSec(end),'medianWidthUs',median(d.widthUs), ...
    'medianDelayUsModPri',mod(median(d.delayUs),1000),'edgePpNs',range_local(d.deltaNs), ...
    'edgeStdNs',std(d.deltaNs),'edgeDriftNsPerSec',NaN,'medianSlopeMHzUs',NaN, ...
    'centerPpKHz',NaN,'equivalentDelayPpNs',NaN,'phaseResultant',NaN);
s.validPairs = nnz(pairs.rfValid);
s.medianPriUs = median(pairs.priUs);
s.maxAbsPriErrorNs = max(abs(pairs.priErrorNs));
s.pairPhaseResultant = NaN;
s.meanPhaseStepDeg = NaN;
if s.validPairs>=2
    z = mean(exp(1i*pairs.deltaPhaseDeg(pairs.rfValid)*pi/180));
    s.pairPhaseResultant = abs(z);
    if abs(z)>0.1, s.meanPhaseStepDeg = angle(z)*180/pi; end
end
if height(pairs)>=3 && range_local(d.hostSec)>0
    line = polyfit(d.hostSec,d.deltaNs,1);
    s.edgeDriftNsPerSec = line(1);
end
if nnz(good)>=2
    s.medianSlopeMHzUs = median(d.slopeMHzUs(good));
    s.centerPpKHz = range_local(d.centerMHz(good))*1000;
    s.equivalentDelayPpNs = s.centerPpKHz/30;
    s.phaseResultant = abs(mean(exp(1i*pi*d.phaseDeg(good)/180)));
end
end

function delta = range_local(x)
%RANGE_LOCAL 计算峰峰值。
% 功能说明：对有限实数列取极差。
% 输入参数：x 为实数列。
% 输出参数：delta 为极差标量，单位与输入一致。
delta = max(x)-min(x);
end

function render_debug(fig,overview,d,f,simulated)
%RENDER_DEBUG 显示原始包络、扫频和固定触发时刻的重复性。
% 功能说明：按主机请求时刻绘制，模拟标识始终可见。
% 输入参数：fig 为图窗，overview 为包络结构，d 为抽测表，f 为 GHz 矩阵，simulated 为模拟标志。
% 输出参数：无。
clf(fig);
fig.Position(3:4) = [1080 690];
t = tiledlayout(fig,3,2,'TileSpacing','compact','Padding','compact');
if simulated, title(t,'SIMULATION  |  OEO / AUX'); else, title(t,'OEO CH2 / AUX  |  sampled shots'); end
ax = nexttile(t);
plot(ax,overview.axisUs,1000*overview.rmsV); grid(ax,'on');
xlabel(ax,'Time from AUX (us)'); ylabel(ax,'RMS (mV)'); title(ax,'One PRI, circular edge search');
ax = nexttile(t);
plot(ax,20:10:180,f.'); grid(ax,'on'); xlabel(ax,'Fixed gate from survey onset (us)');
ylabel(ax,'RF (GHz)'); title(ax,'Chirp samples');
ax = nexttile(t);
plot(ax,d.hostSec,d.deltaNs,'o-'); grid(ax,'on'); ylabel(ax,'Edge shift (ns)');
xlabel(ax,'Host request time (s)'); title(ax,'Timing relative to survey');
ax = nexttile(t);
pairs = pair_metrics(d);
plot(ax,pairs.hostSec,pairs.priErrorNs,'o-'); grid(ax,'on'); xlabel(ax,'Host request time (s)');
ylabel(ax,'PRI error (ns)'); title(ax,'Adjacent pulses in each record');
ax = nexttile(t);
good = d.rfValid;
plot(ax,d.hostSec(good),1000*(d.centerMHz(good)-median(d.centerMHz(good))),'o-');
grid(ax,'on'); xlabel(ax,'Host request time (s)'); ylabel(ax,'Frequency change (kHz)');
title(ax,'Fixed gate +100 us');
ax = nexttile(t);
plot(ax,pairs.hostSec,pairs.deltaPhaseDeg,'o','MarkerFaceColor',[0.08 0.42 0.54]); grid(ax,'on'); ylim(ax,[-180 180]);
xlabel(ax,'Host request time (s)'); ylabel(ax,'Phase step (deg)');
title(ax,sprintf('Adjacent phase step  |  %d / %d pairs',nnz(pairs.rfValid),height(pairs)));
drawnow
end
