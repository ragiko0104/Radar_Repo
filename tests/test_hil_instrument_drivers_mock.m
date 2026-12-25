function tests = test_hil_instrument_drivers_mock
%TEST_HIL_INSTRUMENT_DRIVERS_MOCK 验证 HIL 仪器协议、流传输和物理定标。
%
% 功能说明：
%   用独立的期望字节、完整命令序列和故障响应校验 AWG 三种输出模式
%   及 UXR 多档采样率，覆盖分块、面板读取、时基定位和单 PRI 本振评估。
%
% 输入参数：
%   无。在仓库根目录运行 runtests('tests/test_hil_instrument_drivers_mock.m')。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组。仅使用内存连接和临时文件。

tests = functiontests(localfunctions);
end

function setupOnce(tc)
root = fileparts(fileparts(mfilename('fullpath')));
if isempty(which('signal.LFM_wave'))
    tc.addTeardown(@path,path);
    run(fullfile(root,'startup_project.m'));
end
tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'bench','matlab')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'functions','hil')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'config')));
cfg = hil_default_config();
cfg.awg.useMock = true;
cfg.dso.useMock = true;
cfg.awg.amplitudeVpp = [0.25 0.5 0.75];
cfg.awg.offsetV = [-0.125 0 0.125];
cfg.awg.binblockChunkSamples = 512;
cfg.awg.markerPulseWidthSec = 517/64e9;
cfg.dso.readChunkSamples = 19;
tc.TestData.cfg = cfg;
end

function test_awg_none(tc)
verify_upload(tc,"none");
end

function test_awg_ch3(tc)
verify_upload(tc,"ch3");
end

function test_awg_ch3_ch4(tc)
verify_upload(tc,"ch3_ch4");
end

