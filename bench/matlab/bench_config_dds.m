function result = bench_config_dds(cfg)
%BENCH_CONFIG_DDS 配置 .1 机箱标定和周期并核对状态。
%
% 功能说明：
%   调用已有驱动装载标定，在 RF 就绪后停止、清队列、设周期、使能和回读。
%   首次装载遇到 MultiLFM:Busy 时，停止旧循环，等待空闲并清队列后重试一次。
%   调用前应暂停 B12 触发。退出时销毁客户端，释放 UDP 12000。
%
% 输入参数：
%   cfg - JSON 路径或标量 struct。modelFile 为标定路径或 'unity'，
%         mode 默认 A，silenceMs 默认 1.2 ms，subframes 默认 32。
%         cycleMode 默认由 A/B 映射到 motion/burst，显式指定 single 时
%         采用无静默单次突发，板卡使用固定的子帧数。
%         localAddress / boardAddress 默认 192.168.10.100 / 192.168.10.1。
%         可选 prepareFcn 为同 prepare_chassis18 签名的函数句柄。
%         可选 clientFcn 默认为 @multilfm.Client，仅在停旧循环时用
%         localAddress 和 boardAddress 创建临时客户端。
%         可选 resultJsonPath 为摘要保存路径。
%
% 输出参数：
%   result - 标量 struct，含模式、周期方法、配置状态和周期回读值。

if ~isstruct(cfg)
    mustBeTextScalar(cfg);
    cfg = jsondecode(fileread(cfg,'Encoding','UTF-8'));
end
validateattributes(cfg,{'struct'},{'scalar'});
if ~isfield(cfg,'mode'), cfg.mode = 'A'; end
if ~isfield(cfg,'silenceMs'), cfg.silenceMs = 1.2; end
if ~isfield(cfg,'subframes'), cfg.subframes = 32; end
if ~isfield(cfg,'localAddress'), cfg.localAddress = '192.168.10.100'; end
if ~isfield(cfg,'boardAddress'), cfg.boardAddress = '192.168.10.1'; end
if ~isfield(cfg,'prepareFcn'), cfg.prepareFcn = @prepare_chassis18; end
mustBeTextScalar(cfg.mode);
mode = upper(string(cfg.mode));
mustBeMember(mode,["A","B"]);
if ~isfield(cfg,'cycleMode')
    cfg.cycleMode = "motion";
    if mode == "B", cfg.cycleMode = "burst"; end
end
mustBeTextScalar(cfg.cycleMode);
cycleMode = lower(string(cfg.cycleMode));
methods = struct('motion',"setMotionCycle",'burst',"setBurstCycle",'single',"setBurstMode");
mustBeMember(cycleMode,string(fieldnames(methods)));
method = methods.(cycleMode);
mustBeNonzeroLengthText(cfg.modelFile);
validateattributes(cfg.silenceMs,{'numeric'},{'real','scalar','nonnegative','finite'});
validateattributes(cfg.subframes,{'numeric'},{'scalar','integer','>=',1,'<=',32});
ticks = round(cfg.silenceMs*400000);
assert(cycleMode == "single" || (ticks >= 1 && ticks < 2^24), ...
    'bench:Silence','静默窗超出硬件范围。');
assert(isa(cfg.prepareFcn,'function_handle'),'bench:Prepare','prepareFcn 必须是函数句柄。');
if isfield(cfg,'clientFcn')
    assert(isa(cfg.clientFcn,'function_handle'),'bench:Client','clientFcn 必须是函数句柄。');
end
if isfield(cfg,'cycleMethod')
    assert(strcmp(cfg.cycleMethod,method),'bench:Cycle','模式与周期方法不一致。');
end

try
    board = cfg.prepareFcn(cfg.modelFile,cfg.localAddress,cfg.boardAddress);
catch ME
    if ~strcmp(ME.identifier,'MultiLFM:Busy'), rethrow(ME); end
    if ~isfield(cfg,'clientFcn'), cfg.clientFcn = @multilfm.Client; end
    preBoard = cfg.clientFcn(cfg.localAddress,cfg.boardAddress);
    releasePreBoard = onCleanup(@() release_board(preBoard));
    preBoard.stop();
    started = tic;
    st = preBoard.status();
    while st.busy
        remainingSec = 0.2 - toc(started);
        if remainingSec <= 0
            error('bench:DdsBusy','DDS 停止旧循环后等待 0.2 s 仍忙，请确认 B12 触发已暂停。');
        end
        pause(min(0.02,remainingSec));
        st = preBoard.status();
    end
    preBoard.clearQueue();
    clear releasePreBoard  % 重试前释放 UDP 12000。
    board = cfg.prepareFcn(cfg.modelFile,cfg.localAddress,cfg.boardAddress);
end
release = onCleanup(@() release_board(board));
check_rf(board.status());
board.stop();
board.clearQueue();
switch cycleMode
    case "motion"
        board.setMotionCycle(cfg.silenceMs,cfg.subframes);
    case "burst"
        board.setBurstCycle(cfg.silenceMs,cfg.subframes);
    case "single"
        board.setBurstMode(true);
end
board.arm();
st = board.status();
bst = board.burstStatus();
check_rf(st);
assert(st.configured && (~isfield(st,'armed') || st.armed), ...
    'bench:DdsStatus','DDS 未配置或未使能。');
if cycleMode == "single"
    correct = bst.enabled && ~bst.cyclic && ~bst.motion && bst.silenceMs == 0;
else
    correct = bst.enabled && bst.cyclic && bst.motion == (cycleMode == "motion") && ...
        bst.subframes == cfg.subframes && round(bst.silenceMs*400000) == ticks;
end
assert(correct,'bench:DdsCycle','DDS 周期参数回读不匹配。');
result = struct('mode',mode,'cycleMode',cycleMode,'cycleMethod',method,'modelFile',cfg.modelFile, ...
    'status',st,'burstStatus',bst);
if isfield(cfg,'resultJsonPath') && strlength(string(cfg.resultJsonPath)) > 0
    [fid,msg] = fopen(cfg.resultJsonPath,'w','n','UTF-8');
    assert(fid >= 0,'bench:Output','%s',msg);
    closeFile = onCleanup(@() fclose(fid));
    fprintf(fid,'%s\n',jsonencode(result));
end
fprintf('DDS_COLDBOOT_CONFIG_PASS\n');
end

function check_rf(st)
assert(st.digitalDac && st.rfReady && ~st.rfFault, ...
    'bench:DdsRF','请核对数字 DAC 和 RF 状态。');
end

function release_board(board)
if isstruct(board)
    board.delete();
else
    delete(board);
end
end
