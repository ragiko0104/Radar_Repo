function uploadInfo = hil_awg_stream_upload(awgConn, stream, hilCfg, options)
%HIL_AWG_STREAM_UPLOAD 将实数波形流写入 M8195A 单段 ARB 或逐帧 Sequence。
%
% 功能说明：
%   按 Phase 1 的采样偏移生成 Marker。每个源块仅求值一次，源块边界
%   未对齐时至多保留 511 个尾点。扩展内存写偏移需为偶数个 256 点向量，
%   因此非末块以 512 点为步长，256 点的传输设置合并为 512 点。Sequence
%   按 frames.offsetSamples 切段，保留流的全局幅度和 Marker，段内偏移归零。
%
% 输入参数：
%   awgConn - 1×1 struct，hil_awg_connect 返回的连接。
%   stream  - 标量结构或对象，含 plan、numChunks 和 getChunk(k)，后者
%             返回实数向量、零基偏移和长度（点）。peakScale 可省略。
%             packedInt16 为 true 时接收缓存中的双标记 int16 字，不再量化。
%   hilCfg  - 1×1 struct，使用 tx.fsAwgHz 和 awg 设置。amplitudeVpp 和
%             offsetV 的三个元素依次对应 CH1、CH3、CH4，单位 V。
%   options - 可选标量结构，progressFcn(k,numChunks) 在每个源块后调用。
%             playbackMode 默认 "arb"，可选 "sequence"。sequenceLoopMode
%             默认 "continuous"，"single" 在启动后发送一次软件触发。
%             sequenceEntries 可选，K 元 struct 向量，segId 为一基段号，
%             segLoop 为 1 至 2^32-1 的段循环次数，默认每段依次播放一次。
%             prepareMarkersOnly 默认 false。为 true 时仅使能 CH3/CH4，
%             保持 CH1 关闭，连续序列由调用方另行启动。
%
% 输出参数：
%   uploadInfo - 标量结构，含采样点数、纯载荷字节数、源块及传输块数、
%                格式、Marker 模式、时钟 (Hz)、peakScale（缺省 NaN）、
%                耗时 (s)、SCPI 字符串列向量、playbackMode、sequenceLoopMode、
%                segmentCount、segmentLengths (1×K 点数) 和 sequenceTable 表项。

if nargin < 4 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
% prepareMarkersOnly stages CH3/CH4 with CH1 disabled. The caller owns INIT.
prepareMarkersOnly = isfield(options,'prepareMarkersOnly') && options.prepareMarkersOnly;
if ~isfield(options,'playbackMode'), options.playbackMode = "arb"; end
if ~isfield(options,'sequenceLoopMode'), options.sequenceLoopMode = "continuous"; end
mustBeTextScalar(options.playbackMode);
mustBeTextScalar(options.sequenceLoopMode);
playbackMode = lower(string(options.playbackMode));
loopMode = lower(string(options.sequenceLoopMode));
mustBeMember(playbackMode,["arb","sequence"]);
mustBeMember(loopMode,["continuous","single"]);
sequence = playbackMode == "sequence";
progress = [];
if isfield(options,'progressFcn') && ~isempty(options.progressFcn)
    validateattributes(options.progressFcn, {'function_handle'}, {'scalar'});
    progress = options.progressFcn;
end
cfg = hilCfg.awg;
mode = string(cfg.markerMode);
mustBeMember(mode, ["none","ch3","ch3_ch4"]);
marker = mode ~= "none";
if prepareMarkersOnly
    assert(sequence && mode=="ch3_ch4" && loopMode=="continuous" && ...
        isstruct(stream) && isfield(stream,'packedInt16') && stream.packedInt16, ...
        'hil:MarkerPrepare','Expected a packed continuous two-marker sequence.');
