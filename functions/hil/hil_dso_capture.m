function capture = hil_dso_capture(dsoConn, hilCfg, options)
%HIL_DSO_CAPTURE 分块读取 Infiniium 的 WORD 或 BYTE 波形并按实测波形头定标。
%
% 功能说明：
%   单次采集时等待采集与处理完成，面板模式直接停止当前记录并读取。
%   逐块校验 IEEE 488.2 长度、字节序和终止符，复用缓冲区还原电压。
%   分段模式按触发顺序读取时间戳与波形，退出时恢复 RTIM。
%   循环单发模式仅配置一次 RTIM，每帧读完后再武装下一帧，期间可能跳过触发。
%
% 输入参数：
%   dsoConn - 1×1 struct，hil_dso_connect 的返回值。
%   hilCfg  - 1×1 struct，dso 含通道、采样率 (Hz)、采集时长 (s)、触发
%             和读块点数。空时长默认一帧（含复合段间隙）加 10% 余量。
%             timeoutSec (s) 为 *OPC? 后等待采集与处理完成的总时限。
%             可选 timebasePositionSec 指定左边界相对触发沿的时刻 (s)。
%             默认 [] 在自动时长或分段时设为 0，其余情况保留面板位置。
%             singleChannelOnly 默认 false，启用时在 CH1、CH2 中关闭
%             未用于采集或边沿触发的另一通道，释放采集内存。
%             segmentCount 为正整数 N，缺省、[] 或 1 表示普通采集。
%             multiFrameMode 为文本标量，N > 1 时默认 "segmented"（硬件分段），
%             可选 "rtim_loop"（循环单发，要求 configureInstrument 为 true）。
%   options - 可选标量结构。configureInstrument 默认 true；false 时停止并
%             读取面板记录。saveMatPath 默认空，仅显式给定时保存 capture。
%             rawOutput 为逻辑标量，默认 false，启用时直接归档整数码。
%
% 输出参数：
%   capture - 1×1 struct，voltageV 为点数×N single (V)，sampleRateHz、xinc、
%             timeOriginSec 源自 preamble。第 k 点时刻为 timeOriginSec +
%             (k-1)*xinc (s)。另含 channel、triggerSource、capturedAt 和
%             scpiLog。面板模式回读当前边沿源，其他触发模式标记为 unknown。
%             多帧时含 segmentCount 和 N×1 double segmentTimestampsSec (s)。
%             multiFrameMode 为 "rtim_loop" 时，时间戳为主机观察到的处理完成
%             时刻相对首帧的间隔，包含传输与重新武装耗时，不代表硬件触发时刻。
%             循环单发时 timeOriginSec 取首帧值，segmentTimeOriginsSec 为
%             N×1 double，记录每帧首个采样点相对该帧触发沿的时刻 (s)。
%             原码模式用等尺寸 rawWord 代替 voltageV，WORD 为 int16，BYTE
%             为 uint8（按 int8 解释）。电压 (V) = (码值-yref)*yinc+yorg。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options,{'struct'},{'scalar'});
configure = true;
if isfield(options,'configureInstrument')
    validateattributes(options.configureInstrument,{'logical','numeric'},{'scalar','binary'});
    configure = logical(options.configureInstrument);
end
rawOutput = false;
if isfield(options,'rawOutput')
    validateattributes(options.rawOutput,{'logical','numeric'},{'scalar','binary'});
    rawOutput = logical(options.rawOutput);
end
savePath = "";
if isfield(options,'saveMatPath') && ~isempty(options.saveMatPath)
    mustBeTextScalar(options.saveMatPath);
    savePath = string(options.saveMatPath);
end
cfg = hilCfg.dso;
validateattributes(cfg.channel,{'numeric'},{'scalar','integer','>=',1,'<=',4});
segmentCount = 1;
if isfield(cfg,'segmentCount') && ~isempty(cfg.segmentCount)
    validateattributes(cfg.segmentCount,{'numeric'},{'scalar','integer','positive','finite','<=',flintmax});
    segmentCount = double(cfg.segmentCount);
