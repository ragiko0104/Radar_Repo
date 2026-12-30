function record = bench_oeo_tx(conn,cfg)
%BENCH_OEO_TX 启动一次 AWG，在线调节 .1 的单梳齿并锁定采集表。
%
% 功能说明：
%   两路标记同沿，周期 33 ms。板内循环 1 ms 静默和 32 个子帧。
%   只在调节阶段换表，等待实际启用并确认循环计数推进。
% 输入参数：
%   conn - 标量结构，已准备的 AWG 连接。
%   cfg - 标量结构，含地址、会话和预先编译的 oeoPlan。
% 输出参数：
%   record - 标量结构，含板端计数及实际起点，单独停播时只含 ddsStopped。
record = struct();
if string(cfg.action)=="oeo_stop"
    record.ddsStopped = false;
    try
        board = multilfm.Client(cfg.hostIp,cfg.ddsIp);
        stop_dds(board);
        record.ddsStopped = true;
    catch cause
        warning('bench:OeoDdsStop','Check .1 manually: %s',cause.message);
    end
    return
end
folder = cfg.sessionDir;
sid = string(cfg.sid);
mock = string(cfg.action)=="loopback";
assert(mock || string(cfg.action)=="run",'bench:OeoAction','Wrong mode.');
plan = cfg.oeoPlan;
table = plan.delaysUs;
check_clock(conn,mock);
board = multilfm.Client(cfg.hostIp,cfg.ddsIp);
s = board.status();
assert(s.digitalDac && s.supportsSingle && s.supportsShape && s.rfReady && ~s.rfFault && ~s.uploading, ...
    'bench:OeoRF','Check .1 Mirror firmware, RF state and upload owner.');
cleanup = onCleanup(@()safe_stop(board,conn,folder,sid));
board.stop();
board.clearQueue();
[version,imageCrc] = board.upload(plan.waves,plan.cal,plan.frameWords,plan.dac);
% 方案 A 走普通双 DAC 图像，必须排除遗留的单根训练、DAC0 辅助和脉尾降幅。
mode = board.singleStatus();
shape = board.shapeStatus();
assert(~mode.enabled && mode.version==version && shape.version==version && ...
    ~any(shape.header) && ~shape.active && ~shape.wordCount && ~shape.crc, ...
    'bench:OeoMirror','Unexpected single mode or active Mirror shape. ARM refused.');
board.setBurstCycle(1,32);
seq = board.pushBurst(table);
state = board.burstStatus();
check_mode(state);
assert(state.version==version && ~state.busy && ~state.triggerPending && ...
    state.dataPending && state.pendingSequence==seq, ...
    'bench:OeoPreload','First table not ready.');
board.arm();
s = board.status();
assert(s.ready && s.armed && ~s.busy && s.rfReady && ~s.rfFault && ~s.singleMode && ...
    s.version==version,'bench:OeoArm','Unexpected .1 mode, RF state or B12 before INIT.');
conn.writeLine(':INIT:IMM');
assert(str2double(conn.query('*OPC?'))==1,'bench:OeoInit','INIT failed.');
wait_active(board,seq,version);
startUs = table(1,1);
publish(folder,'tuning.txt',feedback(sid,startUs,seq));
step = 1;
idle = tic;
while true
    if isfile(fullfile(folder,'cancel.txt')), return, end
    assert(toc(idle)<900,'bench:OeoIdle','No tuning command for 15 minutes.');
    name = sprintf('request_%d',step);
    path = fullfile(folder,[name '.json']);
    if ~isfile(path)
        pause(0.1);
        check_active(board,seq,version);
        continue
    end
    q = jsondecode(fileread(path));
    assert(string(q.sid)==sid,'bench:OeoSid','Stale tune request.');
    mustBeMember(string(q.op),["tune","freeze"]);
    if string(q.op)=="tune"
        table = bench_oeo_delays(q.startUs);
        seq = board.pushBurst(table);
        wait_active(board,seq,version);
        startUs = table(1,1);
    else
        ref = check_clock(conn,mock);
        active = check_active(board,seq,version);
        publish(folder,'tx_ready.txt',sid);
    end
    publish(folder,[name '.ack'],feedback(sid,startUs,seq));
    if string(q.op)=="freeze", break, end
    step = step+1;
    idle = tic;
end
% Keep the same table active across VIO setup and the entire measurement.
timer = tic;
permit = fullfile(folder,'rx_armed.txt');
while ~isfile(permit)
    if isfile(fullfile(folder,'cancel.txt')), return, end
    assert(toc(timer)<140,'bench:OeoTimeout','Missing live-arm confirmation.');
    pause(0.1);
    check_active(board,seq,version);
end
assert(strtrim(string(fileread(permit)))==sid,'bench:OeoSid','Stale RX confirmation.');
first = check_active(board,seq,version);
timer = tic;
while toc(timer)<5.2
    if isfile(fullfile(folder,'cancel.txt')), return, end
    pause(0.10);
    check_active(board,seq,version);
end
last = check_active(board,seq,version);
cycles = mod(double(last.completedCount)-double(first.completedCount),2^32);
assert(cycles>=152,'bench:OeoCycles','DDS completed fewer than 152 cycles after arm.');
finalRef = check_clock(conn,mock);
record = struct('sid',sid,'mock',mock,'startUs',startUs,'seq',seq,'version',version, ...
    'waveform',plan.waveform,'segmentStartsUs',table(1,:), ...
    'imageCrc32',imageCrc,'shapeStatus',shape,'singleStatus',mode, ...
    'before',active,'armed',first,'after',last,'cyclesAfterArm',cycles, ...
    'clock',ref,'finalClock',finalRef,'scpiLog',conn.getLog());