end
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
edges = [0 total];
sequenceTable = struct('idx',{},'ctrl',{},'segId',{},'segLoop',{});
if sequence
    assert(isfield(plan,'frames') && ~isempty(plan.frames),'hil:AwgFrames','Sequence 需要逐帧计划。');
    if isstruct(plan.frames) && ~isscalar(plan.frames)
        plan.frames = struct2table(plan.frames(:));
    end
    assert((istable(plan.frames) && ismember('offsetSamples',plan.frames.Properties.VariableNames)) || ...
        isfield(plan.frames,'offsetSamples'),'hil:AwgFrames','逐帧计划缺少 offsetSamples。');
    starts = plan.frames.offsetSamples;
    validateattributes(starts,{'numeric'},{'vector','nonempty','integer','increasing','<',total});
    edges = [double(starts(:).') total];
    assert(edges(1)==0 && all(mod(edges,256)==0),'hil:AwgAlignment', ...
        'Sequence 首帧须从零开始，逐段长度须为 256 点的整数倍。');
end
segmentLengths = diff(edges);
segmentCount = numel(segmentLengths);
if sequence
    sequenceTable = plan_sequence(segmentCount,options);
elseif isfield(options,'sequenceEntries') && ~isempty(options.sequenceEntries)
    error('hil:AwgSequence','sequenceEntries 仅适用于 Sequence。');
end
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
if sequence
    awgConn.writeLine(':TRAC1:DEL:ALL');
    check_error(awgConn,false);
else
    % 同一连接沿用已记录的模式。跨 VISA 会话需回读，以免遗留的 STS
    % 占用后续 ARB 所需内存。只在退出序列时一次性释放各段。
    lastFunction = find(startsWith(previous,":FUNC1:MODE "),1,'last');
    priorMode = "ARB";
    if ~isempty(lastFunction)
        priorMode = extractAfter(previous(lastFunction),":FUNC1:MODE ");
    elseif isfield(cfg,'useMock') && ~cfg.useMock && ~isfield(awgConn,'snapshot')
        priorMode = upper(strip(string(awgConn.query(':FUNC1:MODE?'))));
    end
    if ismember(priorMode,["STS","STSC"])
        awgConn.writeLine(':FUNC1:MODE ARB');
        awgConn.writeLine(':TRAC1:DEL:ALL');
        check_error(awgConn,false);
    else
        awgConn.writeLine(':TRACe1:DELete 1');
        check_error(awgConn, true);
    end
    awgConn.writeLine(sprintf(':TRACe1:DEFine 1,%d',total));
    check_error(awgConn, false);
end

nextSample = 0;
pending = zeros(0,1,dataFormat);
numBlocks = 0;
bytesSent = 0;
packed = isstruct(stream) && isfield(stream,'packedInt16') && stream.packedInt16;
wire = struct('edges',edges,'sequence',sequence,'limit',wireStep,'width',bytesPerSample,'packed',packed);
for k = 1:stream.numChunks
    [nextSample,pending,nBlocks,nBytes] = write_chunk(awgConn,stream,plan,k,hilCfg, ...
        nextSample,pending,wire);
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
if sequence
    configure_sequence(awgConn,sequenceTable,loopMode);
    handshake(awgConn);
else
    awgConn.writeLine(':TRACe1:SELect 1');
    if packed
        awgConn.writeLine(':FUNC1:MODE ARB');
        if loopMode == "continuous"
            awgConn.writeLine(':INIT:CONT ON');
        else
            awgConn.writeLine(':INIT:CONT OFF');
        end
    end
end
channels = [1 3 4];
active = channels(1:1+double(marker)+double(mode=="ch3_ch4"));
try
    for idx = 1:numel(active)
        ch = active(idx);
        if prepareMarkersOnly && ch==1, continue, end
        awgConn.writeLine(sprintf(':VOLTage%d:AMPLitude %.15g',ch,cfg.amplitudeVpp(idx)));
        awgConn.writeLine(sprintf(':VOLTage%d:OFFSet %.15g',ch,cfg.offsetV(idx)));
        awgConn.writeLine(sprintf(':OUTPut%d ON',ch));
    end
    if mode == "ch3"
        awgConn.writeLine(':OUTPut4 OFF');
    end
    if ~prepareMarkersOnly
        awgConn.writeLine(':INIT:IMM');
    end
    if sequence && loopMode == "single"
        awgConn.writeLine(':TRIG:BEG');
    end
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
    'peakScale',peakScale,'elapsedSec',toc(timer),'scpiLog',log(firstLog:end), ...
    'playbackMode',playbackMode,'sequenceLoopMode',loopMode,'segmentCount',segmentCount, ...
    'segmentLengths',segmentLengths,'sequenceTable',sequenceTable);
end

function entries = plan_sequence(segmentCount,options)
%PLAN_SEQUENCE 在修改仪器状态前校验段引用并生成控制字。
% 功能说明：默认每个物理段播放一次，允许重用和重复播放。单项合并全部标志。
% 输入参数：segmentCount 为正整数段数，options 为可含 sequenceEntries 的标量结构。
% 输出参数：entries 为 1×K struct，记录零基序号、控制字、一基段号和段循环次数。
assert(segmentCount<=524288,'hil:AwgSequence','物理段数超过 524288。');
if isfield(options,'sequenceEntries') && ~isempty(options.sequenceEntries)
    refs = options.sequenceEntries;
    assert(isstruct(refs) && isvector(refs) && numel(refs)<=524288 && ...
        all(isfield(refs,{'segId','segLoop'})),'hil:AwgSequence','序列表项格式错误或超过 524288 项。');
    ids = [refs.segId];
    loops = [refs.segLoop];
    validateattributes(ids,{'numeric'},{'row','real','integer','positive','<=',segmentCount,'numel',numel(refs)});
    validateattributes(loops,{'numeric'},{'row','real','integer','positive','<',2^32,'numel',numel(refs)});
else
    ids = 1:segmentCount;
    loops = ones(1,segmentCount);
end
entries = struct('idx',num2cell(0:numel(ids)-1),'ctrl',hex2dec('01000000'), ...
    'segId',num2cell(double(ids)),'segLoop',num2cell(double(loops)));
entries(1).ctrl = bitor(entries(1).ctrl,hex2dec('10000000'));
entries(end).ctrl = bitor(entries(end).ctrl,hex2dec('60000000'));
end

function configure_sequence(conn,entries,loopMode)
%CONFIGURE_SEQUENCE 写入带双标记使能位的简单序列。
% 功能说明：序列循环字段固定为 1，每项独立指定段循环次数。
% 输入参数：conn 为连接，entries 为 1×K struct 表项，loopMode 为循环方式标量字符串。
% 输出参数：无。
conn.writeLine(':STAB:RES');
for k = 1:numel(entries)
    item = entries(k);
    conn.writeLine(sprintf(':STAB:DATA %d,%d,1,%d,%d,0,#hFFFFFFFF', ...
        item.idx,item.ctrl,item.segLoop,item.segId));
end
conn.writeLine(':STAB:SEQ:SEL 0');
conn.writeLine(':FUNC1:MODE STS');
if loopMode == "continuous"
    conn.writeLine(':INIT:CONT ON');
else
    conn.writeLine(':INIT:CONT OFF');
end
end

function [nextSample,tail,nBlocks,nBytes] = write_chunk(conn,stream,plan,k,cfg,nextSample,tail,wire)
%WRITE_CHUNK 按全局位置打包一次，按段内偏移分块写入。
% 功能说明：段尾可写 256 点，未到段尾时保留不满 512 点的尾部。
% 输入参数：conn、stream、plan、cfg 为连接、流、计划、配置，k 为块号，nextSample
%   为零基点偏移，tail 为上块余数，wire 含段边界、序列开关、块点数上限和每点字节数。
% 输出参数：下一块偏移、待写向量、本次写入块数和字节数。
[analog,offset,count] = stream.getChunk(k);
validateattributes(offset, {'numeric'}, {'scalar','integer','nonnegative','finite'});
validateattributes(count, {'numeric'}, {'scalar','integer','positive','finite'});
offset = double(offset);
count = double(count);
if offset ~= nextSample || count ~= numel(analog) || count > plan.totalSamplesAwg-offset
    error('hil:AwgStreamRange', '第 %d 块的偏移或长度与段内连续点数不符。',k);
end
if wire.packed
    data = analog;
    format = 'int16';
    validateattributes(data,{'int16'},{'vector'});
else
    [data,~,~,format] = hil_build_marker_chunk(analog,offset,plan,cfg);
end
if ~isa(tail,format)
    error('hil:AwgStreamFormat','第 %d 块的打包格式不符。',k);
end
first = offset-numel(tail);
if ~isempty(tail)
    data = [tail; data(:)];
end
nBlocks = 0;
nBytes = 0;
pos = 1;
edges = wire.edges;
id = find(edges<=first,1,'last');
while pos <= numel(data)
    remaining = edges(id+1)-first;
    n = min(remaining,min(wire.limit,numel(data)-pos+1));
    if n < remaining, n = n-mod(n,512); end
    if n == 0, break; end
    if wire.sequence && first == edges(id)
        % 只有真正发出首块才定义该段，跨块留下的零偏移尾点不会重复建段。
        conn.writeLine(sprintf(':TRAC1:DEF %d,%d',id,remaining));
        check_error(conn,false);
    end
    conn.writeBinblock(sprintf(':TRACe1:DATA %d,%d,',id,first-edges(id)),data(pos:pos+n-1));
    first = first+n;
    pos = pos+n;
    if n == remaining, id = id+1; end
    nBlocks = nBlocks+1;
    nBytes = nBytes+n*wire.width;
end
tail = reshape(data(pos:end),[],1);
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
