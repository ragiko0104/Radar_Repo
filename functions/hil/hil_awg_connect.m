function awgConn = hil_awg_connect(hilCfg)
%HIL_AWG_CONNECT 建立 M8195A 的 VISA 或内存模拟连接。
%
% 功能说明：
%   每个连接独立管理 VISA 会话、SCPI 日志和模拟段内存。二进制消息
%   将命令、IEEE 488.2 长度头、低字节在先的载荷和 LF 一次写出。
%
% 输入参数：
%   hilCfg - 1×1 struct，使用 awg.visaAddress 或 ipAddress、timeoutSec (s)
%            及 useMock。visaAddress 为空时使用 TCPIP0::<ip>::5025::SOCKET
%            （Raw Socket），显式地址优先，可指定 VXI-11 或 HiSLIP。
%            mockSegmentByteLimit 可选，为 Mock 每段保留原始字节的上限（默认 16 MiB）。
%
% 输出参数：
%   awgConn - 1×1 struct，含 visaAddress、writeLine(cmd)、query(cmd)、
%             writeBinblock(prefix,data)、getLog() 和 close()。data 为有符号
%             int8/int16 向量。Mock 另提供 enqueueError(reply) 和 snapshot()。
%             快照含段长、逐块采样偏移/字节数/字节和，以及按设备偏移重组的
%             segmentBytes。超过上限的模拟段仅保留逐块摘要。segments
%             按段保存上述字段，顶层仅映射段 1。sequenceTable 为按零基
%             idx 写入的表项，包含 ctrl、segId 和段循环次数 segLoop。
%             outputsEnabled 的下标为物理通道号。

cfg = hilCfg.awg;
addr = strip(string(cfg.visaAddress));
if strlength(addr) == 0
    mustBeNonzeroLengthText(cfg.ipAddress);
    addr = "TCPIP0::" + strip(string(cfg.ipAddress)) + "::5025::SOCKET";
end
validateattributes(cfg.timeoutSec, {'numeric'}, {'scalar','real','positive','finite'});
validateattributes(cfg.useMock, {'logical','numeric'}, {'scalar','binary'});
mock = logical(cfg.useMock);
mockLimit = 16*1024^2;
if mock && isfield(cfg,'mockSegmentByteLimit')
    validateattributes(cfg.mockSegmentByteLimit,{'numeric'},{'scalar','integer','nonnegative','finite'});
    mockLimit = cfg.mockSegmentByteLimit;
end
device = [];
if ~mock
    try
        device = visadev(addr);
        device.Timeout = cfg.timeoutSec;
        configureTerminator(device, "LF");
    catch cause
        error('hil:AwgConnect', 'M8195A 连接 %s 失败：%s', addr, cause.message);
    end
end
closed = false;
scpiLog = strings(0,1);
sampleBytes = 1;
emptySegment = struct('id',0,'segmentSamples',0,'segmentBytes',uint8.empty(0,1), ...
    'blocks',struct('offsetSamples',{},'numBytes',{},'byteSum',{}));
segments = emptySegment([]);
sequenceTable = struct('idx',{},'ctrl',{},'segId',{},'segLoop',{});
sequenceSelected = [];
functionMode = "ARB";
continuous = false;
outputsEnabled = false(1,4);
errors = strings(0,1);
awgConn = struct('visaAddress', addr, 'writeLine', @write_line, 'query', @query, ...
    'writeBinblock', @write_block, 'getLog', @get_log, 'close', @close_connection);
if mock
    awgConn.snapshot = @snapshot;
    awgConn.enqueueError = @enqueue_error;
