function info = bench_raw_capture(config)
%BENCH_RAW_CAPTURE 协调 .1 单 LFM 预装和 M8195A 循环帧标记。
%
% 功能说明：
%   以 CH4 为帧原点，CH3 默认延后 1.2 ms，可调 leadUs。先装载标记，再等接收端就绪。
%   默认 151 帧，可设置 cpiCount。replay 自动停播，原始采集需显式 stop。
% 输入参数：
%   config - 标量结构或 UTF-8 JSON 文件名。action 取 run、stop、oeo_stop、mock 或 loopback。
%   run 使用 sessionDir、sid、modelFile、ipAddress、hostIp、ddsIp。
%   oeo 模式使用同沿标记，由 .1 插入 1 ms 静默，录完后自动停机。
% 输出参数：
%   info - 标量结构，含序列、发射统计或停播结果。
if ~isstruct(config)
    config = jsondecode(fileread(config));
end
action = string(config.action);
mustBeMember(action,["run","stop","mock","loopback","oeo_stop"]);
mock = ismember(action,["mock","loopback"]);
replay = isfield(config,'replay');
oeo = isfield(config,'oeo');
assert(~(oeo && replay),'bench:OeoConflict','OEO and replay cannot run together.');
startUs = 0;
if ~isfield(config,'leadUs'), config.leadUs = 1200; end
lead = config.leadUs;
assert(isscalar(lead) && lead>=0 && lead<=1200 && mod(lead,10)==0,'bench:RawLead','Invalid lead');
if ~isfield(config,'cpiCount'), config.cpiCount = 151; end
validateattributes(config.cpiCount,{'numeric'},{'integer','scalar','>=',1,'<=',1023});
if replay, startUs = config.replay.startUs; end
if oeo
    assert(config.cpiCount==152 && lead==1000,'bench:OeoTiming','Expected 152 groups, 1 ms quiet.');
    startUs = config.oeo.startUs;
    % The DDS generates the 1 ms quiet interval. Both markers are at t=0.
    lead = 0;
end
if mock
    config.ipAddress = '127.0.0.1';
    config.hostIp = '127.0.0.1';
    config.ddsIp = '127.0.0.1';
    if ~oeo, config.modelFile = 'unity'; end
