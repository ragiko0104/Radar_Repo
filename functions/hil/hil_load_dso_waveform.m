function capture = hil_load_dso_waveform(source, options)
%HIL_LOAD_DSO_WAVEFORM 将内存记录或示波器文件读为统一的实电压波形。
%
% 功能说明：
%   识别 MAT、带文本表头的 CSV/TXT、Keysight AG 和小端 raw BIN。
%   AG 以头内声明的长度跳转；多缓冲记录选第一个电压/数字数据缓冲，
%   峰值检测记录返回所选极值缓冲的类型。数字码的定标为 code*yInc+yOrg。
%
% 输入参数：
%   source - 标量结构（voltageV、sampleRateHz）或标量文件路径。
%   options - 可选标量结构。单列文本与 raw 需要 sampleRateHz (Hz)；
%     rawDataType 默认 "single"，另支持 double/int16/int8。waveformIndex
%     从 1 起，默认 1。yInc (V/码)、yOrg (V)、timeOriginSec (s) 默认 1、0、0。
%
% 输出参数：
%   capture - 标量结构，voltageV 为 N×1 single (V)，sampleRateHz (Hz)、
%     xinc、timeOriginSec (s) 为 double，sourcePath、format 为 string。

if nargin < 2 || isempty(options), options = struct(); end
if ~isstruct(options) || ~isscalar(options)
    error('hil:LoLoadOptions','加载选项必须是标量结构体。');
end
if isstruct(source)
    capture = normalize_record(source);
    return
end
if ~(isStringScalar(source) || (ischar(source) && isrow(source))) || ~isfile(source)
    error('hil:LoSource','请输入有效的波形文件路径或采集结构体。');
end
path = string(source);
[~,~,ext] = fileparts(lower(path));
switch ext
    case ".mat"
        capture = read_mat(path);
        format = "mat";
    case {".csv",".txt"}
        capture = read_text(path,options);
        format = extractAfter(ext,1);
    case ".bin"
        [capture,format] = read_binary(path,options);
    otherwise
        error('hil:LoFileType','不支持波形扩展名 %s。',ext);
end
capture.sourcePath = path;
capture.format = format;
capture = normalize_record(capture);
end

function capture = normalize_record(capture)
if ~isscalar(capture) || ~all(isfield(capture,{'voltageV','sampleRateHz'}))
    error('hil:LoRecord','采集结构必须为标量并含 voltageV 和 sampleRateHz。');
end
v = capture.voltageV;
if ~isnumeric(v) || ~isreal(v) || ~isvector(v) || isempty(v) || issparse(v)
    error('hil:LoVoltage','电压数据必须是非空、非稀疏的实数向量。');
end
capture.voltageV = single(v(:));
for first = 1:2000000:numel(v)
    last = min(numel(v),first+1999999);
    if any(~isfinite(capture.voltageV(first:last)))
        error('hil:LoVoltage','电压含非有限值或超出 single 范围。');
    end
end
capture.sampleRateHz = scalar_number(capture.sampleRateHz,'采样率');
if capture.sampleRateHz <= 0, error('hil:LoRate','采样率必须为正。'); end
capture.xinc = scalar_number(option(capture,'xinc',1/capture.sampleRateHz),'采样间隔');
if abs(capture.xinc*capture.sampleRateHz-1) > 1e-6 || capture.xinc <= 0
    error('hil:LoTimeAxis','xinc 必须为正并与采样率互为倒数。');
end
capture.timeOriginSec = scalar_number(option(capture,'timeOriginSec',0),'首点时刻');
capture.sourcePath = string(option(capture,'sourcePath',""));
capture.format = string(option(capture,'format',"struct"));
if ~isscalar(capture.sourcePath) || ~isscalar(capture.format)
    error('hil:LoRecord','sourcePath 和 format 必须为标量文本。');
end
end

function capture = read_mat(path)
vars = string(who('-file',path));
for key = ["capture","dsoCapture"]
    if any(vars == key)
        s = load(path,key);
        if isstruct(s.(key)) && isscalar(s.(key)) && all(isfield(s.(key),{'voltageV','sampleRateHz'}))
            capture = s.(key);
            return
        end
    end
end
v = first_key(vars,["voltageV","voltage","y","data"]);
f = first_key(vars,["sampleRateHz","fs","fsHz"]);
t = first_key(vars,["t","time","timeSec"]);
if v == "" || (t == "" && f == "")
    error('hil:LoMat','MAT 文件缺少电压或采样率/时间向量。');
