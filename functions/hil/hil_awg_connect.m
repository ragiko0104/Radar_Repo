function awgConn = hil_awg_connect(hilCfg)
%HIL_AWG_CONNECT 建立 M8195A 的 VISA 或内存模拟连接。
%
% 功能说明：
%   每个连接独立管理 VISA 会话、SCPI 日志和模拟段内存。二进制消息
%   将命令、IEEE 488.2 长度头、低字节在先的载荷和 LF 一次写出。
%
% 输入参数：
%   hilCfg - 1×1 struct，使用 awg.visaAddress 或 ipAddress、timeoutSec (s)
%            及 useMock。显式 VISA 地址优先。
%
% 输出参数：
%   awgConn - 1×1 struct，含 visaAddress、writeLine(cmd)、query(cmd)、
%             writeBinblock(prefix,data)、getLog() 和 close()。data 为有符号
%             int8/int16 向量。Mock 另提供 enqueueError(reply) 和 snapshot()。
%             快照含段长、逐块采样偏移/字节数/字节和，以及按设备偏移重组的
%             segmentBytes。超过 16 MiB 的模拟段仅保留逐块摘要。

cfg = hilCfg.awg;
addr = strip(string(cfg.visaAddress));
if strlength(addr) == 0
    mustBeNonzeroLengthText(cfg.ipAddress);
    addr = "TCPIP0::" + strip(string(cfg.ipAddress)) + "::inst0::INSTR";
end
validateattributes(cfg.timeoutSec, {'numeric'}, {'scalar','real','positive','finite'});
validateattributes(cfg.useMock, {'logical','numeric'}, {'scalar','binary'});
mock = logical(cfg.useMock);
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
segmentSamples = 0;
sampleBytes = 1;
segmentBytes = uint8.empty(0,1);
blocks = struct('offsetSamples', {}, 'numBytes', {}, 'byteSum', {});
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
        cmd = upper(string(cmd));
        if startsWith(cmd, ":INST:DACM ")
            sampleBytes = 1 + double(endsWith(cmd, " MARK"));
        elseif cmd == ":TRACE1:DELETE 1"
            segmentSamples = 0;
            segmentBytes = uint8.empty(0,1);
            blocks = blocks([]);
        elseif startsWith(cmd, ":TRACE1:DEFINE 1,")
            segmentSamples = str2double(extractAfter(cmd, ","));
            validateattributes(segmentSamples, {'double'}, {'scalar','integer','positive','finite'});
            if segmentSamples * sampleBytes <= 16 * 1024^2
                segmentBytes = zeros(segmentSamples * sampleBytes, 1, 'uint8');
            else
                segmentBytes = uint8.empty(0,1);
            end
        end
    end

    function reply = query(cmd)
        record(cmd);
        if ~mock
            reply = strip(writeread(device, cmd));
        elseif strcmpi(cmd, '*OPC?')
            reply = "1";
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
        token = regexp(char(prefix), '^:TRACe1:DATA 1,(\d+),$', 'tokens','once','ignorecase');
        if isempty(token)
            error('hil:AwgMockBlock', '无效的段写入前缀 %s。', prefix);
        end
        offset = str2double(token{1});
        if nBytes ~= numel(data)*sampleBytes || offset+numel(data) > segmentSamples || ...
                mod(offset,512) ~= 0 || mod(numel(data),256) ~= 0
            error('hil:AwgMockBlock', '段写入的点数、对齐、范围或 DAC 格式错误。');
        end
        if ~isempty(segmentBytes)
            firstByte = offset * sampleBytes + 1;
            segmentBytes(firstByte:firstByte+nBytes-1) = payload;
        end
        blocks(end+1) = struct('offsetSamples',offset,'numBytes',nBytes,'byteSum',sum(payload));
    end

    function enqueue_error(reply)
        errors(end+1,1) = string(reply);
    end

    function state = snapshot()
        state = struct('segmentSamples',segmentSamples,'segmentBytes',segmentBytes, ...
            'blocks',blocks,'scpiLog',scpiLog);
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
