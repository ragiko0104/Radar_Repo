%% 1. OEO / AWG 同步检查。默认全程离线，直接运行只生成模拟记录。
% 在包根目录或工程根目录运行 run('code/hil_oeo_live_debug.m')。
% oeoMode 可选 mock、file、scope、joint、marker、stop。
% scope 只操作示波器，joint 在测量前启用 CH3 并在测量后停止。
% marker 保持 CH3 输出，stop 只停 AWG。marker 和 joint 会替换原 AWG 波形。
% 这是 12–18 GHz、200 µs、1 ms 的独立同步检查，不启动 Mirror 客户端或 Raw ADC。
% 先保留仪器设置，确认 CH2 输入安全，CH3+ 已与 B12 隔离，CH4 已与 C14 隔离。
% 方案 A 的循环采集另用 33 ms 双标记，切换前必须结束这里的 1 ms 标记。
oeoRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(oeoRoot) || ~isfolder(fullfile(oeoRoot,'bench','matlab'))
    oeoRoot = pwd;
    if isfolder(fullfile(oeoRoot,'..','bench','matlab')), oeoRoot = fileparts(oeoRoot); end
end
assert(isfolder(fullfile(oeoRoot,'bench','matlab')),'请从包根目录运行。');
addpath(fullfile(oeoRoot,'bench','matlab'),fullfile(oeoRoot,'functions','hil'));
oeoLib = fullfile(oeoRoot,'lib');
if ~isfile(fullfile(oeoLib,'+signal','Peak_fit.m'))
    oeoLib = fullfile(fileparts(oeoRoot),'matlab_research_lib','lib');
end
if isfolder(oeoLib), addpath(oeoLib); end
if ~exist('oeoMode','var'), oeoMode = "mock"; end
if ~exist('oeoInputDir','var'), oeoInputDir = ""; end
if ~exist('oeoOutputRoot','var'), oeoOutputRoot = fullfile(oeoRoot,'results'); end
if ~exist('oeoShots','var'), oeoShots = 8; end
if ~exist('oeoSpanSec','var'), oeoSpanSec = 5.2; end
if ~exist('oeoShow','var'), oeoShow = usejava('desktop'); end
if ~exist('oeoAwgIp','var'), oeoAwgIp = "192.168.1.4"; end
if ~exist('oeoDsoIp','var'), oeoDsoIp = "192.168.1.3"; end
if ~exist('oeoIsolated','var'), oeoIsolated = false; end

%% 2. 按选定模式执行一次。每次执行后，模式与板卡隔离确认都恢复离线默认值。
oeoRequest = struct('mode',oeoMode,'input',string(oeoInputDir),'output',string(oeoOutputRoot), ...
    'shots',oeoShots,'span',oeoSpanSec,'show',oeoShow,'awg',string(oeoAwgIp), ...
    'dso',string(oeoDsoIp),'isolated',oeoIsolated);
oeoMode = "mock";
oeoIsolated = false;
clear oeoResult
oeoResult = execute_oeo(oeoRequest);

%% 3. 只显示本轮结果。每行代表同一次武装下的两个相邻脉冲。
if isstruct(oeoResult) && isfield(oeoResult,'pairs')
    disp(oeoResult.pairs)
    fprintf('Archive: %s\n',oeoResult.sessionDir);
end

function result = execute_oeo(q)
%EXECUTE_OEO 分离模拟、离线重分析、示波器单机和 AWG 联调。
% 功能说明：只有显式选择 joint 或 marker 且确认隔离后才启用 CH3。
% 输入参数：q 为本次执行的标量配置结构。
% 输出参数：result 为采集评估结果或 AWG 状态。
mustBeTextScalar(q.mode);
q.mode = string(q.mode);
mustBeMember(q.mode,["mock","file","scope","joint","marker","stop"]);
if q.mode=="stop"
    result = bench_oeo_marker("stop",q.awg);
    return
end
if any(q.mode==["joint","marker"])
    assert(islogical(q.isolated) && isscalar(q.isolated) && q.isolated, ...
        'oeo:Isolation','请先确认允许替换 AWG 波形，隔离 CH3+ 与 B12、CH4 与 C14。');
end
if q.mode=="marker"
    result = bench_oeo_marker("start",q.awg);
    return
end
assert(~isempty(which('signal.Peak_fit')),'oeo:Lib','缺少 lib/+signal/Peak_fit.m。');
validateattributes(q.shots,{'numeric'},{'scalar','integer','>=',2,'<=',64});
validateattributes(q.span,{'numeric'},{'scalar','real','finite','>=',0,'<=',600});
if q.mode=="mock", bench_oeo_marker("mock"); end
if q.mode=="scope" || q.mode=="joint"
    source = "live";
else
    source = q.mode;
end
if q.mode=="joint"
    status = containers.Map('KeyType','char','ValueType','any');
    markerInfo = bench_oeo_marker("start",q.awg);
    fallback = onCleanup(@()stop_marker(q.awg,status));
    pause(0.25);
end
result = bench_oeo_scope(source,InputDir=q.input,OutputRoot=q.output,DsoIp=q.dso, ...
    Shots=q.shots,SpanSec=q.span,ShowFigure=q.show);
if q.mode=="joint"
    clear fallback
    assert(isKey(status,'stop'),'oeo:Stop','停机未确认，请立即核对 AWG 面板。');
    stopInfo = status('stop');
    save(fullfile(result.sessionDir,'marker.mat'),'markerInfo','stopInfo');
end
end

function stop_marker(ip,status)
%STOP_MARKER 联调结束或异常时尝试停止 CH3。
% 功能说明：在释放采集会话时独立关闭 AWG 并保存回读。
% 输入参数：ip 为 AWG 地址字符串，status 为回读映射。
% 输出参数：无。
try
    status('stop') = bench_oeo_marker("stop",ip);
catch cause
    warning('oeo:CheckAwg','停机失败，请立即核对 AWG 面板。%s',cause.message);
end
end
