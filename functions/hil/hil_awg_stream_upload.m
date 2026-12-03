function uploadInfo = hil_awg_stream_upload(awgConn, stream, hilCfg, options)
%HIL_AWG_STREAM_UPLOAD 将实数波形流分块写入 M8195A 扩展内存段 1。
%
% 功能说明：
%   按 Phase 1 的采样偏移生成 Marker。每个源块仅求值一次，源块边界
%   未对齐时至多保留 511 个尾点。扩展内存写偏移需为偶数个 256 点向量，
%   因此非末块以 512 点为步长，256 点的传输设置合并为 512 点。
%
% 输入参数：
%   awgConn - 1×1 struct，hil_awg_connect 返回的连接。
%   stream  - 标量结构或对象，含 plan、numChunks 和 getChunk(k)，后者
%             返回实数向量、零基偏移和长度（点）。peakScale 可省略。
%   hilCfg  - 1×1 struct，使用 tx.fsAwgHz 和 awg 设置。amplitudeVpp 和
%             offsetV 的三个元素依次对应 CH1、CH3、CH4，单位 V。
%   options - 可选标量结构，progressFcn(k,numChunks) 在每个源块后调用。
%
% 输出参数：
%   uploadInfo - 标量结构，含采样点数、纯载荷字节数、源块及传输块数、
%                格式、Marker 模式、时钟 (Hz)、peakScale（缺省 NaN）、
%                耗时 (s) 和本次传输的 SCPI 字符串列向量。

if nargin < 4 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
progress = [];
if isfield(options,'progressFcn') && ~isempty(options.progressFcn)
    validateattributes(options.progressFcn, {'function_handle'}, {'scalar'});
    progress = options.progressFcn;
end
cfg = hilCfg.awg;
mode = string(cfg.markerMode);
mustBeMember(mode, ["none","ch3","ch3_ch4"]);
marker = mode ~= "none";
bytesPerSample = 1 + double(marker);
plan = stream.plan;
total = plan.totalSamplesAwg;
validateattributes(total, {'double'}, {'scalar','integer','positive','<=',flintmax});
validateattributes(stream.numChunks, {'numeric'}, {'scalar','integer','positive','<=',total});
if plan.fsAwgHz ~= 64e9 || hilCfg.tx.fsAwgHz ~= 64e9
    error('hil:AwgClock', '流和仪器必须使用 64 GSa/s 时钟。');
end
limit = cfg.binblockChunkSamples;
validateattributes(limit, {'double'}, {'scalar','integer','positive','<=',floor(999999999/bytesPerSample)});
if mod(total,256) ~= 0 || mod(limit,256) ~= 0
    error('hil:AwgAlignment', '扩展内存段和传输块上限必须为 256 点的整数倍。');
end
wireStep = max(512, 512*floor(limit/512));
validateattributes(cfg.amplitudeVpp, {'numeric'}, {'vector','numel',3,'positive','finite','real'});
validateattributes(cfg.offsetV, {'numeric'}, {'vector','numel',3,'finite','real'});
peakScale = NaN;
if (isstruct(stream) && isfield(stream,'peakScale')) || (isobject(stream) && isprop(stream,'peakScale'))
    peakScale = stream.peakScale;
end

timer = tic;
previous = awgConn.getLog();
firstLog = numel(previous)+1;
lastMode = find(startsWith(previous,":INST:DACM "),1,'last');
awgConn.writeLine(':OUTPut1 OFF');
if marker || (~isempty(lastMode) && previous(lastMode) == ":INST:DACM MARK")
    awgConn.writeLine(':OUTPut3 OFF');
    awgConn.writeLine(':OUTPut4 OFF');
end
awgConn.writeLine(':ABOR');
if marker
    awgConn.writeLine(':INST:DACM MARK');
    dataFormat = 'int16';
else
    awgConn.writeLine(':INST:DACM SING');
    dataFormat = 'int8';
end
awgConn.writeLine(':TRAC1:MMOD EXT');
awgConn.writeLine(':INST:MEM:EXT:RDIV DIV1');
awgConn.writeLine(':FREQ:RAST 64000000000');
awgConn.writeLine(':TRACe1:DELete 1');
check_error(awgConn, true);
awgConn.writeLine(sprintf(':TRACe1:DEFine 1,%d',total));
check_error(awgConn, false);