end
multiFrameMode = "segmented";
if isfield(cfg,'multiFrameMode')
    multiFrameMode = string(cfg.multiFrameMode);
    mustBeTextScalar(multiFrameMode);
    mustBeMember(multiFrameMode,["segmented","rtim_loop"]);
end
rtimLoop = segmentCount > 1 && multiFrameMode == "rtim_loop";
assert(~rtimLoop || configure,'hil:DsoCaptureMode','循环单发 RTIM 需要启用 configureInstrument。');
chunk = cfg.readChunkSamples;
format = "WORD";
if isfield(cfg,'waveformFormat'), format = upper(string(cfg.waveformFormat)); end
mustBeTextScalar(format);
mustBeMember(format,["WORD","BYTE"]);
bytesPerPoint = 1 + double(format == "WORD");
validateattributes(chunk,{'numeric'},{'scalar','integer','positive','<=',floor(999999999/bytesPerPoint)});
try
    capture = capture_records(dsoConn,hilCfg,segmentCount,rtimLoop,configure,rawOutput,format);
catch cause
    if rtimLoop
        cause = stop_capture(dsoConn,cause);
        try
            dsoConn.close();
        catch closeError
            cause = addCause(cause,closeError);
        end
    end
    rethrow(cause);
end
if strlength(savePath) > 0
    if rawOutput
        save(savePath,'capture','-v7.3','-nocompression');
    else
        save(savePath,'capture','-v7.3');
    end
end
end

function capture = capture_records(dsoConn,hilCfg,segmentCount,rtimLoop,configure,rawOutput,format)
%CAPTURE_RECORDS 采集并分块回读所有帧。
% 功能说明：硬件分段只武装一次，循环单发在每次读取前重新武装。
% 输入参数：dsoConn、hilCfg 为连接和配置结构体，segmentCount 为帧数，
%           rtimLoop、configure、rawOutput 为逻辑标量，format 为 WORD 或 BYTE。
% 输出参数：capture 为 1×1 struct，含点数×帧数的电压 (V) 或原码矩阵。
cfg = hilCfg.dso;
chunk = double(cfg.readChunkSamples);
bytesPerPoint = 1 + double(format == "WORD");
segmented = segmentCount > 1 && ~rtimLoop;
firstLog = numel(dsoConn.getLog())+1;
if segmented
    restoreMode = onCleanup(@() restore_realtime(dsoConn));
end
dsoConn.writeLine(':SYSTem:HEADer OFF');
if rtimLoop
    trigger = configure_capture(dsoConn,hilCfg,1,true);
elseif configure
    trigger = configure_capture(dsoConn,hilCfg,segmentCount,rawOutput);
    try
        acquire_once(dsoConn,trigger,segmentCount,cfg.timeoutSec);
    catch cause
        % 超时可能留下等待中的采集及迟到的查询响应，先恢复模式再断开。
        cause = stop_capture(dsoConn,cause);
        if segmented, clear restoreMode; end
        dsoConn.close();
        rethrow(cause);
    end
else
    dsoConn.writeLine(':STOP');
    wait_complete(dsoConn);
    trigger = "unknown";
    if strcmpi(strip(dsoConn.query(':TRIGger:MODE?')),'EDGE')
        trigger = strip(string(dsoConn.query(':TRIGger:EDGE:SOURce?')));
    end
end
if ~rtimLoop, capturedAt = datetime('now','TimeZone','local'); end
dsoConn.writeLine(sprintf(':WAVeform:SOURce CHANnel%d',cfg.channel));
dsoConn.writeLine(":WAVeform:FORMat " + format);
if format == "WORD" || rtimLoop
    dsoConn.writeLine(':WAVeform:BYTeorder LSBFirst');
end
dsoConn.writeLine(':WAVeform:STReaming OFF');
timestamps = zeros(0,1);
if segmented
    dsoConn.writeLine(':WAVeform:SEGMented:ALL OFF');
elseif rtimLoop
    segmentTimeOriginsSec = zeros(segmentCount,1);