function verify_upload(tc,mode)
cfg = tc.TestData.cfg;
cfg.awg.markerMode = mode;
conn = hil_awg_connect(cfg);
[stream,idealCode] = sample_stream();
progress = zeros(stream.numChunks,2);
calls = zeros(1,stream.numChunks);
originalReader = stream.getChunk;
stream.getChunk = @observe_read;
info = hil_awg_stream_upload(conn,stream,cfg,struct('progressFcn',@update));
tc.verifyEqual(calls,ones(size(calls)));
tc.verifyEqual(progress,[(1:4).' repmat(4,4,1)]);
snap = conn.snapshot();
marker = mode ~= "none";
width = 1+double(marker);
tc.verifyEqual(snap.segmentSamples,2304);
tc.verifyEqual(info.totalSamples,2304);
tc.verifyEqual(info.totalBytesSent,2304*width);
tc.verifyEqual(info.numBinblocks,5);
tc.verifyEqual(info.numChunks,4);
tc.verifyEqual(info.peakScale,1.25);
tc.verifyEqual(info.markerMode,mode);
tc.verifyEqual(info.fsAwgHz,64e9);
tc.verifyGreaterThanOrEqual(info.elapsedSec,0);
tc.verifyEqual([snap.blocks.offsetSamples],[0 512 1024 1536 2048]);
tc.verifyEqual([snap.blocks.numBytes],[512 512 512 512 256]*width);
tc.verifyEqual(typecast(snap.segmentBytes(1:width:end),'int8'),idealCode);
if marker
    tc.verifyEqual(info.dataFormat,'int16');
    idx = (0:2303).';
    mask3 = idx < 517;
    mask4 = false(2304,1);
    if mode == "ch3_ch4"
        mask4 = (idx<517 | (idx>=762 & idx<1279) | (idx>=1505 & idx<2022) | ...
            idx>=2150) & idx<2187;
    end
    tc.verifyEqual(snap.segmentBytes(2:2:end),uint8(mask3)+2*uint8(mask4));
else
    tc.verifyEqual(info.dataFormat,'int8');
end
tc.verifyEqual(numel(snap.segmentBytes),2304*width);
tc.verifyEqual(sum([snap.blocks.byteSum]),sum(snap.segmentBytes));

log = ":OUTPut1 OFF";
dac = ":INST:DACM SING";
if marker
    log = [log; ":OUTPut3 OFF"; ":OUTPut4 OFF"];
    dac = ":INST:DACM MARK";
end
log = [log; ":ABOR"; dac; ":TRAC1:MMOD EXT"; ":INST:MEM:EXT:RDIV DIV1"; ...
    ":FREQ:RAST 64000000000"; ":TRACe1:DELete 1"; ":SYST:ERR?"; ...
    ":TRACe1:DEFine 1,2304"; ":SYST:ERR?"];
offsets = [0 512 1024 1536 2048];
sizes = [512 512 512 512 256]*width;
wire = compose(":TRACe1:DATA 1,%d,#%d%d",offsets(:), ...
    strlength(string(sizes(:))),sizes(:));
log = [log; wire; "*OPC?"; ":SYST:ERR?"; ":TRACe1:SELect 1"; ...
    ":VOLTage1:AMPLitude 0.25"; ":VOLTage1:OFFSet -0.125"; ":OUTPut1 ON"];
if marker
    log = [log; ":VOLTage3:AMPLitude 0.5"; ":VOLTage3:OFFSet 0"; ":OUTPut3 ON"];
    if mode == "ch3"
        log = [log; ":OUTPut4 OFF"];
    else
        log = [log; ":VOLTage4:AMPLitude 0.75"; ":VOLTage4:OFFSet 0.125"; ":OUTPut4 ON"];
    end
end
tc.verifyEqual(info.scpiLog,[log; ":INIT:IMM"; "*OPC?"; ":SYST:ERR?"]);
tc.verifyEqual(info.scpiLog,snap.scpiLog);

    function [analog,offset,count] = observe_read(k)
        calls(k) = calls(k)+1;
        [analog,offset,count] = originalReader(k);
    end
    function update(k,n)
        progress(k,:) = [k n];
    end
end

function [stream,idealCode] = sample_stream()
levels = [-1.3 -1 -0.5 0 0.5 1 1.3];
codes = int8([-127 -127 -64 0 64 127 127]);
idx = mod((0:2303).',7)+1;
analog = reshape(levels(idx),[],1);
idealCode = reshape(codes(idx),[],1);
analog(2188:end) = 0;
idealCode(2188:end) = 0;
plan = struct('totalSamplesAwg',2304,'rawSamplesAwg',2187,'fsAwgHz',64e9, ...
    'pulses',struct('offsetSamples',[0;762;1505;2150]));
stream = struct('plan',plan,'numChunks',4,'getChunk',@take,'peakScale',1.25);
    function [x,offset,count] = take(k)
        boundaries = [0 1 1019 1024 2304];
        offset = boundaries(k);
        count = boundaries(k+1)-offset;
        x = analog(offset+1:offset+count);
        if mod(k,2) == 0
            x = x.';
        end
    end
end

function test_awg_transport_defaults(tc)
%TEST_AWG_TRANSPORT_DEFAULTS 验证 M8195A 默认传输配置及 VXI-11 回退。
% 功能说明：检查 IP 去空白、Raw Socket 地址、默认分块及显式覆盖。
% 输入参数：tc - 1×1 matlab.unittest.TestCase 测试实例。
% 输出参数：无，由测试框架记录断言结果。
awg = struct('useMock',true,'ipAddress'," 192.168.1.4 ");
cfg = hil_default_config(struct('awg',awg));
conn = hil_awg_connect(cfg);
tc.addTeardown(conn.close);
tc.verifyEqual(conn.visaAddress,"TCPIP0::192.168.1.4::5025::SOCKET");
tc.verifyEqual(cfg.awg.binblockChunkSamples,8 * 1024 * 1024);

awg.visaAddress = "TCPIP0::awg.example::inst0::INSTR";
awg.binblockChunkSamples = 512000;
cfg = hil_default_config(struct('awg',awg));
legacy = hil_awg_connect(cfg);
tc.addTeardown(legacy.close);
tc.verifyEqual(legacy.visaAddress,awg.visaAddress);
tc.verifyEqual(cfg.awg.binblockChunkSamples,awg.binblockChunkSamples);
end

function test_awg_reuse_and_minimum_blocks(tc)
cfg = tc.TestData.cfg;
conn = hil_awg_connect(cfg);
stream = rmfield(sample_stream(),'peakScale');
cfg.awg.binblockChunkSamples = 256;
conn.enqueueError('-224,"Segment 1 does not exist"');
info = hil_awg_stream_upload(conn,stream,cfg);
tc.verifyTrue(isnan(info.peakScale));
tc.verifyEqual(info.numBinblocks,5);
cfg.awg.markerMode = "none";
second = hil_awg_stream_upload(conn,stream,cfg);
tc.verifyEqual(second.scpiLog(1:4),[":OUTPut1 OFF";":OUTPut3 OFF";":OUTPut4 OFF";":ABOR"]);
tc.verifyFalse(any(second.scpiLog==":OUTPut3 ON" | second.scpiLog==":OUTPut4 ON"));
tc.verifyEqual(numel(conn.snapshot().segmentBytes),2304);
tc.verifyEqual(numel(conn.getLog()),numel(info.scpiLog)+numel(second.scpiLog));
cfg.awg.visaAddress = "TCPIP0::awg.example::hislip0::INSTR";
other = hil_awg_connect(cfg);
tc.verifyEqual(other.visaAddress,cfg.awg.visaAddress);
tc.verifyEmpty(other.getLog());
conn.close();
tc.verifyError(@()conn.query('*OPC?'),'hil:AwgClosed');
tc.verifyEqual(other.query('*OPC?'),"1");
end

function test_awg_errors_and_rollback(tc)
cfg = tc.TestData.cfg;
stream = sample_stream();
conn = hil_awg_connect(cfg);
% 上传握手和启动握手分别故障，区分开启前拦截与开启后回退。
for goodReplies = [2 3]
    for k = 1:goodReplies
        conn.enqueueError('+0,"No error"');
    end
    conn.enqueueError('-222,"Data out of range"');
    tc.verifyError(@()hil_awg_stream_upload(conn,stream,cfg),'hil:AwgScpi');
    log = conn.getLog();
    if goodReplies == 2
        tc.verifyFalse(any(log==":INIT:IMM" | log==":OUTPut1 ON"));
    else
        tc.verifyEqual(log(end-3:end),[":ABOR";":OUTPut1 OFF";":OUTPut3 OFF";":OUTPut4 OFF"]);
    end
end
conn.enqueueError('-113,"Undefined header"');
tc.verifyError(@()hil_awg_stream_upload(conn,stream,cfg),'hil:AwgScpi');
end

function test_awg_stream_gap_and_early_end(tc)
cfg = tc.TestData.cfg;
conn = hil_awg_connect(cfg);
stream = sample_stream();
stream.numChunks = 3;
tc.verifyError(@()hil_awg_stream_upload(conn,stream,cfg),'hil:AwgStreamLength');
stream.getChunk = @(k) deal(zeros(256,1),k*256,256);
tc.verifyError(@()hil_awg_stream_upload(conn,stream,cfg),'hil:AwgStreamRange');
tc.verifyFalse(any(conn.getLog()==":OUTPut1 ON"));
end

function test_awg_incomplete_handshake(tc)
cfg = tc.TestData.cfg;
conn = hil_awg_connect(cfg);
original = conn.query;
conn.query = @(cmd) override_reply(original,cmd,"*OPC?","0");
tc.verifyError(@()hil_awg_stream_upload(conn,sample_stream(),cfg),'hil:AwgOpc');
tc.verifyFalse(any(conn.getLog()==":INIT:IMM"));
end

function test_awg_large_mock_summary(tc)
conn = hil_awg_connect(tc.TestData.cfg);
conn.writeLine(':TRACe1:DEFine 1,33554432');
conn.writeBinblock(':TRACe1:DATA 1,33553920,',repmat(int8(-1),512,1));
s = conn.snapshot();
tc.verifyEmpty(s.segmentBytes);
tc.verifyEqual(s.blocks,struct('offsetSamples',33553920,'numBytes',512,'byteSum',512*255));
end

function test_scope_1g(tc)
verify_scope(tc,1e9,"EXT","inst0");
end

function test_scope_200m(tc)
verify_scope(tc,200e6,"CHAN2","hislip0");
end

function test_scope_50m(tc)
%TEST_SCOPE_50M 验证全周期长窗使用的 50 MSa/s 档位。
% 功能说明：用模拟 AUX 触发检查采样率、点数命令及波形头定标。
% 输入参数：tc 为 1×1 matlab.unittest.TestCase。
% 输出参数：无，通过断言核对采集结果和命令序列。
verify_scope(tc,50e6,"AUX","inst0");
end

function test_scope_segmented_auto_points(tc)
%TEST_SCOPE_SEGMENTED_AUTO_POINTS 验证 CH2 分段采集先解除手动点数锁定。
% 功能说明：模拟 18 段 RV 采集，检查切换模式前解锁，分段时保持自动点数。
% 输入参数：tc 为 1×1 matlab.unittest.TestCase。
% 输出参数：无，核对采集配置命令顺序。
cfg = tc.TestData.cfg;
cfg.dso.channel = 2;
cfg.dso.segmentCount = 18;
cfg.dso.sampleRateHz = 200e6;
cfg.dso.captureDurationSec = 1.3e-3;
cfg.dso.triggerSource = "AUX";
conn = hil_dso_connect(cfg,struct('voltageV',zeros(2,18)));
release = onCleanup(@() conn.close());
c = hil_dso_capture(conn,cfg,struct('rawOutput',true));
tc.verifyFalse(isfield(c,'segmentTimeOriginsSec'));
config = startsWith(c.scpiLog,[":ACQuire:POINts",":ACQuire:MODE", ...
    ":ACQuire:SEGMented:COUNt",":ACQuire:SRATe",":TIMebase:RANGe"]);
tc.verifyEqual(c.scpiLog(config),[":ACQuire:POINts:ANALog:AUTO ON"; ...
    ":ACQuire:MODE SEGMented";":ACQuire:SEGMented:COUNt 18"; ...
    ":ACQuire:SRATe:ANALog:AUTO OFF";":ACQuire:SRATe:ANALog 200000000"; ...
    ":TIMebase:RANGe 0.0013";":ACQuire:MODE RTIM"]);
end

function test_scope_rtim_loop(tc)
%TEST_SCOPE_RTIM_LOOP 验证四帧循环单发的触发顺序、波形和主机时间戳。
% 功能说明：模拟独立触发的亚样点偏移，核对 WORD 和 BYTE 的逐帧时间原点，
%           并验证其余时基、点数和垂直定标仍须一致。
% 输入参数：tc 为 1×1 matlab.unittest.TestCase。
% 输出参数：无，核对逐帧数据、时间戳 (s) 和 SCPI 日志。
cfg = tc.TestData.cfg;
cfg.dso.multiFrameMode = "rtim_loop";
cfg.dso.segmentCount = 4;
cfg.dso.sampleRateHz = 200e6;
cfg.dso.captureDurationSec = 2e-7;
cfg.dso.triggerSource = "IMMEDIATE";
codes = reshape(-80:79,40,4);
wave = struct('segments',codes/128,'yinc',1/128,'xref',3,'segmentTimestampsSec',(9:12).');
xinc = 1/cfg.dso.sampleRateHz;
xorgSec = [0; 0.25; -0.25; 0.125]*xinc;
expectedOriginsSec = xorgSec - wave.xref*xinc;
conn = hil_dso_connect(cfg,wave);
release = onCleanup(@() conn.close());
original = conn.query;
mismatchField = [];
conn.query = @frame_query;
c = hil_dso_capture(conn,cfg);
tc.verifyEqual(c.multiFrameMode,"rtim_loop");
tc.verifyEqual(c.segmentCount,4);
tc.verifyEqual(c.voltageV,single(wave.segments));
tc.verifySize(c.segmentTimeOriginsSec,[4 1]);
tc.verifyClass(c.segmentTimeOriginsSec,'double');
tc.verifyEqual(c.segmentTimeOriginsSec,expectedOriginsSec);
tc.verifyEqual(c.timeOriginSec,expectedOriginsSec(1));
times = c.segmentTimestampsSec;
tc.verifySize(times,[4 1]);
tc.verifyClass(times,'double');
tc.verifyEqual(times(1),0);
tc.verifyTrue(isreal(times) && all(isfinite(times)) && all(times >= 0) && all(diff(times) >= 0));
tc.verifyGreaterThan(times(end),0);
tc.verifyFalse(any(contains(upper(c.scpiLog),["SEGM","TTAG"])));
setup = [":ACQuire:MODE RTIM";":ACQuire:POINts:ANALog:AUTO OFF"; ...
    ":ACQuire:POINts:ANALog 40";":TRIGger:SWEep AUTO";":WAVeform:SOURce CHANnel1"; ...
    ":WAVeform:FORMat WORD";":WAVeform:BYTeorder LSBFirst";":WAVeform:STReaming OFF"];
frame = [":SINGle";":TRIGger:FORCe";"*OPC?";":ADER?";":PDER?";":WAVeform:PREamble?"; ...
    ":WAVeform:DATA? 1,19";":WAVeform:DATA? 20,19";":WAVeform:DATA? 39,2"];
expected = [setup;repmat(frame,4,1)];
tc.verifyEqual(c.scpiLog(ismember(c.scpiLog,expected)),expected);
cfg.dso.waveformFormat = "BYTE";
raw = hil_dso_capture(conn,cfg,struct('rawOutput',true));
tc.verifyEqual(raw.rawWord,uint8(mod(codes,256)));
tc.verifyEqual(raw.segmentTimeOriginsSec,expectedOriginsSec);
tc.verifyFalse(any(contains(upper(conn.getLog()),["SEGM","TTAG"])));

% 同样的 xorg 偏移在硬件分段模式下仍须报错。
segCfg = cfg;
segCfg.dso.multiFrameMode = "segmented";
segCfg.dso.triggerSource = "AUX";
tc.verifyError(@() hil_dso_capture(conn,segCfg),'hil:DsoPreamble');

% 第二帧分别改变 points、xinc、xref、yinc、yorg、yref，保持各字段单独合法。
for mismatchField = [3 5 7 8 9 10]
    conn = hil_dso_connect(cfg,wave);
    original = conn.query;
    conn.query = @frame_query;
    tc.verifyError(@() hil_dso_capture(conn,cfg),'hil:DsoPreamble');
end

    function reply = frame_query(cmd)
        %FRAME_QUERY 按帧替换模拟波形头中的时间原点及指定字段。
        % 功能说明：保留原始查询日志，复用连接时每四帧重复一次偏移序列。
        % 输入参数：cmd 为 SCPI 命令文本标量。
        % 输出参数：reply 为 1×1 string，模拟仪器响应。
        reply = original(cmd);
        if ~strcmp(cmd,':WAVeform:PREamble?'), return; end
        idx = mod(nnz(conn.getLog() == string(cmd))-1,numel(xorgSec))+1;
        fields = split(reply,",");
        fields(6) = sprintf('%.17g',xorgSec(idx));
        if idx == 2 && ~isempty(mismatchField)
            fields(mismatchField) = "2";
        end
        reply = join(fields,",");
    end
end

function test_scope_rtim_loop_errors(tc)
%TEST_SCOPE_RTIM_LOOP_ERRORS 验证模式校验和第二帧异常时的清理。
% 功能说明：模拟块损坏、处理超时和定标变化，确认停止采集、断开且不切换模式。
% 输入参数：tc 为 1×1 matlab.unittest.TestCase。
% 输出参数：无，核对异常标识和停止命令。
cfg = tc.TestData.cfg;
cfg.dso.segmentCount = 3;
cfg.dso.captureDurationSec = 1e-6;
cfg.dso.timeoutSec = 0.01;
cfg.dso.multiFrameMode = "invalid";
conn = hil_dso_connect(cfg);
tc.verifyError(@() hil_dso_capture(conn,cfg),'MATLAB:validators:mustBeMember');
cfg.dso.multiFrameMode = "rtim_loop";
tc.verifyError(@() hil_dso_capture(conn,cfg,struct('configureInstrument',false)),'hil:DsoCaptureMode');
tc.verifyEmpty(conn.getLog());
% 模拟损坏的块头，未读完的响应会让 mock 拒绝 STOP，仍须保留块错误并断开。
conn.readBytes = damaged_reader(uint8('#0'));
tc.verifyError(@() hil_dso_capture(conn,cfg),'hil:DsoBlockHeader');
log = conn.getLog();
tc.verifyEqual(log(end),":STOP");
tc.verifyFalse(any(contains(upper(log),["SEGM","TTAG"])));
tc.verifyError(@() conn.query('*OPC?'),'hil:DsoClosed');
for fault = ["hil:DsoTimeout","hil:DsoPreamble"]
    conn = hil_dso_connect(cfg,struct('voltageV',zeros(4,3),'yinc',1));
    original = conn.query;
    conn.query = @second_frame_fault;
    tc.verifyError(@() hil_dso_capture(conn,cfg),fault);
    log = conn.getLog();
    tc.verifyEqual(nnz(log == ":SINGle"),2);
    tc.verifyEqual(nnz(startsWith(log,":WAVeform:DATA?")),1);
    tc.verifyEqual(nnz(log == ":ACQuire:MODE RTIM"),1);
    tc.verifyFalse(any(contains(upper(log),["SEGM","TTAG"])));
    tc.verifyEqual(log(end),":STOP");
    tc.verifyError(@() conn.query('*OPC?'),'hil:DsoClosed');
end

    function reply = second_frame_fault(cmd)
        %SECOND_FRAME_FAULT 在第二帧注入指定故障。
        % 功能说明：保留真实查询日志，仅覆盖第二帧的处理状态或波形头。
        % 输入参数：cmd 为 SCPI 命令文本标量。
        % 输出参数：reply 为 1×1 string，模拟仪器响应。
        reply = original(cmd);
        if nnz(conn.getLog() == ":SINGle") ~= 2, return; end
        if fault == "hil:DsoTimeout" && strcmp(cmd,':PDER?')
            reply = "0";
        elseif fault == "hil:DsoPreamble" && strcmp(cmd,':WAVeform:PREamble?')
            reply = "2,1,4,1,1e-9,0,0,2,0,0";
        end
    end
end

function test_scope_single_channel_config(tc)
%TEST_SCOPE_SINGLE_CHANNEL_CONFIG 验证单通道开关的默认值和输入约束。
% 功能说明：检查数值开关转换为逻辑标量，并拒绝非二值或非标量输入。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查配置字段与校验错误。
tc.verifyFalse(tc.TestData.cfg.dso.singleChannelOnly);
makeConfig = @(value) hil_default_config(struct('dso',struct('singleChannelOnly',value)));
for value = [0 1]
    cfg = makeConfig(value);
    tc.verifyEqual(cfg.dso.singleChannelOnly,logical(value));
end
tc.verifyError(@() makeConfig(2),'MATLAB:expectedBinary');
tc.verifyError(@() makeConfig([true false]),'MATLAB:expectedScalar');
end

function test_scope_160g_channel4(tc)
%TEST_SCOPE_160G_CHANNEL4 验证通用 HIL 仍支持四通道仪器。
% 功能说明：使用模拟波形验证 160 GSa/s 请求和 AUX 触发。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查模拟 SCPI 命令和波形头。
cfg = hil_default_config(struct('dso',struct('useMock',true,'channel',4,'sampleRateHz',160e9, ...
    'captureDurationSec',1e-6,'triggerSource',"AUX",'singleChannelOnly',true)));
conn = hil_dso_connect(cfg,scope_wave(160e9));
c = hil_dso_capture(conn,cfg);
tc.verifyEqual(c.channel,4);
tc.verifyEqual(c.sampleRateHz,160e9,'AbsTol',eps(160e9));
tc.verifyEqual(c.scpiLog(startsWith(c.scpiLog,":CHANnel")),":CHANnel4:DISPlay ON");
tc.verifyTrue(all(ismember([":WAVeform:SOURce CHANnel4",":ACQuire:SRATe:ANALog 160000000000", ...
    ":TRIGger:EDGE:SOURce AUX"],c.scpiLog)));
end

function test_scope_timebase_position(tc)
cfg = tc.TestData.cfg;
tc.verifyEmpty(cfg.dso.timebasePositionSec);
cfg.dso.sampleRateHz = 40e9;
cfg.dso.captureDurationSec = 1e-3;
conn = hil_dso_connect(cfg,scope_wave(40e9));
for sec = [1.2e-3 0 -1e-6]
    cfg.dso.timebasePositionSec = sec;
    c = hil_dso_capture(conn,cfg);
    tc.verifyEqual(c.scpiLog(startsWith(c.scpiLog,":TIMebase:")), ...
        [":TIMebase:RANGe 0.001";":TIMebase:REFerence LEFT";compose(":TIMebase:POSition %.15g",sec)]);
    tc.verifyTrue(any(c.scpiLog == ":ACQuire:POINts:ANALog 40000000"));
end
c = hil_dso_capture(conn,cfg,struct('configureInstrument',false));
tc.verifyFalse(any(startsWith(c.scpiLog,":TIMebase:")));
cfg.dso.timebasePositionSec = Inf;
tc.verifyError(@()hil_dso_capture(conn,cfg),'MATLAB:expectedFinite');
tc.verifyError(@()hil_default_config(struct('dso',cfg.dso)),'MATLAB:expectedFinite');
cfg.dso = rmfield(cfg.dso,'timebasePositionSec');
c = hil_dso_capture(conn,cfg);
tc.verifyFalse(any(startsWith(c.scpiLog,":TIMebase:POSition")));
cfg.dso.captureDurationSec = [];
c = hil_dso_capture(conn,cfg);
tc.verifyTrue(any(c.scpiLog == ":TIMebase:POSition 0"));
cfg.dso.timebasePositionSec = 1.2e-3;
c = hil_dso_capture(conn,cfg);
tc.verifyEqual(c.scpiLog(startsWith(c.scpiLog,":TIMebase:POSition")),":TIMebase:POSition 0.0012");
end

function test_lo_eval_mock_40g_ten_peaks(tc)
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
fs = 40e9;
delaysUs = [66.5725 132.8225 199.905 266.155 333.2375 432.8225 499.905 566.155 666.5725 799.4875];
file = fullfile(tmp.Folder,'lo_pushed_table.json');
writelines(jsonencode(struct('lo_quantized_delays_us',delaysUs)),file);
pulse = single(signal.LFM_wave(12e9,18e9,100e-6,0,fs));
v = zeros(40e6,1,'single');
for delayUs = delaysUs
    idx = round(delayUs*1e-6*fs)+(1:numel(pulse));
    v(idx) = v(idx)+pulse;
end
% 模拟示波器位置与设定值相差 37.5 ns，绝对误差应保留该偏差。
wave = struct('voltageV',v,'xorg',1.2e-3+37.5e-9,'xinc',1/fs);
opts = struct('sessionDir',tmp.Folder,'pushedTableJson',file,'noPlots',true,'sampleRateHz',fs, ...
    'useMock',true,'mockWaveform',wave,'targetsJson',fullfile(tmp.Folder,'unused.json'));
log = evalc('r = bench_lo_eval(opts);');
tc.verifySubstring(log,'LO_EVAL_PASS');
tc.verifyEqual(r.channel,2);
tc.verifyEqual(r.sampleRateHz,fs,'AbsTol',eps(fs));
tc.verifyTrue(r.passed);
tc.verifyEqual([r.expectedCount r.matchedCount r.missingCount r.extraCount],[10 10 0 0]);
tc.verifyEqual(r.expectedDelaysUs,delaysUs.','AbsTol',1e-10);
tc.verifyEqual(r.maxAbsErrUs,0.0375,'AbsTol',1e-4);
tc.verifyLessThan(r.maxRelErrUs,1e-4);
tc.verifyLessThanOrEqual(r.rmsRelErrUs,r.maxRelErrUs);
tc.verifyEqual(r.samples,40e6);
tc.verifyEqual(r.pngPath,"");
saved = jsondecode(fileread(r.jsonPath));
tc.verifyTrue(saved.passed);
tc.verifyEqual(saved.channel,2);
tc.verifyEqual(saved.matchedCount,10);
end

function test_lo_eval_default_no_peaks(tc)
%TEST_LO_EVAL_DEFAULT_NO_PEAKS 验证默认采集配置和零波形的漏检报告。
% 功能说明：检查 40 GSa/s 下保留其他通道显示、请求点数和默认触发参数。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查 SCPI 命令和评估结果。
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
cfg = struct('sessionDir',tmp.Folder,'useMock',true,'noPlots',true);
log = evalc('[r,scpiLog] = bench_lo_eval(cfg);');
tc.verifySubstring(log,'LO_EVAL_FAIL');
tc.verifyEqual(r.channel,2);
% 只用默认的 1024 点零波形，按 SCPI 命令核对完整 PRI 的请求点数。
tc.verifyEqual(r.samples,1024);
tc.verifyEqual(r.sampleRateHz,40e9,'AbsTol',eps(40e9));
tc.verifyEqual(scpiLog(startsWith(scpiLog,":CHANnel")),":CHANnel2:DISPlay ON");
tc.verifyTrue(any(scpiLog == ":ACQuire:SRATe:ANALog 40000000000"));
tc.verifyTrue(any(scpiLog == ":ACQuire:POINts:ANALog 40000000"));
tc.verifyTrue(all(ismember([":TRIGger:EDGE:SOURce AUX",":TRIGger:EDGE:SLOPe NEG", ...
    ":TRIGger:LEVel AUX,0.4"],scpiLog)));
tc.verifyEqual(scpiLog(startsWith(scpiLog,":WAVeform:SOURce")),":WAVeform:SOURce CHANnel2");
tc.verifyEqual([r.expectedCount r.matchedCount r.missingCount r.extraCount],[10 0 10 0]);
tc.verifyEqual(r.expectedDelaysUs(1:2),[67-1/3;401/3-0.75],'AbsTol',1e-9);
tc.verifyFalse(r.passed);
tc.verifyTrue(all(r.status == "MISSING"));
tc.verifyTrue(isnan(r.maxAbsErrUs));
tc.verifyTrue(isfile(r.jsonPath));
end

function test_lo_eval_80g_single_channel(tc)
%TEST_LO_EVAL_80G_SINGLE_CHANNEL 验证 80 GSa/s 下 CH2 的单通道采集。
% 功能说明：使用短模拟记录，核对 AUX 触发时释放内存和请求 1 ms 的命令顺序。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查采集配置命令和触发源。
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
cfg = struct('sessionDir',tmp.Folder,'useMock',true,'noPlots',true, ...
    'channel',2,'triggerSource',"AUX",'sampleRateHz',80e9,'captureDurationSec',1e-3);
evalc('[r,scpiLog] = bench_lo_eval(cfg);');
tc.verifyEqual(r.channel,cfg.channel);
tc.verifyEqual(r.sampleRateHz,cfg.sampleRateHz,'AbsTol',eps(cfg.sampleRateHz));
expected = [":SYSTem:HEADer OFF"; ":STOP"; "*CLS"; ":CHANnel1:DISPlay OFF"; ":CHANnel2:DISPlay ON"; ...
    ":ACQuire:POINts:ANALog:AUTO ON"; ":SYST:ERR?"; ":ACQuire:SRATe:ANALog:AUTO OFF"; ...
    ":ACQuire:SRATe:ANALog 80000000000"; ":TIMebase:RANGe 0.001"; ...
    ":TIMebase:REFerence LEFT"; ":TIMebase:POSition 0.0012"; ":SYST:ERR?"; ...
    ":ACQuire:POINts:ANALog:AUTO OFF"; ":SYST:ERR?"; ":ACQuire:POINts:ANALog 80000000"];
tc.verifyEqual(scpiLog(1:numel(expected)),expected);
tc.verifyTrue(any(scpiLog == ":TRIGger:EDGE:SOURce AUX"));
end

function test_lo_eval_channel_override(tc)
%TEST_LO_EVAL_CHANNEL_OVERRIDE 验证 CH1 高采样率采集时保留 CH2 触发源。
% 功能说明：用 160 GSa/s 模拟采集检查通道显示、边沿触发与保存结果。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查 SCPI 命令和报告通道。
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
cfg = struct('sessionDir',tmp.Folder,'channel',1,'useMock',true,'noPlots',true, ...
    'sampleRateHz',160e9,'captureDurationSec',0.25e-3, ...
    'triggerSource',"CHAN2",'triggerSlope',"POS",'triggerLevelV',0.25);
evalc('[r,scpiLog] = bench_lo_eval(cfg);');
tc.verifyEqual(r.channel,1);
tc.verifyEqual(r.sampleRateHz,160e9,'AbsTol',eps(160e9));
tc.verifyEqual(scpiLog(startsWith(scpiLog,":CHANnel")),":CHANnel1:DISPlay ON");
tc.verifyTrue(all(ismember([":TRIGger:EDGE:SOURce CHAN2",":TRIGger:EDGE:SLOPe POS", ...
    ":TRIGger:LEVel CHAN2,0.25"],scpiLog)));
tc.verifyEqual(scpiLog(startsWith(scpiLog,":WAVeform:SOURce")),":WAVeform:SOURce CHANnel1");
saved = jsondecode(fileread(r.jsonPath));
tc.verifyEqual(saved.channel,1);
end

function test_lo_eval_invalid_channel(tc)
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
% 离线分支不经过示波器驱动，须在读取文件前由入口拒绝非法通道。
cfg = struct('sessionDir',tmp.Folder,'channel',0,'captureMatPath',fullfile(tmp.Folder,'unused.mat'));
tc.verifyError(@() bench_lo_eval(cfg),'MATLAB:notGreaterEqual');
cfg.channel = 5;
tc.verifyError(@() bench_lo_eval(cfg),'MATLAB:notLessEqual');
cfg.channel = 1.5;
tc.verifyError(@() bench_lo_eval(cfg),'MATLAB:expectedInteger');
cfg.captureMatPath = "";
cfg.useMock = true;
for channel = [3 4]
    cfg.channel = channel;
    tc.verifyError(@() bench_lo_eval(cfg),'MATLAB:notLessEqual');
end
end

function test_lo_eval_offline_priors_and_verdict(tc)
tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
fs = 40e9;
pulse = single(signal.LFM_wave(12e9,18e9,100e-6,0,fs));
capture = struct('voltageV',[zeros(200000,1,'single');pulse;zeros(200000,1,'single')], ...
    'sampleRateHz',fs,'timeOriginSec',0,'channel',4);
matFile = fullfile(tmp.Folder,'scope.mat');
save(matFile,'capture','-v6');
truth = fullfile(tmp.Folder,'targets_truth.json');
writelines('{"targets":[{"R0_m":800,"v_radial_mps":10}]}',truth);
cfg = struct('sessionDir',tmp.Folder,'captureMatPath',matFile,'targetsJson',truth, ...
    'timebasePositionSec',0,'noPlots',false);
path = fullfile(tmp.Folder,'input.json');
writelines(jsonencode(cfg),path);
[r,scpiLog] = bench_lo_eval(path);
tc.verifyEmpty(scpiLog);
tc.verifyEqual(r.channel,4);
saved = jsondecode(fileread(r.jsonPath));
tc.verifyEqual(saved.channel,4);
tc.verifyTrue(r.passed);
tc.verifyEqual(r.expectedDelaysUs,5,'AbsTol',1e-10);
tc.verifyTrue(isfile(r.pngPath));
cfg.noPlots = true;
cfg.pushedTableJson = fullfile(tmp.Folder,'lo_pushed_table.json');
writelines(jsonencode(struct('lo_active_targets',1,'lo_quantized_delays_us',[5.1 900*ones(1,9)])), ...
    cfg.pushedTableJson);
cfg.absToleranceUs = 0.01;
log = evalc('r = bench_lo_eval(cfg);');
tc.verifySubstring(log,'LO_EVAL_FAIL');
tc.verifyFalse(r.passed);
tc.verifyEqual([r.expectedCount r.matchedCount],[1 1]);
tc.verifyEqual(r.maxAbsErrUs,0.1,'AbsTol',1e-4);
tc.verifyEqual(r.status,"FAIL_ABS");
writelines('{"lo_active_targets":2,"lo_quantized_delays_us":[5]}',cfg.pushedTableJson);
tc.verifyError(@() bench_lo_eval(cfg),'bench:LoTable');
end

function wave = scope_wave(rate)
wave = struct('xinc',1/rate,'xorg',-2.7e-6,'xref',7,'yinc',2^-14, ...
    'yorg',0.125,'yref',-23,'voltageV',0.8*sin((0:102).'*0.37)+0.0317);
end

function verify_scope(tc,rate,trigger,interface)
%VERIFY_SCOPE 核对模拟示波器单次采集的完整命令序列与波形定标。
% 功能说明：按指定采样率和触发源采集已知波形，逐项检查波形头和分块读取。
% 输入参数：tc 为 1×1 matlab.unittest.TestCase，rate 为标量 double (Hz)，
%           trigger 和 interface 分别为触发源和连接接口，均为标量 string。
% 输出参数：无，检查采集结果与 SCPI 日志。
cfg = tc.TestData.cfg;
cfg.dso.sampleRateHz = rate;
cfg.dso.triggerSource = trigger;
cfg.dso.interface = interface;
cfg.dso.captureDurationSec = 2e-6;
wave = scope_wave(rate);
conn = hil_dso_connect(cfg,wave);
tc.verifyEqual(conn.visaAddress,"TCPIP0::"+cfg.dso.ipAddress+"::"+interface+"::INSTR");
c = hil_dso_capture(conn,cfg);
tc.verifyEqual(c.sampleRateHz,1/wave.xinc);
tc.verifyEqual(c.xinc,wave.xinc);
tc.verifyEqual(c.timeOriginSec,wave.xorg-wave.xref*wave.xinc);
tc.verifyLessThan(max(abs(double(c.voltageV)-wave.voltageV)),wave.yinc);
tc.verifySize(c.voltageV,[103 1]);
tc.verifyClass(c.voltageV,'single');
tc.verifyClass(c.capturedAt,'datetime');
tc.verifyEqual(c.channel,1);
tc.verifyEqual(c.triggerSource,trigger);
tc.verifyEqual([c.preamble.format c.preamble.type c.preamble.points c.preamble.count],[2 1 103 1]);
tc.verifyEqual([c.preamble.xinc c.preamble.xorg c.preamble.xref],[wave.xinc wave.xorg wave.xref]);
tc.verifyEqual([c.preamble.yinc c.preamble.yorg c.preamble.yref],[wave.yinc wave.yorg wave.yref]);
tc.verifyEqual(numel(c.preamble.extraFields),14);
tc.verifyEqual(c.preamble.frameModel,"UXR Mock");
tc.verifyEqual([c.preamble.completion c.preamble.xUnits c.preamble.yUnits],[100 2 1]);
src = trigger;
if src == "EXT"
    src = "AUX";
end
expected = [":SYSTem:HEADer OFF"; ":STOP"; "*CLS"; ":CHANnel1:DISPlay ON"; ...
    ":ACQuire:POINts:ANALog:AUTO ON"; ":SYST:ERR?"; ":ACQuire:SRATe:ANALog:AUTO OFF"; ...
    compose(":ACQuire:SRATe:ANALog %d",rate); ":TIMebase:RANGe 2e-06"; ":SYST:ERR?"; ...
    ":ACQuire:POINts:ANALog:AUTO OFF"; ":SYST:ERR?"; compose(":ACQuire:POINts:ANALog %d",2e-6*rate); ...
    ":TRIGger:MODE EDGE"; ":TRIGger:SWEep TRIGgered"; ":TRIGger:EDGE:SOURce "+src; ...
    ":TRIGger:EDGE:SLOPe POS"; ":TRIGger:LEVel "+src+",0.2"; ":SYST:ERR?"; ":SINGle"; "*OPC?"; ...
    ":ADER?"; ":PDER?"; ...
    ":WAVeform:SOURce CHANnel1"; ":WAVeform:FORMat WORD"; ":WAVeform:BYTeorder LSBFirst"; ...
    ":WAVeform:STReaming OFF"; ":SYST:ERR?"; ":WAVeform:PREamble?"; ...
    ":WAVeform:DATA? 1,19"; ":WAVeform:DATA? 20,19"; ":WAVeform:DATA? 39,19"; ...
    ":WAVeform:DATA? 58,19"; ":WAVeform:DATA? 77,19"; ":WAVeform:DATA? 96,8"; ":SYST:ERR?"];
tc.verifyEqual(c.scpiLog,expected);
end

function test_scope_panel_and_mat(tc)
%TEST_SCOPE_PANEL_AND_MAT 验证面板读取与 MAT 文件保存。
% 功能说明：启用单通道选项后仅读取面板，确认不清错、不更改显示和采集设置。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查 SCPI 日志和保存结果。
cfg = tc.TestData.cfg;
cfg.dso.singleChannelOnly = true;
cfg.dso.visaAddress = "TCPIP0::scope.example::hislip0::INSTR";
wave = scope_wave(200e6);
conn = hil_dso_connect(cfg,wave);
tc.verifyEqual(conn.visaAddress,cfg.dso.visaAddress);
folder = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
path = fullfile(folder.Folder,'capture.mat');
c = hil_dso_capture(conn,cfg,struct('configureInstrument',false,'saveMatPath',path));
tc.verifyEqual(c.sampleRateHz,200e6);
tc.verifyEqual(c.triggerSource,"AUX");
tc.verifyEqual(c.scpiLog(2),":STOP");
tc.verifyFalse(any(startsWith(c.scpiLog, ...
    ["*CLS",":CHANnel",":ACQuire",":TIMebase",":SINGle",":ADER?",":PDER?"])));
tc.verifyEqual(load(path,'capture').capture,c);
conn.close();
tc.verifyError(@()conn.query('*OPC?'),'hil:DsoClosed');
end

function test_scope_auto_duration_and_trigger(tc)
%TEST_SCOPE_AUTO_DURATION_AND_TRIGGER 验证自动采集时长与触发流程。
% 功能说明：核对不同波形的采集点数、外触发源和强制触发后的等待顺序。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查模拟 SCPI 日志。
cfg = tc.TestData.cfg;
cfg.simCfg.isar.Na = 3;
cfg.simCfg.isar.Ta = 1e-6;
cfg.simCfg.rv.Na = 5;
cfg.simCfg.rv.Ta = 1e-6;
for mode = ["isar_rf","rv_bb_200m"]
    cfg.tx.waveformType = mode;
    if startsWith(mode,"isar")
        cfg.dso.triggerSource = "IMMEDIATE";
        timing = cfg.simCfg.isar;
    else
        cfg.dso.triggerSource = "AUX";
        timing = cfg.simCfg.rv;
    end
    duration = timing.Na*timing.Ta*1.1;
    c = hil_dso_capture(hil_dso_connect(cfg),cfg);
    tc.verifyTrue(any(c.scpiLog==compose(":TIMebase:RANGe %.15g",duration)));
    tc.verifyTrue(any(c.scpiLog==compose(":ACQuire:POINts:ANALog %d",ceil(duration*1e9))));
    if cfg.dso.triggerSource == "IMMEDIATE"
        arm = find(c.scpiLog==":SINGle");
        tc.verifyEqual(c.scpiLog(arm:arm+4),[":SINGle";":TRIGger:FORCe";"*OPC?";":ADER?";":PDER?"]);
    else
        tc.verifyTrue(any(c.scpiLog==":TRIGger:EDGE:SOURce AUX"));
    end
end
end

function test_scope_wire_bytes(tc)
cfg = tc.TestData.cfg;
wave = struct('voltageV',[-32768; -246; 3338; 32767],'yinc',1);
conn = hil_dso_connect(cfg,wave);
conn.writeLine(':WAVeform:DATA? 1,4');
wire = [uint8('#9000000008').'; uint8([0;128;10;255;10;13;255;127;10])];
tc.verifyEqual(conn.readBytes(numel(wire)),wire);
c = hil_dso_capture(conn,cfg,struct('configureInstrument',false));
tc.verifyEqual(c.voltageV,single(wave.voltageV));
end

function test_scope_corrupt_blocks(tc)
cfg = tc.TestData.cfg;
responses = {uint8('#0'), uint8('#3100'), [uint8('#238') zeros(1,38,'uint8') uint8(7)], ...
    [uint8('#238') uint8(9)]};
ids = ["hil:DsoBlockHeader","hil:DsoBlockLength","hil:DsoBlockTerminator","hil:DsoShortRead"];
for k = 1:numel(ids)
    conn = hil_dso_connect(cfg,scope_wave(1e9));
    conn.readBytes = damaged_reader(responses{k});
    tc.verifyError(@()hil_dso_capture(conn,cfg,struct('configureInstrument',false)),ids(k));
    tc.verifyError(@()conn.query('*OPC?'),'hil:DsoClosed');
end
end

function test_scope_preamble_and_acquisition_errors(tc)
%TEST_SCOPE_PREAMBLE_AND_ACQUISITION_ERRORS 验证波形头和单次采集握手错误。
% 功能说明：拒绝无效波形头，确认 *OPC? 失败时直接停机并关闭连接。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查异常标识、命令顺序和连接状态。
cfg = tc.TestData.cfg;
conn = hil_dso_connect(cfg);
original = conn.query;
panel = struct('configureInstrument',false);
for pre = ["2,1,103","2,1,103,1,0,0,0,1,0,0","1,1,103,1,1e-9,0,0,1,0,0"]
    conn.query = @(cmd) override_reply(original,cmd,":WAVeform:PREamble?",pre);
    tc.verifyError(@()hil_dso_capture(conn,cfg,panel),'hil:DsoPreamble');
end
tc.verifyFalse(any(startsWith(conn.getLog(),":WAVeform:DATA?")));
conn = hil_dso_connect(cfg);
original = conn.query;
conn.query = @(cmd) override_reply(original,cmd,"*OPC?","0");
tc.verifyError(@()hil_dso_capture(conn,cfg),'hil:DsoOpc');
log = conn.getLog();
tc.verifyEqual(log(end-2:end),[":SINGle";"*OPC?";":STOP"]);
tc.verifyFalse(any(ismember(log,[":ADER?",":PDER?",":WAVeform:PREamble?"])));
tc.verifyError(@()conn.writeLine(':SINGle'),'hil:DsoClosed');
end

function test_scope_delayed_acquisition(tc)
%TEST_SCOPE_DELAYED_ACQUISITION 验证外触发和波形处理延迟时的单次采集。
% 功能说明：模拟 ADER 两次未就绪、PDER 一次未就绪，检查读取波形的时机。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查查询顺序和还原的电压 (V)。
cfg = tc.TestData.cfg;
cfg.dso.sampleRateHz = 80e9;
cfg.dso.captureDurationSec = 1e-3;
cfg.dso.triggerSource = "AUX";
wave = scope_wave(cfg.dso.sampleRateHz);
conn = hil_dso_connect(cfg,wave);
original = conn.query;
conn.query = @delayed_query;
c = hil_dso_capture(conn,cfg);
expected = [":SINGle";"*OPC?";":ADER?";":ADER?";":ADER?";":PDER?";":PDER?";":WAVeform:PREamble?"];
tc.verifyEqual(c.scpiLog(ismember(c.scpiLog,expected)),expected);
tc.verifyEqual(double(c.voltageV),wave.voltageV,'AbsTol',wave.yinc);

    function reply = delayed_query(cmd)
        %DELAYED_QUERY 按查询次数模拟尚未完成的事件。
        % 功能说明：先记录原始查询，仅在各事件就绪前覆盖默认的 +1。
        % 输入参数：cmd - 字符向量或标量 string，SCPI 查询命令。
        % 输出参数：reply - 1×1 string，模拟响应。
        reply = original(cmd);
        count = nnz(conn.getLog() == string(cmd));
        if (strcmp(cmd,':ADER?') && count <= 2) || (strcmp(cmd,':PDER?') && count == 1)
            reply = "0";
        end
    end
end

function test_scope_acquisition_timeout(tc)
%TEST_SCOPE_ACQUISITION_TIMEOUT 验证采集或处理事件持续未就绪时的超时保护。
% 功能说明：分别让两个寄存器持续返回 0，确认超时后停止采集并关闭连接。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查超时标识、命令顺序和连接状态。
cfg = tc.TestData.cfg;
cfg.dso.timeoutSec = 0.05;
for queryCmd = [":ADER?",":PDER?"]
    conn = hil_dso_connect(cfg);
    original = conn.query;
    conn.query = @(cmd) override_reply(original,cmd,queryCmd,"0");
    tc.verifyError(@()hil_dso_capture(conn,cfg),'hil:DsoTimeout');
    log = conn.getLog();
    tc.verifyEqual(log(end-1:end),[queryCmd;":STOP"]);
    tc.verifyFalse(any(log == ":WAVeform:PREamble?"));
    tc.verifyError(@()conn.writeLine(':SINGle'),'hil:DsoClosed');
end
end

function test_scope_invalid_acquisition_state(tc)
%TEST_SCOPE_INVALID_ACQUISITION_STATE 验证事件寄存器的异常响应。
% 功能说明：分别模拟非二值和不可解析的状态，确认立即停止采集并关闭连接。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查异常标识、命令顺序和连接状态。
cfg = tc.TestData.cfg;
for scenario = [":ADER?",":PDER?";"2","invalid"]
    conn = hil_dso_connect(cfg);
    original = conn.query;
    conn.query = @(cmd) override_reply(original,cmd,scenario(1),scenario(2));
    tc.verifyError(@()hil_dso_capture(conn,cfg),'hil:DsoAcqState');
    log = conn.getLog();
    tc.verifyEqual(log(end-1:end),[scenario(1);":STOP"]);
    tc.verifyError(@()conn.writeLine(':SINGle'),'hil:DsoClosed');
end
end

function test_scope_scpi_zero_replies(tc)
cfg = tc.TestData.cfg;
wave = scope_wave(1e9);
conn = hil_dso_connect(cfg,wave);
original = conn.query;
for reply = ["0",string(sprintf(' 0\n')),"+0","-0","0,""No error""","+0,""No error"""]
    conn.query = @(cmd) override_reply(original,cmd,":SYST:ERR?",reply);
    c = hil_dso_capture(conn,cfg);
    tc.verifySize(c.voltageV,size(wave.voltageV));
end
end

function test_scope_scpi_error_replies(tc)
cfg = tc.TestData.cfg;
conn = hil_dso_connect(cfg);
original = conn.query;
for reply = ["-222","1","01","10","1,""Err""","-113","-113,""Undefined header""","","invalid"]
    conn.query = @(cmd) override_reply(original,cmd,":SYST:ERR?",reply);
    tc.verifyError(@()hil_dso_capture(conn,cfg),'hil:DsoScpi');
end
end

function test_scope_manual_points_firmware(tc)
%TEST_SCOPE_MANUAL_POINTS_FIRMWARE 验证旧固件自动点数命令的回退行为。
% 功能说明：模拟两种 -113 回复，分别核对解锁和锁定点数的兼容命令。
% 输入参数：tc - 1×1 matlab.unittest.TestCase。
% 输出参数：无，检查 SCPI 查询与回退命令的顺序。
cfg = tc.TestData.cfg;
conn = hil_dso_connect(cfg);
original = conn.query;
rejectedPrefix = ":ACQuire:POINts:ANALog:AUTO ";
conn.query = @older_firmware;
for undefinedHeader = ["-113","-113,""Undefined header"""]
    c = hil_dso_capture(conn,cfg);
    for state = ["ON","OFF"]
        idx = find(c.scpiLog == rejectedPrefix + state);
        tc.assertNumElements(idx,1);
        tc.verifyEqual(c.scpiLog(idx+1:idx+2),[":SYST:ERR?";":ACQuire:POINts:AUTO " + state]);
    end
end
    function reply = older_firmware(cmd)
        prev = conn.getLog();
        reply = original(cmd);
        if strcmp(cmd,':SYST:ERR?') && startsWith(prev(end),rejectedPrefix)
            reply = undefinedHeader;
        end
    end
end

function reply = override_reply(original,cmd,key,value)
reply = original(cmd);
if strcmp(cmd,key)
    reply = value;
end
end

function reader = damaged_reader(message)
cursor = 1;
reader = @read;
    function part = read(count)
        last = min(numel(message),cursor+count-1);
        part = reshape(message(cursor:last),[],1);
        cursor = last+1;
    end
end
