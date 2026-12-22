function status = hil_awg_stop(hilCfgOrConn, channels)
%HIL_AWG_STOP 中止 M8195A 播放并关闭指定输出通道。
%
% 功能说明：
%   逐条尝试中止与关闭命令，再检查操作完成标志和错误队列。仅释放本函数
%   创建的连接，外部连接可继续使用。任一写入或握手失败均抛出异常。
%
% 输入参数：
%   hilCfgOrConn - 1×1 struct，含 awg 的 HIL 配置或 hil_awg_connect 返回的连接。
%   channels     - 可选 1×N 数值向量，物理通道号 1..4，默认 [1 3 4]。
%
% 输出参数：
%   status - 1×1 struct，含 stopped、channels、opc、errorReply 和本次 scpiLog。

if nargin < 2 || isempty(channels), channels = [1 3 4]; end
validateattributes(channels,{'numeric'},{'vector','integer','>=',1,'<=',4});
validateattributes(hilCfgOrConn,{'struct'},{'scalar'});
channels = unique(double(channels(:).'),'stable');
if isfield(hilCfgOrConn,'awg')
    conn = hil_awg_connect(hilCfgOrConn);
    guard = onCleanup(conn.close);
else
    conn = hilCfgOrConn;
end
first = numel(conn.getLog())+1;
failure = [];
for cmd = [":ABOR",compose(":OUTP%d OFF",channels)]
    try
        conn.writeLine(cmd);
    catch cause
        if isempty(failure), failure = cause; else, failure = addCause(failure,cause); end
    end
end
if ~isempty(failure), rethrow(failure); end
opc = str2double(conn.query('*OPC?'));
reply = strip(string(conn.query(':SYST:ERR?')));
assert(opc==1,'hil:AwgOpc','M8195A 停播未完成。');
assert(~isempty(regexp(reply,'^[+-]?0\s*,','once')),'hil:AwgScpi','M8195A SCPI 错误：%s',reply);
log = conn.getLog();
status = struct('stopped',true,'channels',channels,'opc',opc,'errorReply',reply,'scpiLog',log(first:end));
end