end
s = load(path,v);
capture = struct('voltageV',s.(v));
if t ~= ""
    s = load(path,t);
    [capture.xinc,capture.timeOriginSec] = time_axis(s.(t),numel(capture.voltageV));
    capture.sampleRateHz = 1/capture.xinc;
end
if f ~= ""
    s = load(path,f);
    capture.sampleRateHz = s.(f);
end
if t == "" && any(vars == "timeOriginSec")
    s = load(path,'timeOriginSec');
    capture.timeOriginSec = s.timeOriginSec;
end
end

function name = first_key(vars,keys)
index = find(ismember(keys,vars),1);
name = "";
if ~isempty(index), name = keys(index); end
end

function capture = read_text(path,opt)
fid = open_input(path);
guard = onCleanup(@() fclose(fid));
headerLines = 0;
while true
    line = fgetl(fid);
    if ~ischar(line), error('hil:LoText','文本中没有找到数值数据行。'); end
    line = strtrim(line);
    if contains(line,','), delimiter = ',';
    elseif contains(line,';'), delimiter = ';';
    elseif contains(line,char(9)), delimiter = char(9);
    else, delimiter = ' ';
    end
    fields = strsplit(line,delimiter,'CollapseDelimiters',strcmp(delimiter,' '));
    numbers = str2double(fields);
    if ~isempty(line) && all(isfinite(numbers)), break; end
    if any(isinf(numbers)) || any(strcmpi(strtrim(fields),'NaN'))
        error('hil:LoText','文本第 %d 行包含非有限值。',headerLines+1);
    end
    headerLines = headerLines+1;
end
if numel(fields) > 2, error('hil:LoText','文本数据应为一列电压或两列时间与电压。'); end
data = readmatrix(path,'FileType','text','Delimiter',delimiter,'NumHeaderLines',headerLines);
if size(data,2) ~= numel(fields) || isempty(data)
    error('hil:LoText','文本数据列数不一致或数据为空。');
end
if size(data,2) == 2
    [dt,origin] = time_axis(data(:,1),size(data,1));
    capture = struct('voltageV',data(:,2),'sampleRateHz',1/dt,'timeOriginSec',origin);
else
    capture = undated_record(data,opt);
end
end

function [dt,origin] = time_axis(t,n)
if ~isnumeric(t) || ~isreal(t) || ~isvector(t) || numel(t) ~= n || n < 2
    error('hil:LoTimeAxis','时间向量至少需要两点且须与电压等长。');
