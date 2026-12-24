function dsoConn = hil_dso_connect(hilCfg, mockWaveform)
%HIL_DSO_CONNECT 建立 UXR 的 LAN VISA 会话或带 BYTE/WORD 波形的内存模拟器。
%
% 功能说明：
%   真实会话和模拟器提供相同的文本和字节读取接口。模拟器保留输入记录
%   的采样间隔和点数，按每次 DATA? 的起点与点数生成定长块及 LF。
%   模拟器默认对 :ADER? 和 :PDER? 均返回 +1，表示采集和处理已完成。
%   RTIM 下每次 :SINGle 选取下一列，重新设置模式后从首列开始，单列可复用。
%
% 输入参数：
%   hilCfg       - 1×1 struct，使用 dso 的 visaAddress 或 ipAddress 与
%                  interface（inst0/hislip0）、timeoutSec (s)、useMock。
%   mockWaveform - 可选 1×1 struct。voltageV 为实数向量或 M×N 分段矩阵 (V)，
%                  segments 可为 M×N 电压矩阵 (V)，或含 N 段等长向量或
%                  voltageV 结构的元胞数组。
%                  segmentTimestampsSec 为 N 个时间戳 (s)，默认从 0 起间隔 33.2 ms。
%                  xinc (s)、xorg (s)、xref (点)、yinc (V/码)、yorg (V)、
%                  yref (码) 可直接给出，也可置于 preamble 子结构。
%                  默认 1024 点零电压，xinc 为配置采样周期。WORD 默认 1 mV/码，
%                  BYTE 未指定 yinc 时自适应满幅，量化范围为 [-127,127]。
%
% 输出参数：
%   dsoConn - 1×1 struct，含 visaAddress、writeLine(cmd)、query(cmd)、
%             readBytes(n)、getLog()、close()；字节读取返回 uint8 列向量。

cfg = hilCfg.dso;
addr = strip(string(cfg.visaAddress));
if strlength(addr) == 0
    mustBeMember(cfg.interface, ["inst0","hislip0"]);
    mustBeNonzeroLengthText(cfg.ipAddress);
    addr = "TCPIP0::" + strip(string(cfg.ipAddress)) + "::" + cfg.interface + "::INSTR";
end
validateattributes(cfg.timeoutSec, {'numeric'}, {'scalar','real','positive','finite'});
validateattributes(cfg.useMock, {'logical','numeric'}, {'scalar','binary'});
mock = logical(cfg.useMock);
device = [];
if mock
    if nargin < 2 || isempty(mockWaveform)
        mockWaveform = struct('voltageV',zeros(1024,1));
    end
    volts = mock_segments(mockWaveform,cfg);
    timestamps = [];
    if isfield(mockWaveform,'segmentTimestampsSec')
        timestamps = mockWaveform.segmentTimestampsSec;
        validateattributes(timestamps,{'numeric'},{'real','finite','vector','nonempty'});
    end
    mode = "RTIM";
    segmentCount = size(volts,2);
    segmentIndex = 1;
    rtimShots = 0;
    segmentAll = "OFF";
    format = "WORD";
    [cal,preText] = mock_preamble(mockWaveform,cfg.sampleRateHz,volts,format);
else
    try
        device = visadev(addr);
        device.Timeout = cfg.timeoutSec;
        configureTerminator(device, "LF");
    catch cause
        error('hil:DsoConnect','UXR 连接 %s 失败：%s',addr,cause.message);
    end