nextSample = 0;
pending = zeros(0,1,dataFormat);
numBlocks = 0;
bytesSent = 0;
for k = 1:stream.numChunks
    [nextSample,pending,nBlocks,nBytes] = write_chunk(awgConn,stream,k,hilCfg, ...
        nextSample,pending,wireStep,bytesPerSample);
    numBlocks = numBlocks + nBlocks;
    bytesSent = bytesSent + nBytes;
    if ~isempty(progress)
        progress(k,stream.numChunks);
    end
end
if nextSample ~= total || ~isempty(pending) || bytesSent ~= total*bytesPerSample
    error('hil:AwgStreamLength', '波形流和已声明的段长度不一致。');
end
handshake(awgConn);
awgConn.writeLine(':TRACe1:SELect 1');
channels = [1 3 4];
active = channels(1:1+double(marker)+double(mode=="ch3_ch4"));
try
    for idx = 1:numel(active)
        ch = active(idx);
        awgConn.writeLine(sprintf(':VOLTage%d:AMPLitude %.15g',ch,cfg.amplitudeVpp(idx)));
        awgConn.writeLine(sprintf(':VOLTage%d:OFFSet %.15g',ch,cfg.offsetV(idx)));
        awgConn.writeLine(sprintf(':OUTPut%d ON',ch));
    end
    if mode == "ch3"
        awgConn.writeLine(':OUTPut4 OFF');
    end
    awgConn.writeLine(':INIT:IMM');
    handshake(awgConn);
catch cause
    % 部分开启后出错也尝试停机，保留最初的异常及各清理异常。
    cleanup = [":ABOR", compose(":OUTPut%d OFF",active)];
    for cmd = cleanup
        try
            awgConn.writeLine(cmd);
        catch stopError
            cause = addCause(cause,stopError);
        end
    end
    rethrow(cause);
end
log = awgConn.getLog();
uploadInfo = struct('totalSamples',total,'totalBytesSent',bytesSent,'numChunks',stream.numChunks, ...
    'numBinblocks',numBlocks,'dataFormat',dataFormat,'markerMode',mode,'fsAwgHz',plan.fsAwgHz, ...
    'peakScale',peakScale,'elapsedSec',toc(timer),'scpiLog',log(firstLog:end));
end

function [nextSample,tail,nBlocks,nBytes] = write_chunk(conn,stream,k,cfg,nextSample,tail,limit,width)
[analog,offset,count] = stream.getChunk(k);
validateattributes(offset, {'numeric'}, {'scalar','integer','nonnegative','finite'});
validateattributes(count, {'numeric'}, {'scalar','integer','positive','finite'});
offset = double(offset);
count = double(count);
if offset ~= nextSample || count ~= numel(analog) || count > stream.plan.totalSamplesAwg-offset
    error('hil:AwgStreamRange', '第 %d 块的偏移或长度与段内连续点数不符。',k);
end
[data,~,~,format] = hil_build_marker_chunk(analog,offset,stream.plan,cfg);
if ~isa(tail,format)
    error('hil:AwgStreamFormat','第 %d 块的打包格式不符。',k);
end
first = offset-numel(tail);
if ~isempty(tail)
    data = [tail; data(:)];
end
aligned = numel(data);
if offset+count < stream.plan.totalSamplesAwg
    aligned = aligned-mod(aligned,512);
end
tail = reshape(data(aligned+1:end),[],1);
nBlocks = 0;
nBytes = 0;
for pos = 1:limit:aligned
    n = min(limit,aligned-pos+1);
    conn.writeBinblock(sprintf(':TRACe1:DATA 1,%d,',first+pos-1),data(pos:pos+n-1));
    nBlocks = nBlocks+1;
    nBytes = nBytes+n*width;
end
nextSample = offset+count;
end

function handshake(conn)
reply = conn.query('*OPC?');
if str2double(reply) ~= 1
    error('hil:AwgOpc', 'M8195A *OPC? 返回 %s。',reply);
end
check_error(conn,false);
end

function check_error(conn,allowMissingSegment)
reply = strip(string(conn.query(':SYST:ERR?')));
if ~isempty(regexp(reply,'^[+-]?0\s*,','once'))
    return
end
if allowMissingSegment && ~isempty(regexpi(reply, ...
        'segment[^,"]* (does not exist|not found|not defined|undefined)|undefined segment','once'))
    % 仅忽略段不存在这一条，后续排队错误仍须报告。
    check_error(conn,false);
    return
end
error('hil:AwgScpi','M8195A SCPI 错误：%s',reply);
end