end
cfg = struct('tx',struct('fsAwgHz',64e9),'awg',struct('useMock',mock, ...
    'ipAddress',config.ipAddress,'visaAddress',"",'timeoutSec',20,'markerMode',"ch3_ch4", ...
    'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5],'binblockChunkSamples',640000));
if action=="run"
    assert(isfile(config.modelFile),'bench:RawCalibration','Missing chassis18_H.mat');
end
if action=="run" && ~oeo
    assert(usejava('jvm'),'bench:RawJvm','低延迟 UDP 客户端需要 Java 运行环境。');
    assert(contains(fileread(which('multilfm.runSingleLfm')),'opts.OnArmed') && ...
        any(strcmp('prepareBurst',methods('multilfm.Client'))), ...
        'bench:RawClient','Install the matching single-LFM client.');
    multilfm.compileSingleLfm18(config.modelFile,startUs);
end
if oeo
    required = ["setBurstCycle","pushBurst","burstStatus","shapeStatus","singleStatus","upload"];
    assert(all(ismember(required,string(methods('multilfm.Client')))) && ...
        contains(fileread(which('multilfm.compileSingleLfm')),'opts.ReuseChassis18'), ...
        'bench:OeoClient','Use the Mirror client with ReuseChassis18 support.');
    config.oeoPlan = bench_oeo_compile(config.modelFile,startUs);
end
if action=="oeo_stop"
    % The DDS can keep cycling without B12. Stop it even if VISA is offline.
    info = bench_oeo_tx([],config);
end
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
if ~mock
    assert(contains(string(conn.query('*IDN?')),'M8195A'),'bench:RawAwg','Expected M8195A');
end
if action=="oeo_stop"
    hil_awg_stop(conn);
    assert(info.ddsStopped,'bench:OeoDds','Check .1 manually. AWG stopped.');
    disp('OEO_STOPPED');
    return
end
if action=="stop"
    info = hil_awg_stop(conn);
    disp('RAW_AWG_STOPPED');
    return
end

% Keep the connection open until all output cleanup callbacks have completed.
info = play_capture(conn,cfg,config,lead,startUs);
end

function info = play_capture(conn,cfg,config,lead,startUs)
%PLAY_CAPTURE 在已核对的 AWG 连接上运行采集流程。
% 功能说明：本层先清理输出，调用层随后释放连接，异常退出也遵循该顺序。
% 输入参数：conn、cfg 和 config 分别为连接、仪器和采集结构，lead 和 startUs 为标量时延（µs）。
% 输出参数：info 为序列和采集状态结构。
action = string(config.action);
oeo = isfield(config,'oeo');
replay = isfield(config,'replay');
% Each physical segment is just 10 us. Both edges are 5 us after segment
% entry, so enabling outputs at the first sample cannot itself be a frame.
tile = 640000;
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',3*tile, ...
    'frames',struct('offsetSamples',(0:2)*tile));
stream = struct('plan',plan,'numChunks',3,'packedInt16',true,'getChunk',@(k)marker_tile(k,lead));
if oeo
    entries = struct('segId',{3,2},'segLoop',{1,3299});
elseif lead==0
    entries = struct('segId',{3,2},'segLoop',{1,3199});
elseif lead==10
    entries = struct('segId',{1,3,2},'segLoop',{1,1,3199});
else
    entries = struct('segId',{1,2,3,2},'segLoop',{1,lead/10-1,1,3199});
end
options = struct('playbackMode',"sequence",'sequenceLoopMode',"continuous", ...
    'sequenceEntries',entries,'prepareMarkersOnly',true);
if replay
    q = config.replay;
    if ~isfield(q,'libraryDir'), q.libraryDir = ""; end
    [stream,options,slots] = bench_replay_stream(q.kind,q.libraryDir,lead);
    assert(stream.plan.totalSamplesAwg<=q.maxSamples,'bench:ReplaySize','AWG MARK memory exceeded');
    writetable(slots,fullfile(config.sessionDir,'slots.csv'));
    cfg.awg.binblockChunkSamples = 6400000;
    stopGuard = onCleanup(@()hil_awg_stop(conn));
end
if oeo && action~="mock"
    % Make cleanup cover failures while programming the marker sequence.
    safeAwg = onCleanup(@()stop_unconfirmed(conn,config.sessionDir));
end
info = hil_awg_stream_upload(conn,stream,cfg,options);
if replay
    % prepareMarkersOnly 已经装载含 CH1 的完整段，尚未 INIT。
    conn.writeLine(':VOLTage1:AMPLitude 0.5');
    conn.writeLine(':VOLTage1:OFFSet 0');
    conn.writeLine(':OUTPut1 ON');
    assert(str2double(conn.query('*OPC?'))==1 && ...
        ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
        'bench:ReplayRF','AWG RF setup failed');
    assert(~isfile(fullfile(config.sessionDir,'cancel.txt')),'bench:Cancelled','Replay cancelled');
end
assert(str2double(conn.query(':INIT:CONT?'))==1 && strcmpi(strip(conn.query(':FUNC1:MODE?')),'STS'), ...
    'bench:RawSequence','Continuous sequence not selected.');
if action=="mock"
    info.snapshot = conn.snapshot();
    if oeo
        info.delaysUs = config.oeoPlan.delaysUs;
        info.waveform = config.oeoPlan.waveform;
    else
        [~,~,~,~,info.delaysUs] = multilfm.compileSingleLfm18("unity",0);
    end
    conn.writeLine(':INIT:IMM');
    info.stopped = hil_awg_stop(conn);
    return
end
folder = config.sessionDir;
write_text(fullfile(folder,'awg.json'),jsonencode(info));
if oeo
    info.oeo = bench_oeo_tx(conn,config);
    clear safeAwg
    if action=="loopback", info.snapshot = conn.snapshot(); end
    if ~isfile(fullfile(folder,'cancel.txt'))
        write_text(fullfile(folder,'tx_done.txt'),string(config.sid));
    end
    return
end
tx = multilfm.runSingleLfm("run",ModelFile=config.modelFile,CpiCount=config.cpiCount,StartUs=startUs, ...
    LocalAddress=config.hostIp,BoardAddress=config.ddsIp,FirstTriggerTimeout=3, ...
    OnArmed=@()start_after_receiver(conn,folder,config.sid));
assert(tx.completed==config.cpiCount,'bench:RawCount','Incomplete burst train.');
fprintf('AWG period %.3f ms, capture %.3f ms (DDS driver preview assumes 33.2 ms).\n', ...
    32+lead/1000,config.cpiCount*(32+lead/1000));
writetable(tx.frames,fullfile(folder,'tx_frames.csv'));
info.completed = tx.completed;
% Defer the VISA round trip until the time-critical preload loop has finished.
assert(str2double(conn.query('*OPC?'))==1 && ...
    ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
    'bench:RawSCPI','Check AWG command errors.');
if replay
    % 末表播放完毕后再留出一个周期，确保终止 CH4 沿已到达。
    pause(0.04);
    hil_awg_stop(conn);
    clear stopGuard
    fprintf('REPLAY_TX_DONE %d; AWG stopped\n',tx.completed);
else
    fprintf('RAW_TX_DONE %d; AWG still running\n',tx.completed);
end
write_text(fullfile(folder,'tx_done.txt'),string(config.sid));
end

function stop_unconfirmed(conn,folder)
%STOP_UNCONFIRMED 输出还未确认关闭时中止 AWG。
% 功能说明：覆盖标记上传和建立 DDS 连接时的异常。
% 输入参数：conn 为 AWG 连接，folder 为本轮新会话目录。
% 输出参数：无。
if ~isfile(fullfile(folder,'stopped.txt')), hil_awg_stop(conn); end
end

function [data,offset,n] = marker_tile(k,lead)
%MARKER_TILE 构造 10 µs 长的标记段。
% 功能说明：模拟数据为零，CH4 和 CH3 分别使用第 9 和第 8 位（零基）。
% 输入参数：k 为一基物理段号 1..3。
% 输出参数：data 为 int16 列向量，offset 和 n 为样点数。
n = 640000;
offset = (k-1)*n;
data = zeros(n,1,'int16');
levels = int16([512 0 256+512*(lead==0)]);
data(320001:384000) = levels(k);
end

function start_after_receiver(conn,folder,sid)
%START_AFTER_RECEIVER 仅在同一会话收发均就绪时启动 AWG。
% 功能说明：等待主控端原子发布许可文件，超时或撤销时退出并清理发射队列。
% 输入参数：conn 为仪器连接，folder 为会话目录，sid 为会话号。
% 输出参数：无。
write_text(fullfile(folder,'tx_ready.txt'),string(sid));
timer = tic;
permit = fullfile(folder,'rx_armed.txt');
while ~isfile(permit)
    assert(toc(timer)<105 && ~isfile(fullfile(folder,'cancel.txt')), ...
        'bench:RawTimeout','Receiver did not arm or run was cancelled.');
    pause(0.02);
end
assert(~isfile(fullfile(folder,'cancel.txt')) && strcmp(strtrim(fileread(permit)),string(sid)), ...
    'bench:RawSession','Invalid or cancelled session.');
conn.writeLine(':INIT:IMM');
end

function write_text(path,text)
%WRITE_TEXT 写完文件后在同一目录改名。
% 功能说明：避免并行主控端读取半写入的状态。
% 输入参数：path 为新路径，text 为文本标量。
% 输出参数：无。
tmp = [path '.tmp'];
assert(~isfile(path) && ~isfile(tmp),'bench:RawExists','Existing session file');
fid = fopen(tmp,'w','n','UTF-8');
assert(fid>=0,'bench:RawIO','Cannot open %s',tmp);
closer = onCleanup(@()fclose(fid));
fprintf(fid,'%s',text);
clear closer
movefile(tmp,path);
end