end
closed = false;
scpiLog = strings(0,1);
response = uint8.empty(0,1);
cursor = 1;
edgeSource = "AUX";
dsoConn = struct('visaAddress',addr,'writeLine',@write_line,'query',@query, ...
    'readBytes',@read_bytes,'getLog',@get_log,'close',@close_connection);

    function check_open()
        if closed
            error('hil:DsoClosed','UXR 连接已关闭。');
        end
    end

    function write_line(cmd)
        check_open();
        scpiLog(end+1,1) = string(cmd);
        if ~mock
            writeline(device,cmd);
            return
        end
        cmd = upper(string(cmd));
        if ~isempty(response)
            error('hil:DsoMockUnread','上一条 UXR 块响应尚未读完。');
        end
        if startsWith(cmd,":TRIGGER:EDGE:SOURCE ")
            edgeSource = extractAfter(cmd," ");
        elseif startsWith(cmd,":ACQUIRE:MODE ")
            mode = strip(extractAfter(cmd," "));
            mustBeMember(mode,["RTIM","SEGMENTED","SEGM"]);
            if mode == "SEGMENTED", mode = "SEGM"; end
            segmentIndex = 1;
            rtimShots = 0;
        elseif cmd == ":SINGLE" && mode == "RTIM" && size(volts,2) > 1
            assert(rtimShots < size(volts,2),'hil:DsoMockRange','模拟波形不足 %d 帧。',rtimShots+1);
            rtimShots = rtimShots+1;
            segmentIndex = rtimShots;
        elseif startsWith(cmd,":ACQUIRE:SEGMENTED:COUNT ")
            segmentCount = str2double(extractAfter(cmd," "));
            validateattributes(segmentCount,{'double'},{'scalar','positive','integer','finite'});
            assert(size(volts,2) == 1 || size(volts,2) >= segmentCount, ...
                'hil:DsoMockRange','模拟波形不足 %d 段。',segmentCount);
            assert(isempty(timestamps) || numel(timestamps) >= segmentCount, ...
                'hil:DsoMockRange','模拟时间戳不足 %d 个。',segmentCount);
            segmentIndex = 1;
        elseif startsWith(cmd,":ACQUIRE:SEGMENTED:INDEX ")
            idx = str2double(extractAfter(cmd," "));
            validateattributes(idx,{'double'},{'scalar','integer','positive','<=',segmentCount});
            segmentIndex = idx;
        elseif startsWith(cmd,":WAVEFORM:SEGMENTED:ALL ")
            segmentAll = strip(extractAfter(cmd," "));
            mustBeMember(segmentAll,["ON","OFF"]);
        elseif startsWith(cmd,":WAVEFORM:FORMAT ")
            requested = strip(extractAfter(cmd," "));
            mustBeMember(requested,["BYTE","WORD"]);
            if requested ~= format
                format = requested;
                [cal,preText] = mock_preamble(mockWaveform,cfg.sampleRateHz,volts,format);
            end
        elseif startsWith(cmd,":WAVEFORM:DATA?")
            args = regexp(char(cmd),'^:WAVEFORM:DATA\?\s+(\d+)\s*,\s*(\d+)$','tokens','once');
            if isempty(args)
                error('hil:DsoMockRange','DATA? 需要从 1 起算的起点和点数。');
            end
            first = str2double(args{1});
            count = str2double(args{2});
            if first < 1 || count < 1 || first+count-1 > size(volts,1)
                error('hil:DsoMockRange','DATA? 请求超出模拟记录。');
            end
            % 只有一列时允许重复使用同一段，便于测试默认零波形。
            column = min(segmentIndex,size(volts,2));
            v = double(volts(first:first+count-1,column));
            codes = round((v-cal.yorg)./cal.yinc + cal.yref);
            if format == "BYTE"
                payload = typecast(int8(max(-127,min(127,codes(:)))),'uint8');
            else
                u = typecast(int16(codes(:)),'uint16');
                payload = zeros(2*count,1,'uint8');
                payload(1:2:end) = uint8(bitand(u,255));
                payload(2:2:end) = uint8(bitshift(u,-8));
            end
            header = sprintf('#9%09d',numel(payload));
            response = [uint8(header(:)); payload; uint8(10)];
            cursor = 1;
        end
    end

    function reply = query(cmd)
        check_open();
        scpiLog(end+1,1) = string(cmd);
        if ~mock
            reply = strip(writeread(device,cmd));
            return
        end
        if ~isempty(response)
            error('hil:DsoMockUnread','上一条 UXR 块响应尚未读完。');
        end
        switch upper(string(cmd))
            case "*OPC?"
                reply = "1";
            case {":ADER?",":PDER?"}
                reply = "+1";
            case ":SYST:ERR?"
                reply = "0,""No error""";
            case ":ACQUIRE:MODE?"
                reply = mode;
            case ":ACQUIRE:SEGMENTED:COUNT?"
                reply = string(segmentCount);
            case ":ACQUIRE:SEGMENTED:INDEX?"
                reply = string(segmentIndex);
            case ":WAVEFORM:SEGMENTED:ALL?"
                reply = segmentAll;
            case ":WAVEFORM:SEGMENTED:TTAG?"
                tag = (segmentIndex-1)*0.0332;
                if ~isempty(timestamps), tag = timestamps(segmentIndex); end
                reply = string(sprintf('%.17g',tag));
            case ":WAVEFORM:PREAMBLE?"
                reply = preText;
            case ":TRIGGER:MODE?"
                reply = "EDGE";
            case ":TRIGGER:EDGE:SOURCE?"
                reply = edgeSource;
            otherwise
                error('hil:DsoMockQuery','模拟 UXR 不支持查询 %s。',cmd);
        end
    end

    function bytes = read_bytes(n)
        check_open();
        if mock
            last = cursor+n-1;
            if last > numel(response)
                error('hil:DsoShortRead','UXR 模拟响应剩余字节数不足。');
            end
            bytes = response(cursor:last);
            cursor = last+1;
            if last == numel(response)
                response = uint8.empty(0,1);
            end
        else
            bytes = uint8(read(device,n,'uint8'));
        end
        bytes = bytes(:);
        if numel(bytes) ~= n
            error('hil:DsoShortRead','UXR 请求 %d 字节，得到 %d 字节。',n,numel(bytes));
        end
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
        response = uint8.empty(0,1);
    end