publish(folder,'tx_cycle.json',jsonencode(record));
clear cleanup
assert(isfile(fullfile(folder,'stopped.txt')),'bench:OeoStop','Output shutdown unconfirmed.');
end

function state = wait_active(board,seq,version)
%WAIT_ACTIVE 等待新表跨过至少一个完整的循环。
% 功能说明：旧表仍可能在播，不能把提交 ACK 当作起播。
% 输入参数：board 为客户端，seq 和 version 为标量序号。
% 输出参数：state 为已生效表的状态。
timer = tic;
first = [];
while toc(timer)<2
    state = board.burstStatus();
    check_mode(state);
    assert(state.version==version,'bench:OeoVersion','Configuration changed.');
    if state.busy && state.lastStartedSequence==seq && ~state.dataPending
        if isempty(first), first = state.completedCount; end
        if mod(double(state.completedCount)-double(first),2^32)>=2, return, end
    end
    pause(0.01);
end
error('bench:OeoStart','Check B12, .1 cyclic table and reference clock.');
end

function state = check_active(board,seq,version)
%CHECK_ACTIVE 核对板上循环配置和表号。
% 功能说明：重复 B12 可挂起，只有新表和触发同时就绪才切换。
% 输入参数：board 为客户端，seq 和 version 为锁定值。
% 输出参数：state 为状态快照。
state = board.burstStatus();
check_mode(state);
assert(state.busy && state.version==version && ~state.dataPending && state.lastStartedSequence==seq, ...
    'bench:OeoChanged','DDS stopped or table changed.');
end

function check_mode(state)
%CHECK_MODE 仅接纳支持扩展 SET_BURST 的逐行时延循环固件。
% 功能说明：核对静默时间和行数。
% 输入参数：state 为板端状态结构。
% 输出参数：无。
assert(state.enabled && state.cyclic && ~state.motion && state.silenceMs==1 && state.subframes==32, ...
    'bench:OeoMode','Expected extended SET_BURST, 1 ms quiet and 32 rows.');
end

function ref = check_clock(conn,mock)
%CHECK_CLOCK 只读核对 M8195A 外参考输入、分频和频率告警。
% 功能说明：不改写参考源。
% 输入参数：conn 为仪器连接，mock 为模拟标志。
% 输出参数：ref 为读回的配置。
if mock, ref = struct('simulated',true); return, end
ref = struct('input',strip(string(conn.query(':ROSC:SOUR?'))), ...
    'hz',str2double(conn.query(':ROSC:FREQ?')), ...
    'output',strip(string(conn.query(':OUTP:ROSC:SOUR?'))), ...
    'div1',str2double(conn.query(':OUTP:ROSC:RCD1?')), ...
    'div2',str2double(conn.query(':OUTP:ROSC:RCD2?')), ...
    'warning',str2double(conn.query(':STAT:QUES:FREQ:COND?')), ...
    'sampleHz',str2double(conn.query(':FREQ:RAST?')));
assert(startsWith(upper(ref.input),"EXT") && startsWith(upper(ref.output),"EXT") && ...
    abs(ref.hz-1e7)<1 && ref.div1==1 && ref.div2==1 && ref.warning==0 && ...
    abs(ref.sampleHz-64e9)<1 && ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
    'bench:OeoClock','Check external 10 MHz, REF OUT external /1 /1, 64 GSa/s and SCPI errors.');
end

function text = feedback(sid,startUs,seq)
%FEEDBACK 反馈已激活的时延。
% 功能说明：格式化实际量化的本振起点。
% 输入参数：sid 会话号、startUs 起点（µs）、seq 表号。
% 输出参数：text 为单行文本。
text = sprintf('%s StartUs=%.4f Sequence=%u',sid,startUs,seq);
end

function publish(folder,name,text)
%PUBLISH 发布单次消息。
% 功能说明：先写临时文件再改名。
% 输入参数：folder 目录、name 文件名、text 内容。
% 输出参数：无。
path = fullfile(folder,name);
assert(~isfile(path),'bench:OeoExists','Existing file %s',path);
fid = fopen([path '.tmp'],'w','n','UTF-8');
assert(fid>=0,'bench:OeoWrite','Cannot open %s',path);
closer = onCleanup(@()fclose(fid));
fprintf(fid,'%s',text);
clear closer
movefile([path '.tmp'],path);
end

function stop_dds(board)
%STOP_DDS 关闭循环并核对 .1 状态。
% 功能说明：清队列后确认已经撤防并空闲。
% 输入参数：board 为客户端。
% 输出参数：无。
board.clearQueue();
state = board.status();
assert(~state.busy && ~state.armed,'bench:OeoShutdown','Check .1 output immediately.');
end

function safe_stop(board,conn,folder,sid)
%SAFE_STOP 分别停机，全部成功才写记录。
% 功能说明：单端失联时继续尝试另一端。
% 输入参数：board 和 conn 为两端连接、folder 为路径、sid 为会话号。
% 输出参数：无。
ok = true;
try
    stop_dds(board);
catch cause
    warning('bench:OeoDdsStop','Check .1 manually: %s',cause.message);
    ok = false;
end
try
    hil_awg_stop(conn);
catch cause
    warning('bench:OeoAwgStop','Check AWG manually: %s',cause.message);
    ok = false;
end
if ok, publish(folder,'stopped.txt',sid); end
end