end
if segmentCount > 1
    timestamps = zeros(segmentCount,1);
end
check_error(dsoConn);
dataField = 'voltageV';
dataType = 'single';
if rawOutput
    dataField = 'rawWord';
    dataType = 'int16';
    if format == "BYTE", dataType = 'uint8'; end
end
for idx = 1:segmentCount
    if rtimLoop
        acquire_once(dsoConn,trigger,1,cfg.timeoutSec);
        if idx == 1
            loopTimer = tic;
            capturedAt = datetime('now','TimeZone','local');
        else
            elapsedSec = toc(loopTimer);
            assert(isreal(elapsedSec) && isfinite(elapsedSec) && elapsedSec >= timestamps(idx-1), ...
                'hil:DsoTimestamp','第 %d 帧的主机时间戳无效或倒退。',idx);
            timestamps(idx) = elapsedSec;
        end
    elseif segmented
        dsoConn.writeLine(sprintf(':ACQuire:SEGMented:INDex %d',idx));
        tag = str2double(dsoConn.query(':WAVeform:SEGMented:TTAG?'));
        assert(isreal(tag) && isfinite(tag),'hil:DsoTimestamp','第 %d 段时间戳无效。',idx);
        timestamps(idx) = tag;
    end
    pre = parse_preamble(dsoConn.query(':WAVeform:PREamble?'),format,cfg.useMock);
    if idx == 1
        p = pre;
        data = zeros(p.points,segmentCount,dataType);
    elseif ~isequal([pre.points pre.xinc pre.xref pre.yinc pre.yorg pre.yref], ...
                    [p.points p.xinc p.xref p.yinc p.yorg p.yref]) || ...
            (~rtimLoop && pre.xorg ~= p.xorg)
        error('hil:DsoPreamble','第 %d 段的点数、时基或定标与首段不同。',idx);
    end
    if rtimLoop
        % 独立单发的触发插值会引起亚样点偏移，保留各帧实际时间原点。
        segmentTimeOriginsSec(idx) = pre.xorg - pre.xref * pre.xinc;
    end
    received = 0;
    while received < p.points
        count = min(chunk,p.points-received);
        dsoConn.writeLine(sprintf(':WAVeform:DATA? %d,%d',received+1,count));
        try
            raw = read_block(dsoConn,count,bytesPerPoint);
        catch cause
            % 块错位后必须断开。循环单发由外层先发 STOP，再统一关闭连接。
            if ~rtimLoop
                if segmented, clear restoreMode; end
                dsoConn.close();
            end
            rethrow(cause);
        end
        if ~rawOutput
            raw = single((double(raw)-p.yref).*p.yinc+p.yorg);
        elseif format == "BYTE"
            raw = typecast(raw,'uint8');
        end
        data(received+1:received+count,idx) = raw;
        received = received+numel(raw);
    end
    if received ~= p.points
        error('hil:DsoPointCount','实际读取 %d 点，波形头声明 %d 点。',received,p.points);
    end
end
check_error(dsoConn);
if segmented
    clear restoreMode
    check_error(dsoConn);
end
log = dsoConn.getLog();
capture = struct(dataField,data,'sampleRateHz',1/p.xinc,'xinc',p.xinc, ...
    'timeOriginSec',p.xorg-p.xref*p.xinc,'preamble',p,'channel',cfg.channel, ...
    'triggerSource',trigger,'capturedAt',capturedAt,'scpiLog',log(firstLog:end));
if segmentCount > 1 || rawOutput
    capture.segmentCount = segmentCount;
    capture.segmentTimestampsSec = timestamps;
end
if rtimLoop
    capture.multiFrameMode = "rtim_loop";
    capture.segmentTimeOriginsSec = segmentTimeOriginsSec;
end
if rawOutput
    capture.yinc = p.yinc;
    capture.yorg = p.yorg;
    capture.yref = p.yref;
end
end