end

function volts = mock_segments(wave,cfg)
%MOCK_SEGMENTS 将模拟波形整理为每列一段的电压矩阵。
% 功能说明：普通行向量仍视为单条记录，分段元胞按输入次序拼接。
% 输入参数：wave、cfg 为 1×1 struct，分别为模拟波形和示波器配置。
% 输出参数：volts 为 M×N single 或 double，单位 V，M 为每段点数。
if isfield(wave,'segments') && iscell(wave.segments)
    segments = wave.segments;
    validateattributes(segments,{'cell'},{'vector','nonempty'});
    for k = 1:numel(segments)
        v = segments{k};
        if isstruct(v), v = v.voltageV; end
        validateattributes(v,{'double','single'},{'real','finite','vector','nonempty','nonsparse'});
        assert(k == 1 || numel(v) == numel(segments{1}),'hil:DsoMockRange','各模拟段必须等长。');
        segments{k} = v(:);
    end
    volts = cat(2,segments{:});
else
    if isfield(wave,'segments')
        volts = wave.segments;
    else
        volts = wave.voltageV;
    end
    validateattributes(volts,{'double','single'},{'real','finite','2d','nonempty','nonsparse'});
    if isrow(volts) && ~(isfield(cfg,'segmentCount') && isequal(cfg.segmentCount,numel(volts)))
        volts = volts(:);
    end
end
end

function [cal,text] = mock_preamble(wave,rate,volts,format)
%MOCK_PREAMBLE 生成按单段点数读取的模拟波形头。
% 功能说明：各段共用同一量程，BYTE 自动量程以全体样点的峰值为准。
% 输入参数：wave 为 1×1 波形结构，rate 为采样率 (Hz)，volts 为 M×N 电压
%           矩阵 (V)，format 为 "WORD" 或 "BYTE" 字符串标量。
% 输出参数：cal 为 1×1 定标结构，text 为波形头字符串标量。
n = size(volts,1);
if isfield(wave,'preamble')
    wave = wave.preamble;
end
cal = struct('xinc',1/rate,'xorg',0,'xref',0,'yinc',1e-3,'yorg',0,'yref',0);
names = fieldnames(cal);
for k = 1:numel(names)
    name = names{k};
    if isfield(wave,name)
        validateattributes(wave.(name),{'numeric'},{'scalar','real','finite'});
        cal.(name) = double(wave.(name));
    end
end
formatCode = 2;
levelCount = 65536;
if format == "BYTE"
    formatCode = 0;
    levelCount = 256;
    if ~isfield(wave,'yinc')
        peak = max(abs(double([min(volts(:)),max(volts(:))])-cal.yorg));
        if abs(cal.yref) >= 127
            error('hil:DsoMockScale','BYTE 自动量程要求 abs(yref) < 127。');
        end
        if peak > 0, cal.yinc = peak/(127-abs(cal.yref)); end
    end
end
if min(cal.xinc,cal.yinc) <= 0
    error('hil:DsoMockScale','模拟 UXR 的 xinc 和 yinc 必须为正数。');
end
% UXR WORD=2、RAW=1。扩展字段包含耦合、显示范围、日期、型号及单位等。
text = string(sprintf(['%d,1,%d,1,%.17g,%.17g,%.17g,%.17g,%.17g,%.17g,' ...
    '1,%.17g,%.17g,%.17g,%.17g,"01 JAN 2025","00:00:00","UXR Mock",0,100,2,1,0,0'], ...
    formatCode,n,cal.xinc,cal.xorg,cal.xref,cal.yinc,cal.yorg,cal.yref, ...
    n*cal.xinc,cal.xorg,levelCount*cal.yinc,cal.yorg));
end
