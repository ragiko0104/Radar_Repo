function info = bench_raw_capture(config)
%BENCH_RAW_CAPTURE 协调 .1 单 LFM 预装和 M8195A 循环帧标记。
%
% 功能说明：
%   以 CH4 为帧原点，CH3 延后 1.2 ms。先装载标记，再等接收端就绪。
%   采满 151 帧后停止 .1，保持 AWG 循环，直到显式 stop。
% 输入参数：
%   config - 标量结构或 UTF-8 JSON 文件名。action 取 run、stop、mock 或 loopback。
%   run 使用 sessionDir、sid、modelFile、ipAddress、hostIp、ddsIp。
% 输出参数：
%   info - 标量结构，含序列、发射统计或停播结果。
if ~isstruct(config)
    config = jsondecode(fileread(config));
end
action = string(config.action);
mustBeMember(action,["run","stop","mock","loopback"]);
mock = ismember(action,["mock","loopback"]);
if mock
    config.ipAddress = '127.0.0.1';
    config.hostIp = '127.0.0.1';
    config.ddsIp = '127.0.0.1';
    config.modelFile = 'unity';
end
cfg = struct('tx',struct('fsAwgHz',64e9),'awg',struct('useMock',mock, ...
    'ipAddress',config.ipAddress,'visaAddress',"",'timeoutSec',20,'markerMode',"ch3_ch4", ...
    'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5],'binblockChunkSamples',640000));
if action=="run"
    assert(isfile(config.modelFile),'bench:RawCalibration','Missing chassis18_H.mat');
    assert(contains(fileread(which('multilfm.runSingleLfm')),'opts.OnArmed') && ...
        ismethod('multilfm.Client','prepareBurst'), ...
        'bench:RawClient','Install the matching single-LFM client.');
    multilfm.compileSingleLfm18(config.modelFile,0);
end
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
if ~mock
    assert(contains(string(conn.query('*IDN?')),'M8195A'),'bench:RawAwg','Expected M8195A');
end
if action=="stop"
    info = hil_awg_stop(conn);
    disp('RAW_AWG_STOPPED');
    return
end

% Each physical segment is just 10 us. Both edges are 5 us after segment
% entry, so enabling outputs at the first sample cannot itself be a frame.
tile = 640000;
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',3*tile, ...
    'frames',struct('offsetSamples',(0:2)*tile));
stream = struct('plan',plan,'numChunks',3,'packedInt16',true,'getChunk',@marker_tile);
entries = struct('segId',{1,2,3,2},'segLoop',{1,119,1,3199});
options = struct('playbackMode',"sequence",'sequenceLoopMode',"continuous", ...
    'sequenceEntries',entries,'prepareMarkersOnly',true);
info = hil_awg_stream_upload(conn,stream,cfg,options);
assert(str2double(conn.query(':INIT:CONT?'))==1 && strcmpi(strip(conn.query(':FUNC1:MODE?')),'STS'), ...
    'bench:RawSequence','Continuous sequence not selected.');
if action=="mock"
    info.snapshot = conn.snapshot();
    [~,~,~,~,info.delaysUs] = multilfm.compileSingleLfm18("unity",0);
    conn.writeLine(':INIT:IMM');
    info.stopped = hil_awg_stop(conn);
    return
end
folder = config.sessionDir;
write_text(fullfile(folder,'awg.json'),jsonencode(info));
tx = multilfm.runSingleLfm("run",ModelFile=config.modelFile,CpiCount=151,StartUs=0, ...
    LocalAddress=config.hostIp,BoardAddress=config.ddsIp,FirstTriggerTimeout=3, ...
    OnArmed=@()start_after_receiver(conn,folder,config.sid));
assert(tx.completed==151,'bench:RawCount','Incomplete burst train.');
writetable(tx.frames,fullfile(folder,'tx_frames.csv'));
info.completed = tx.completed;
% Defer the VISA round trip until the time-critical preload loop has finished.
assert(str2double(conn.query('*OPC?'))==1 && ...
    ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
    'bench:RawSCPI','Check AWG command errors.');
write_text(fullfile(folder,'tx_done.txt'),string(config.sid));
disp('RAW_TX_DONE 151; AWG still running');
end

function [data,offset,n] = marker_tile(k)
%MARKER_TILE 构造 10 µs 长的标记段。
% 功能说明：模拟数据为零，CH4 和 CH3 分别使用第 9 和第 8 位（零基）。
% 输入参数：k 为一基物理段号 1..3。
% 输出参数：data 为 int16 列向量，offset 和 n 为样点数。
n = 640000;
offset = (k-1)*n;
data = zeros(n,1,'int16');
levels = int16([512 0 256]);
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