function acquire_once(conn,trigger,segmentCount,timeoutSec)
%ACQUIRE_ONCE 武装一次并等待采集和处理完成。
% 功能说明：立即触发时按本次武装的硬件段数强制触发。*OPC? 可能在武装时就返回。
% 输入参数：conn 为连接结构体，trigger 为触发源字符串，segmentCount 为正整数，
%           timeoutSec 为等待采集与处理事件的总时限 (s)。
% 输出参数：无，超时或状态异常时抛出错误。
conn.writeLine(':SINGle');
if trigger == "IMMEDIATE"
    for idx = 1:segmentCount
        if segmentCount > 1, pause(0.01); end
        conn.writeLine(':TRIGger:FORCe');
    end
end
wait_complete(conn);
wait_acquisition_done(conn,timeoutSec);
end

function cause = stop_capture(conn,cause)
%STOP_CAPTURE 异常时尝试停止采集。
% 功能说明：仅写入停止命令，保留原始异常和可能的停止错误。
% 输入参数：conn 为连接结构体，cause 为原始 MException。
% 输出参数：cause 为附加停止错误后的 MException。
try
    conn.writeLine(':STOP');
catch stopError
    cause = addCause(cause,stopError);
end
end

function restore_realtime(conn)
%RESTORE_REALTIME 在分段采集结束或异常时尝试恢复实时模式。
% 功能说明：只写模式命令，避免异常时读到迟到的响应或掩盖原始异常。
% 输入参数：conn - 1×1 struct，示波器连接。
% 输出参数：无，写入失败时给出警告。
try
    conn.writeLine(':ACQuire:MODE RTIM');
catch cause
    warning('hil:DsoRestore','恢复 RTIM 失败：%s',cause.message);
end
end

function trigger = configure_capture(conn,hilCfg,segmentCount,forceRealtime)
%CONFIGURE_CAPTURE 配置采集参数与触发。
% 功能说明：停止旧采集并清除错误和事件，配置采样率、时基、点数及触发。
% 输入参数：conn 为 1×1 示波器连接结构体，hilCfg 为 1×1 HIL 配置结构体。
%           segmentCount 为单次武装的段数，forceRealtime 指定单段时是否显式设置 RTIM。
% 输出参数：trigger 为 1×1 string，表示配置的触发源。
cfg = hilCfg.dso;
validateattributes(cfg.timeoutSec,{'numeric'},{'scalar','real','positive','finite'});
mustBeMember(cfg.sampleRateHz,[50e6 100e6 125e6 200e6 1e9 40e9 50e9 64e9 80e9 128e9 160e9]);
trigger = upper(string(cfg.triggerSource));
mustBeMember(trigger,["AUX","EXT","CHAN2","IMMEDIATE"]);
if trigger ~= "IMMEDIATE"
    mustBeMember(upper(string(cfg.triggerSlope)),["POS","NEG","POSITIVE","NEGATIVE","EITH","EITHER"]);
    validateattributes(cfg.triggerLevelV,{'numeric'},{'scalar','real','finite'});
end
duration = cfg.captureDurationSec;
autoRange = isempty(duration);
if autoRange
    if startsWith(hilCfg.tx.waveformType,'composite_')
        duration = chain_duration(hilCfg.simCfg.rv) + hilCfg.tx.rvIsarGapSec + ...
            chain_duration(hilCfg.simCfg.isar);
    elseif startsWith(hilCfg.tx.waveformType,'isar')
        duration = chain_duration(hilCfg.simCfg.isar);
    else
        duration = chain_duration(hilCfg.simCfg.rv);
    end
    duration = duration*1.1;
end
validateattributes(duration,{'numeric'},{'scalar','real','positive','finite'});
positionSec = [];
if isfield(cfg,'timebasePositionSec') && ~isempty(cfg.timebasePositionSec)
    positionSec = cfg.timebasePositionSec;
    validateattributes(positionSec,{'numeric'},{'scalar','real','finite'});
elseif autoRange || segmentCount > 1
    positionSec = 0;