end
origin = double(t(1));
dt = (double(t(end))-origin)/(n-1);
if ~isfinite(dt) || dt <= 0, error('hil:LoTimeAxis','时间轴必须有限且严格递增。'); end
% 同时检查相邻间隔和累计漂移，避免错误时间轴产生貌似准确的纳秒读数。
tol = max(1e-3*dt,8*eps(max(abs([origin,double(t(end))]))));
for first = 1:1000000:n-1
    last = min(n,first+1000000);
    block = double(t(first:last));
    steps = diff(block);
    residual = (block(:)-origin) - ((first-1:last-1).'*dt);
    if any(~isfinite(block)) || any(steps <= 0) || any(abs(steps-dt)>tol) || any(abs(residual)>tol)
        error('hil:LoTimeAxis','时间轴含缺样、非有限值或不均匀采样。');
    end
end
end

function [capture,format] = read_binary(path,opt)
fid = open_input(path);
guard = onCleanup(@() fclose(fid));
fseek(fid,0,'eof');
fileBytes = ftell(fid);
frewind(fid);
cookie = char(fread(fid,2,'*uint8').');
if strcmp(cookie,'AG')
    capture = read_ag(fid,fileBytes,opt);
    format = "keysight-bin";
    return
end
frewind(fid);
type = string(option(opt,'rawDataType',"single"));
types = ["single","double","int16","int8"];
widths = [4 8 2 1];
if ~isscalar(type) || ~ismember(type,types)
    error('hil:LoRawType','rawDataType 应为 single、double、int16 或 int8。');
end
if fileBytes == 0 || mod(fileBytes,widths(type==types)) ~= 0
    error('hil:LoRawSize','raw 文件为空或末尾不是完整采样点。');
end
capture = undated_record([],opt);
capture.voltageV = scale_codes(fread(fid,Inf,char(type+"=>single")),opt);
format = "raw-bin";
end

function capture = read_ag(fid,fileBytes,opt)
% Infiniium UXR Programmer's Guide, BIN Header Format：X increment/origin
% 在波形头内的字节偏移分别是 32 / 40。显示原点是独立的字段。
requested = scalar_number(option(opt,'waveformIndex',1),'波形序号');
fseek(fid,4,'bof');
file = read_header(fid,2,'uint32');
if file(1) ~= fileBytes || file(2)<1 || requested~=fix(requested) || requested<1 || requested>file(2)
    error('hil:LoAgFile','AG 文件长度、波形数量或请求的 waveformIndex 无效。');
end
for wave = 1:requested
    start = ftell(fid);
    h = read_header(fid,4,'int32'); % 头长、波形类型、缓冲数、点数
    if h(1)<48 || h(3)<1 || h(4)<1 || start+h(1)>fileBytes
        error('hil:LoAgHeader','第 %d 个 AG 波形头无效。',wave);
    end
    fseek(fid,start+32,'bof');
    time = read_header(fid,2,'double');
    fseek(fid,start+h(1),'bof');
    for b = 1:h(3)
        start = ftell(fid);
        headLen = read_header(fid,1,'int32');
        info = read_header(fid,2,'int16'); % bufferType、bytesPerPoint
        bytes = read_header(fid,1,'uint32');
        dataStart = start+headLen;
        if headLen<12 || info(2)<1 || dataStart+bytes>fileBytes
            error('hil:LoAgBuffer','第 %d 个波形的缓冲头或数据长度无效。',wave);
        end
        if wave == requested && ismember(info(1),[1 2 3 6])
            if bytes ~= h(4)*info(2)
                error('hil:LoAgBuffer','AG 缓冲字节数与点数不符。');
            end
            type = ag_type(info(1),info(2));
            fseek(fid,dataStart,'bof');
            v = fread(fid,h(4),[type '=>single']);
            if numel(v)~=h(4), error('hil:LoAgBuffer','AG 波形数据被截断。'); end
            if contains(type,'int'), v = scale_codes(v,opt); end
            capture = struct('voltageV',v,'xinc',time(1),'sampleRateHz',1/time(1), ...
                'timeOriginSec',time(2),'waveformIndex',wave,'bufferType',info(1));
            return
        end
        fseek(fid,dataStart+bytes,'bof');
    end
end
error('hil:LoAgBuffer','所选 AG 波形不含可读取的电压或数字采样缓冲。');
end

function type = ag_type(kind,width)
if kind==6 && width==1
    type = 'uint8';
elseif kind~=6 && ismember(width,[1 2 4 8])
    switch width
        case 1, type = 'int8';
        case 2, type = 'int16';
        case 4, type = 'single';
        case 8, type = 'double';
    end
else
    error('hil:LoAgType','不支持的 AG 缓冲类型 %d、每点 %d 字节。',kind,width);
end
end

function v = read_header(fid,n,type)
v = fread(fid,n,type);
if numel(v)~=n, error('hil:LoAgHeader','AG 文件头或缓冲头被截断。'); end
end

function fid = open_input(path)
[fid,msg] = fopen(path,'rb','ieee-le');
if fid<0, error('hil:LoOpen','无法打开 %s：%s',path,msg); end
end

function capture = undated_record(v,opt)
if ~isfield(opt,'sampleRateHz')
    error('hil:LoRate','单列文本及 raw 二进制需要 options.sampleRateHz (Hz)。');
end
capture = struct('voltageV',v,'sampleRateHz',opt.sampleRateHz, ...
    'timeOriginSec',option(opt,'timeOriginSec',0));
end

function v = scale_codes(v,opt)
gain = scalar_number(option(opt,'yInc',1),'电压增量');
offset = scalar_number(option(opt,'yOrg',0),'电压偏移');
if gain~=1 || offset~=0, v = v.*single(gain)+single(offset); end
end

function v = option(s,name,fallback)
v = fallback;
if isfield(s,name) && ~isempty(s.(name)), v = s.(name); end
end

function v = scalar_number(v,name)
if ~isnumeric(v) || ~isscalar(v) || ~isreal(v) || ~isfinite(v)
    error('hil:LoNumber','%s 必须为有限实数标量。',name);
end
v = double(v);
end