end

    function record(cmd)
        if closed
            error('hil:AwgClosed', 'M8195A 连接已关闭。');
        end
        scpiLog(end+1,1) = string(cmd);
    end

    function write_line(cmd)
        record(cmd);
        if ~mock
            writeline(device, cmd);
            return
        end
        cmd = upper(strip(string(cmd)));
        cmd = replace(cmd,[":TRACE1","DEFINE ","DELETE ",":OUTPUT"], ...
            [":TRAC1","DEF ","DEL ",":OUTP"]);
        if startsWith(cmd, ":INST:DACM ")
            sampleBytes = 1 + double(endsWith(cmd, " MARK"));
        elseif cmd == ":TRAC1:DEL:ALL"
            segments = emptySegment([]);
        elseif startsWith(cmd,":TRAC1:DEL ")
            segments = segments([segments.id] ~= str2double(extractAfter(cmd," ")));
        elseif startsWith(cmd,":TRAC1:DEF ")
            args = str2double(split(extractAfter(cmd," "),","));
            validateattributes(args,{'double'},{'numel',2,'integer','positive','finite'});
            segment = emptySegment;
            segment.id = args(1);
            segment.segmentSamples = args(2);
            if args(2)*sampleBytes <= mockLimit
                segment.segmentBytes = zeros(args(2)*sampleBytes,1,'uint8');
            end
            slot = find([segments.id] == segment.id,1);
            if isempty(slot), slot = numel(segments)+1; end
            segments(slot) = segment;
        elseif startsWith(cmd,":FUNC1:MODE ")
            value = extractAfter(cmd," ");
            mustBeMember(value,["ARB","STS","STSC"]);
            functionMode = value;
        elseif cmd == ":STAB:RES"
            sequenceTable = sequenceTable([]);
            sequenceSelected = [];
        elseif startsWith(cmd,":STAB:DATA ")
            args = split(extractAfter(cmd," "),",");
            assert(numel(args)==7 && args(3)=="1" && ...
                args(6)=="0" && args(7)=="#HFFFFFFFF",'hil:AwgMockSequence','序列表项格式错误。');
            segLoop = str2double(args(4));
            validateattributes(segLoop,{'double'},{'real','scalar','integer','positive','<',2^32});
            values = str2double(args([1 2 5]));
            validateattributes(values,{'double'},{'integer','nonnegative','<',2^32});
            assert(ismember(values(3),[segments.id]),'hil:AwgMockSequence','序列表引用未定义段。');
            slot = find([sequenceTable.idx]==values(1),1);
            if isempty(slot), slot = numel(sequenceTable)+1; end
            sequenceTable(slot) = struct('idx',values(1),'ctrl',values(2),'segId',values(3),'segLoop',segLoop);
        elseif startsWith(cmd,":STAB:SEQ:SEL ")
            idx = str2double(extractAfter(cmd," "));
            assert(ismember(idx,[sequenceTable.idx]),'hil:AwgMockSequence','所选序列表项不存在。');
            sequenceSelected = idx;
        elseif startsWith(cmd,":INIT:CONT ")
            value = extractAfter(cmd," ");
            mustBeMember(value,["ON","OFF"]);
            continuous = value == "ON";
        elseif startsWith(cmd,":OUTP")
            ch = str2double(extractBetween(cmd,":OUTP"," "));
            validateattributes(ch,{'double'},{'scalar','integer','>=',1,'<=',4});
            value = extractAfter(cmd," ");
            mustBeMember(value,["ON","OFF"]);
            outputsEnabled(ch) = value == "ON";
        end
    end

    function reply = query(cmd)
        record(cmd);
        if ~mock
            reply = strip(writeread(device, cmd));
        elseif strcmpi(cmd, '*OPC?')
            reply = "1";
        elseif strcmpi(cmd, ':FUNC1:MODE?')
            reply = functionMode;
        elseif strcmpi(cmd, ':INIT:CONT?')
            reply = string(double(continuous));
        elseif strcmpi(cmd, ':TRAC1:CAT?')
            reply = "0,0";
            if ~isempty(segments)
                catalog = [[segments.id];[segments.segmentSamples]];
                reply = strjoin(compose("%d",catalog(:)),",");
            end
        elseif strcmpi(cmd, ':SYST:ERR?')
            reply = '0,"No error"';
            if ~isempty(errors)
                reply = errors(1);
                errors = errors(2:end,1);
            end
            reply = string(reply);
        else
            error('hil:AwgMockQuery', '模拟 M8195A 不支持查询 %s。', cmd);
        end
    end

    function write_block(prefix, data)
        validateattributes(data, {'int8','int16'}, {'vector','nonempty'});
        [~,~,endian] = computer;
        if endian == 'B'
            data = swapbytes(data);
        end
        payload = typecast(data(:), 'uint8');
        nBytes = numel(payload);
        digits = sprintf('%d', nBytes);
        if numel(digits) > 9
            error('hil:AwgBlockSize', '二进制块超过 IEEE 488.2 定长头的容量。');
        end
        header = sprintf('%s#%d%s', prefix, numel(digits), digits);
        record(header);
        if ~mock
            write(device, [uint8(header(:)); payload(:); uint8(10)], 'uint8');
            return
        end
        token = regexp(char(prefix), '^:TRACe?1:DATA (\d+),(\d+),$', 'tokens','once','ignorecase');
        if isempty(token)
            error('hil:AwgMockBlock', '无效的段写入前缀 %s。', prefix);
        end
        slot = find([segments.id]==str2double(token{1}),1);
        offset = str2double(token{2});
        if isempty(slot) || nBytes ~= numel(data)*sampleBytes || ...
                offset+numel(data) > segments(slot).segmentSamples || ...
                mod(offset,512) ~= 0 || mod(numel(data),256) ~= 0
            error('hil:AwgMockBlock', '段写入的点数、对齐、范围或 DAC 格式错误。');
        end
        if ~isempty(segments(slot).segmentBytes)
            firstByte = offset * sampleBytes + 1;
            segments(slot).segmentBytes(firstByte:firstByte+nBytes-1) = payload;
        end
        segments(slot).blocks(end+1) = struct('offsetSamples',offset,'numBytes',nBytes,'byteSum',sum(payload));
    end

    function enqueue_error(reply)
        errors(end+1,1) = string(reply);
    end

    function state = snapshot()
        one = segments([segments.id]==1);
        if isempty(one), one = emptySegment; end
        state = struct('segmentSamples',one.segmentSamples,'segmentBytes',one.segmentBytes, ...
            'blocks',one.blocks,'scpiLog',scpiLog,'segments',segments,'sequenceTable',sequenceTable, ...
            'sequenceSelected',sequenceSelected,'functionMode',functionMode, ...
            'continuous',continuous,'outputsEnabled',outputsEnabled);
    end

    function log = get_log()
        log = scpiLog;
    end

    function close_connection()
        closed = true;
        if ~isempty(device)
            delete(device);
            device = [];
        end
    end
end