end
points = ceil(duration*cfg.sampleRateHz);
validateattributes(points,{'numeric'},{'scalar','positive','<=',flintmax});
conn.writeLine(':STOP');
conn.writeLine('*CLS');
if isfield(cfg,'singleChannelOnly') && logical(cfg.singleChannelOnly) && cfg.channel <= 2
    otherChannel = 3 - cfg.channel;
    if trigger ~= "CHAN" + string(otherChannel)
        conn.writeLine(sprintf(':CHANnel%d:DISPlay OFF',otherChannel));
    end
end
conn.writeLine(sprintf(':CHANnel%d:DISPlay ON',cfg.channel));
% 切换模式前解除上次的手动点数，避免 SEGM 将 CH1 长记录点数用于每一段。
set_points_auto(conn,"ON");
if segmentCount > 1
    conn.writeLine(':ACQuire:MODE SEGMented');
    conn.writeLine(sprintf(':ACQuire:SEGMented:COUNt %d',segmentCount));
elseif forceRealtime
    conn.writeLine(':ACQuire:MODE RTIM');
end
conn.writeLine(':ACQuire:SRATe:ANALog:AUTO OFF');
conn.writeLine(sprintf(':ACQuire:SRATe:ANALog %d',cfg.sampleRateHz));
conn.writeLine(sprintf(':TIMebase:RANGe %.15g',duration));
if ~isempty(positionSec)
    conn.writeLine(':TIMebase:REFerence LEFT');
    conn.writeLine(sprintf(':TIMebase:POSition %.15g',positionSec));
end
check_error(conn);
if segmentCount == 1
    set_points_auto(conn,"OFF");
    conn.writeLine(sprintf(':ACQuire:POINts:ANALog %d',points));
end
conn.writeLine(':TRIGger:MODE EDGE');
if trigger == "IMMEDIATE" && segmentCount == 1
    conn.writeLine(':TRIGger:SWEep AUTO');
else
    % 分段强制触发时也关闭自动扫描，避免自动触发抢占段数。
    conn.writeLine(':TRIGger:SWEep TRIGgered');
end
if trigger ~= "IMMEDIATE"
    source = trigger;
    if trigger == "EXT"
        source = "AUX";
    end
    conn.writeLine(":TRIGger:EDGE:SOURce " + source);
    conn.writeLine(":TRIGger:EDGE:SLOPe " + upper(string(cfg.triggerSlope)));
    conn.writeLine(sprintf(':TRIGger:LEVel %s,%.15g',source,cfg.triggerLevelV));
end
check_error(conn);
end

function wait_acquisition_done(conn,timeoutSec)
%WAIT_ACQUISITION_DONE 等待单次采集和波形处理依次完成。
%
% 功能说明：
%   两个事件寄存器读后清零，先等待 ADER 命中，再轮询 PDER，共用同一时限。
%
% 输入参数：
%   conn       - 1×1 struct，示波器连接，提供 query(cmd)。
%   timeoutSec - 1×1 正实数，两个事件的总等待时限 (s)。
%
% 输出参数：
%   无。状态无效时抛出 hil:DsoAcqState，超时抛出 hil:DsoTimeout。
startTime = tic;
for queryCmd = [":ADER?",":PDER?"]
    ready = false;
    while true
        reply = conn.query(queryCmd);
        state = str2double(reply);
        if state == 1
            ready = true;
            break
        elseif state ~= 0
            error('hil:DsoAcqState','Infiniium %s 返回无效状态 %s。',queryCmd,reply);
        end
        if toc(startTime) >= timeoutSec
            break
        end
        pause(0.01);
    end
    if ~ready
        error('hil:DsoTimeout','Infiniium 等待 %s 超时，总时限为 %g s。',queryCmd,timeoutSec);
    end
end
end

function set_points_auto(conn,state)
%SET_POINTS_AUTO 切换示波器的自动采集点数设置。
% 功能说明：仅在固件返回 -113 时改用省略 ANALog 节点的命令。
% 输入参数：conn 为 1×1 示波器连接结构体，state 为 1×1 string（"ON" 或 "OFF"）。
% 输出参数：无，其他 SCPI 错误由 validate_reply 抛出。
conn.writeLine(":ACQuire:POINts:ANALog:AUTO " + state);
reply = string(conn.query(':SYST:ERR?'));
if ~isempty(regexp(reply,'^\s*-113(?:\s*,|\s*$)','once'))
    conn.writeLine(":ACQuire:POINts:AUTO " + state);
