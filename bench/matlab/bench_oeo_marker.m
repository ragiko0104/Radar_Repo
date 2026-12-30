function info = bench_oeo_marker(action,awgIp)
%BENCH_OEO_MARKER 单独生成供示波器 AUX 使用的 1 kHz 标记。
%
% 功能说明：
%   只使用 M8195A CH3，不接收板卡触发或调用板卡客户端。启动会替换 AWG 波形，
%   CH3 正负端均会输出，现场须先隔离板卡。成功启动后保持连续输出，需显式停止。
% 输入参数：
%   action - 字符串标量，默认 mock。仅 start 和 stop 操作真实 AWG。
%   awgIp - 现场 AWG 的 IPv4 字符串标量，默认 192.168.1.4。
% 输出参数：
%   info - 标量结构，含周期、脉宽、序列表、读回状态或停止结果。
arguments
    action (1,1) string {mustBeMember(action,["mock","start","stop"])} = "mock"
    awgIp (1,1) string = "192.168.1.4"
end
mock = action=="mock";
cfg = struct('tx',struct('fsAwgHz',64e9),'awg',struct('ipAddress',awgIp, ...
    'visaAddress',"",'timeoutSec',20,'useMock',mock,'markerMode',"ch3", ...
    'amplitudeVpp',[0.5 0.8 1],'offsetV',[0 0.4 0.5],'binblockChunkSamples',640000));
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
if ~mock
    assert(contains(upper(string(conn.query('*IDN?'))),"M8195A"),'oeo:Model','请核对 AWG 型号。');
end
if action=="stop"
    info = hil_awg_stop(conn);
    assert(str2double(conn.query(':OUTP3?'))==0,'oeo:Stop','请在面板确认已关闭 CH3。');
    fprintf('AWG_CH3_STOPPED\n');
    return
end
if ~mock, verify_clock(conn); end
n = 640000;
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',2*n,'frames',struct('offsetSamples',[0 n]));
stream = struct('plan',plan,'numChunks',2,'packedInt16',true,'getChunk',@marker_block);
entries = struct('segId',{1,2},'segLoop',{1,99});
options = struct('playbackMode',"sequence",'sequenceLoopMode',"continuous", ...
    'sequenceEntries',entries,'prepareMarkersOnly',true);
try
    upload = hil_awg_stream_upload(conn,stream,cfg,options);
    assert(str2double(conn.query(':INIT:CONT?'))==1 && strcmpi(strip(conn.query(':FUNC1:MODE?')),'STS'));
    if ~mock
        verify_clock(conn);
        assert(str2double(conn.query(':OUTP1?'))==0 && str2double(conn.query(':OUTP4?'))==0 && ...
            str2double(conn.query(':OUTP3?'))==1,'oeo:Outputs','检查输出通道使能。');
    end
    conn.writeLine(':INIT:IMM');
    assert(str2double(conn.query('*OPC?'))==1 && ...
        ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')));
    info = struct('mock',mock,'periodUs',1000,'widthUs',1,'upload',upload,'scpiLog',conn.getLog());
    if mock
        snap = conn.snapshot();
        words = typecast(snap.segments(1).segmentBytes,'int16');
        expected = zeros(n,1,'int16');
        expected(320001:384000) = 256;
        assert(isequal(words(:),expected) && ~any(snap.segments(2).segmentBytes));
        assert(isequal(snap.outputsEnabled,logical([0 0 1 0])) && snap.continuous);
        assert(isequal([snap.sequenceTable.segId],[1 2]) && isequal([snap.sequenceTable.segLoop],[1 99]));
        assert(sum(upload.segmentLengths.*[snap.sequenceTable.segLoop])==64000000);
        assert(sum(snap.scpiLog==":INIT:IMM")==1 && ~any(matches(upper(snap.scpiLog), ...
            [":OUTPUT1 ON",":OUTPUT4 ON",":OUTP1 ON",":OUTP4 ON"])));
        hil_awg_stop(conn);
        assert(~any(conn.snapshot().outputsEnabled));
        fprintf('MOCK_CH3_OK 1 ms / 1 us, CH1 CH4 off\n');
    else
        fprintf('AWG_CH3_RUNNING 1 ms / 1 us. End with bench_oeo_marker("stop").\n');
    end
catch cause
    try
        hil_awg_stop(conn);
    catch shutdown
        cause = addCause(cause,shutdown);
    end
    rethrow(cause)
end
end

function [data,offset,n] = marker_block(k)
%MARKER_BLOCK 生成十微秒的 CH3 标记段或静默段。
% 功能说明：第一段第 5 µs 至第 6 µs 置位，第二段全零。
% 输入参数：k 为一基段号。
% 输出参数：data 为 int16 列，offset 和 n 为零基偏移与点数。
n = 640000;
offset = (k-1)*n;
data = zeros(n,1,'int16');
if k==1, data(320001:384000) = 256; end
end

function verify_clock(conn)
%VERIFY_CLOCK 核对 AWG 参考源，不修改时钟树。
% 功能说明：核对外部 10 MHz、REF OUT 外参考直通及采样率。
% 输入参数：conn 为已连接的 M8195A。
% 输出参数：无。
assert(startsWith(upper(strip(string(conn.query(':ROSC:SOUR?')))),"EXT") && ...
    abs(str2double(conn.query(':ROSC:FREQ?'))-1e7)<1 && ...
    startsWith(upper(strip(string(conn.query(':OUTP:ROSC:SOUR?')))),"EXT") && ...
    str2double(conn.query(':OUTP:ROSC:RCD1?'))==1 && str2double(conn.query(':OUTP:ROSC:RCD2?'))==1 && ...
    str2double(conn.query(':STAT:QUES:FREQ:COND?'))==0 && ...
    abs(str2double(conn.query(':FREQ:RAST?'))-64e9)<1 && ...
    ~isempty(regexp(char(conn.query(':SYST:ERR?')),'^[+-]?0\s*,','once')), ...
    'oeo:Ref','检查 AWG 外部参考 10 MHz、REF OUT 外参考 /1 /1、64 GSa/s 和状态。');
end
