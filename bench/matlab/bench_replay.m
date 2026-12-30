function bench_replay(cfg)
%BENCH_REPLAY 执行双机箱角反与无人机回波回放的单个实验步骤。
%
% 功能说明：
%   编译检查和波形库准备不连接设备。LO 自测仅发标记。标定与回放共用
%   a4_r2 的布防握手和数据校验，离线成像只使用已验证的原始拍频。
% 输入参数：
%   cfg - 标量结构或 JSON 路径。action 为 check、prepare、simulate、markers、stop、run 或 eval。
% 输出参数：
%   无。实验文件写到 sessionDir，只有完整执行才打印 REPLAY_OK。
if ~isstruct(cfg), cfg = jsondecode(fileread(cfg,'Encoding','UTF-8')); end
folder = string(cfg.sessionDir);
if ~isfield(cfg,'focus'), cfg.focus = 'robust'; end
if ~isfield(cfg,'phaseMinPowerDb'), cfg.phaseMinPowerDb = -6; end
switch string(cfg.action)
    case "check"
        assert(usejava('jvm'),'bench:ReplayJvm','低延迟 UDP 客户端需要可用的 Java 运行环境。');
        java.lang.Thread.sleep(1);
        assert(isfile(cfg.modelFile) && ismethod('multilfm.Client','prepareBurst') && ...
            contains(fileread(which('multilfm.runSingleLfm')),'opts.OnArmed'),'bench:ReplayClient', ...
            '请指定与 a4_r2 配套的 -TxMatlab 和实际标定文件。');
        [~,~,~,~,d] = multilfm.compileSingleLfm18(cfg.modelFile,65-50/60);
        map = [14.8e9 18e9 18e9 -1 1;12e9 14.8e9 18e9 -1 2];
        s = multilfm.chassisPulse([12e9 18e9],4.5,map);
        verdict = "designer check needed";
        try
            multilfm.compileDac(s,ones(4096,2));
        catch err
            if ~strcmp(err.identifier,'MultiLFM:DacSlope'), rethrow(err); end
            verdict = "blocked: MultiLFM:DacSlope";
        end
        fprintf('4.5 us LO: %s. 100 us table compiled, first start %.4f us. No RF test.\n',verdict,d(1));
        writematrix(d,fullfile(folder,'dds_preview_us.csv'));
    case "prepare"
        prepare_library(folder,cfg.echoCache);
    case "simulate"
        bench_replay_simulate(cfg.libraryDir,cfg.modelFile,fullfile(folder,'offline'),cfg.focus,cfg.phaseMinPowerDb);
    case {"markers","stop"}
        h = struct('tx',struct('fsAwgHz',64e9),'awg',struct('useMock',false, ...
            'ipAddress',cfg.ipAddress,'visaAddress',"",'timeoutSec',20,'markerMode',"ch3_ch4", ...
            'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5],'binblockChunkSamples',640000));
        conn = hil_awg_connect(h);
        guard = onCleanup(conn.close);
        assert(contains(string(conn.query('*IDN?')),'M8195A'),'bench:ReplayAWG','AWG identification failed');
        if string(cfg.action)=="stop"
            hil_awg_stop(conn);
            board = multilfm.Client(cfg.hostIp,cfg.ddsIp);
            board.stop();
            board.clearQueue();
            st = board.status();
            assert(~st.armed && ~st.busy,'bench:ReplayStop','Confirm .1 is stopped');
        else
            % CH3+ 在帧头启动 setMotionCycle，1.2 ms 静默由 .1 产生。
            [stream,opts] = bench_replay_stream("markers");
            hil_awg_stream_upload(conn,stream,h,opts);
            conn.writeLine(':INIT:IMM');
            assert(str2double(conn.query('*OPC?'))==1 && startsWith(strip(string(conn.query(':SYST:ERR?'))),["0,","+0,"]));
        end
    case "run"
        q = cfg.replay;
        assert(q.laserConfirmed && isfile(q.report),'bench:ReplayConfirmation','Missing confirmation or calibration');
        r = jsondecode(fileread(q.report,'Encoding','UTF-8'));
        assert(isequal(r.passed,true) && strcmpi(r.modelFile,cfg.modelFile),'bench:ReplayModel','Wrong calibration or model');
        if string(q.kind)=="calibrate"
            assert(strcmp(r.preset,'selftest_dds') && isequal(r.lo.passed,true) && ...
                r.lo.expectedCount==r.lo.matchedCount && r.lo.matchedCount>0 && ...
                r.lo.missingCount==0 && r.lo.extraCount==0,'bench:ReplayLO','LO self-test incomplete');
            q.startUs = 65-50/60-r.lo.commonOffsetUs;
        else
            assert(strcmp(r.kind,'replay_pilot_v1') && r.targetMHz==50 && r.leadUs==q.leadUs && ...
                strcmpi(r.awgIp,cfg.ipAddress) && strcmpi(r.ddsIp,cfg.ddsIp), ...
                'bench:ReplayCalibration','Calibration does not match this bench');
            q.startUs = r.nextStartUs;
        end
        q.startUs = round(q.startUs*400)/400;
        validateattributes(q.startUs,{'numeric'},{'real','finite','scalar','>=',60,'<=',68});
        [~,~,~,~,delays] = multilfm.compileSingleLfm18(cfg.modelFile,q.startUs);
        writematrix(delays,fullfile(folder,'dds_delays_us.csv'));
        q.sid = cfg.sid;
        q.modelFile = cfg.modelFile;
        q.awgIp = cfg.ipAddress;
        q.ddsIp = cfg.ddsIp;
        q.rfStartUs = 65;
        q.mode = 'reconstructed_100us';
        q.reference = r;
        cfg.replay = q;
        writelines(string(jsonencode(q)),fullfile(folder,'replay_plan.json'),'Encoding','UTF-8');
        bench_raw_capture(cfg);
    case "eval"
        bench_replay_eval(folder,cfg.phaseMinPowerDb,false,cfg.focus);
    otherwise
        error('bench:ReplayAction','Unknown replay step');
end
fprintf('REPLAY_OK %s\n',cfg.action);
end

function prepare_library(folder,cache)
% 输入为未经角反校正、距离对齐或相位补偿的复数 HRRP。保留段间幅相与表观时延。
data = cell(2,1);
labels = ["corner","uav"];
counts = [20 520];
scales = zeros(1,2);
for i = 1:2
    x = load(fullfile(cache,labels(i)+".mat"),'h','cfg','prior');
    assert(isequal(size(x.h),[counts(i) 4096]) && all(isfinite(x.h),'all') && ...
        all(any(x.h~=0,2)) && x.cfg.fsHz==80e9 && x.cfg.lowHz==10e9 && x.cfg.highHz==18e9 && ...
        x.cfg.widthSec==6e-6 && abs(x.prior.beatOffsetHz*x.cfg.widthSec-4096)<1e-6, ...
        'bench:ReplaySource','请使用 scope_extract 原始缓存，检查频段、采样率和段数。');
    % 10–18 GHz 均匀扫频的后 3/4 对应 12–18 GHz。缓存是 LO*conj(RF)，
    % 因此取共轭后调制新载波。每组使用同一比例，不逐脉冲归一化。
    z = conj(ifft(ifftshift(x.h,2),[],2))*4096;
    z = z(:,1025:4096);
    for first = 1:32:size(z,1)
        ii = first:min(first+31,size(z,1));
        scales(i) = max(scales(i),max(abs(interpft(z(ii,:),51200,2)),[],'all'));
    end
    data{i} = single(0.90*z/scales(i));
end
env = vertcat(data{:});
meta = struct('mode',"reconstructed_100us",'sourceCache',string(cache),'samples',3072, ...
    'counts',counts,'groupPeaks',scales,'fsAwgHz',64e9,'widthUs',100,'rfStartUs',65, ...
    'rfBandGHz',[12 18],'sourceWidthUs',6,'sourceBandGHz',[10 18]);
save(fullfile(folder,'envelopes.mat'),'env','meta','-v7');
writelines(string(jsonencode(meta)),fullfile(folder,'replay.json'),'Encoding','UTF-8');
fprintf('Library: 20 corner and 520 UAV envelopes. 12-18 GHz reconstructed replay, 100 us.\n');
end