else
    validate_reply(reply);
end
end

function wait_complete(conn)
reply = conn.query('*OPC?');
if str2double(reply) ~= 1
    error('hil:DsoOpc','UXR *OPC? 返回 %s。',reply);
end
end

function duration = chain_duration(timing)
pri = timing.T;
if isfield(timing,'Ta') && ~isempty(timing.Ta), pri = timing.Ta; end
duration = timing.Na*pri;
end

function check_error(conn)
validate_reply(conn.query(':SYST:ERR?'));
end

function validate_reply(reply)
if isempty(regexp(strip(string(reply)),'^[+-]?0(?:\s*,|\s*$)','once'))
    error('hil:DsoScpi','UXR SCPI 错误：%s',reply);
end
end

function p = parse_preamble(reply,format,mock)
p.raw = strip(string(reply));
% 日期、型号等带引号的扩展文本可含逗号，按 CSV 字段边界分隔。
fields = strip(string(regexp(char(p.raw),',(?=(?:[^"]*"[^"]*")*[^"]*$)','split')));
if numel(fields) < 10
    error('hil:DsoPreamble','UXR 波形头不足 10 项：%s',p.raw);
end
values = str2double(fields(1:10));
% UXR 手册表 19 的 BYTE 编号是 1；测试用 Mock 还支持约定的编号 0。
validFormat = values(1) == 1 + double(format == "WORD") || ...
    (mock && format == "BYTE" && values(1) == 0);
if ~isreal(values) || any(~isfinite(values)) || ~validFormat || ...
        values(3) < 1 || values(3) > flintmax || values(3) ~= fix(values(3)) || ...
        values(5) <= 0 || values(8) <= 0
    error('hil:DsoPreamble','无效的 UXR %s 波形头：%s',format,p.raw);
end
names = {'format','type','points','count','xinc','xorg','xref','yinc','yorg','yref'};
for k = 1:numel(names)
    p.(names{k}) = values(k);
end
p.extraFields = fields(11:end);
extraNames = {'coupling','xDisplayRange','xDisplayOrigin','yDisplayRange','yDisplayOrigin', ...
    'date','time','frameModel','acquisitionMode','completion','xUnits','yUnits', ...
    'maxBandwidthHz','minBandwidthHz','segmentCount'};
for k = 1:min(numel(extraNames),numel(p.extraFields))
    field = strip(p.extraFields(k),'both','"');
    if k >= 6 && k <= 8
        p.(extraNames{k}) = field;
    else
        p.(extraNames{k}) = str2double(field);
    end
end
end

function raw = read_block(conn,count,bytesPerPoint)
head = conn.readBytes(2);
if numel(head) ~= 2 || head(1) ~= uint8('#') || head(2) < 49 || head(2) > 57
    error('hil:DsoBlockHeader','UXR 未返回 IEEE 488.2 定长二进制块。');
end
digits = conn.readBytes(double(head(2))-48);
byteCount = count*bytesPerPoint;
if any(digits < 48 | digits > 57) || str2double(char(digits(:).')) ~= byteCount
    error('hil:DsoBlockLength','UXR 块长与请求的 %d 字节不匹配。',byteCount);
end
bytes = conn.readBytes(byteCount);
if numel(bytes) ~= byteCount
    error('hil:DsoShortRead','UXR 块载荷不完整。');
end
term = conn.readBytes(1);
if term == 13
    term = conn.readBytes(1);
end
if term ~= 10
    error('hil:DsoBlockTerminator','UXR 二进制块缺少换行终止符。');
end
if bytesPerPoint == 1
    raw = typecast(bytes(:),'int8');
    return
end
raw = typecast(bytes(:),'int16');
[~,~,endian] = computer;
if endian == 'B'
    raw = swapbytes(raw);
end
end
