function tests = test_hil_awg_sequence
%TEST_HIL_AWG_SEQUENCE 离线验证 M8195A 序列上传、循环分批和硬件停播。
%
% 功能说明：
%   用跨帧的短流逐字节检查 MARK 和共享峰值，用实际波形规划校验容量，
%   用缩短的两种目标模型回波检查台架封装和会话计划。全部上传均为 Mock。
%
% 输入参数：
%   无。在仓库根目录执行 runtests('tests/test_hil_awg_sequence.m')。
%
% 输出参数：
%   tests - matlab.unittest.FunctionTest 数组。

tests = functiontests(localfunctions);
end

function setupOnce(tc)
%SETUPONCE 加载工程和台架入口，测试结束后还原路径。
% 功能说明：各测试只使用内存连接。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
root = fileparts(fileparts(mfilename('fullpath')));
tc.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'bench','matlab')));
cfg = hil_default_config();
cfg.awg.useMock = true;
cfg.awg.ch4MarkerType = "frame_sync";
cfg.awg.markerPulseWidthSec = 7/64e9;
cfg.awg.binblockChunkSamples = 512;
tc.TestData.cfg = cfg;
end

function test_overlap_batches(tc)
%TEST_OVERLAP_BATCHES 检查短尾批回补与新增历元去重。
% 功能说明：验证一帧重叠、零重叠以及恰好覆盖尾帧时的批数。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
epochs = 0:0.2:2;
three = hil_plan_overlap_batches(epochs.',3,1);
tc.verifyEqual(three.firstFrame,[1;3;5;7;9]);
tc.verifyEqual(three.numFrames,3*ones(5,1));
tc.verifyEqual(three.overlapCount,[0;1;1;1;1]);
tc.verifyEqual([three.validEpochsSec{:}],epochs(2:end));
four = hil_plan_overlap_batches(epochs,4,1);
tc.verifyEqual(four.firstFrame,[1;4;7;9]);
tc.verifyEqual(four.lastFrame,[4;7;10;11]);
tc.verifyEqual(four.numFrames,[4;4;4;3]);
tc.verifyEqual(four.overlapCount,[0;1;1;2]);
tc.verifyEqual(four.epochsSec{4},epochs(9:11));
tc.verifyEqual(four.validEpochsSec{4},2);
tc.verifyEqual([four.validEpochsSec{:}],epochs(2:end));
plain = hil_plan_overlap_batches(1:7,3,0);
tc.verifyEqual(plain.numFrames,[3;3;1]);
tc.verifyEqual([plain.validEpochsSec{:}],1:7);
cyclic = hil_plan_overlap_batches(1:7,3,0,3);
tc.verifyEqual(cyclic.firstFrame,[1;4;5]);
tc.verifyEqual(cyclic.validEpochsSec{3},7);
one = hil_plan_overlap_batches(1:3,4,1);
tc.verifyEqual(one.epochsSec{1},1:3);
tc.verifyEqual(one.validEpochsSec{1},2:3);
tc.verifyError(@() hil_plan_overlap_batches(epochs,3,3),'MATLAB:notLess');
tc.verifyError(@() hil_plan_overlap_batches([0 0 1],3,1),'MATLAB:expectedIncreasing');
end

function test_sequence_payload(tc)
%TEST_SEQUENCE_PAYLOAD 校验三段序列表、跨源块边界、局部偏移和双标记。
% 功能说明：使源块横跨两个段界，且第一段长度只整除 256，检查各段共享满幅。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
cfg = tc.TestData.cfg;
conn = hil_awg_connect(cfg);
tc.addTeardown(conn.close);
offsetSamples = [0;768;1792];
plan = struct('totalSamplesAwg',3072,'rawSamplesAwg',3072,'fsAwgHz',64e9, ...
    'frames',table(offsetSamples));
levels = [1 -2 4];
lengths = [768 1024 1280];
raw = repelem(levels,lengths);
calls = zeros(1,4);
stream = struct('plan',plan,'getChunk',@read_chunk,'numChunks',4,'peakScale',4);
info = hil_awg_stream_upload(conn,stream,cfg,struct('playbackMode','sequence'));
tc.verifyEqual(calls,ones(1,4));
tc.verifyEqual(info.playbackMode,"sequence");
tc.verifyEqual(info.sequenceLoopMode,"continuous");
tc.verifyEqual(info.peakScale,4);
tc.verifyEqual(info.segmentLengths,lengths);
tc.verifyEqual([info.segmentCount info.totalBytesSent info.numBinblocks],[3 6144 7]);
tc.verifyEqual(info.scpiLog(startsWith(info.scpiLog,":TRAC1:DEF ")), ...
    [":TRAC1:DEF 1,768";":TRAC1:DEF 2,1024";":TRAC1:DEF 3,1280"]);
tc.verifyTrue(any(info.scpiLog==":TRAC1:DEL:ALL"));
tc.verifyEqual(info.scpiLog(startsWith(info.scpiLog,":STAB:")), ...
    [":STAB:RES";":STAB:DATA 0,285212672,1,1,1,0,#hFFFFFFFF"; ...
    ":STAB:DATA 1,16777216,1,1,2,0,#hFFFFFFFF"; ...
    ":STAB:DATA 2,1627389952,1,1,3,0,#hFFFFFFFF";":STAB:SEQ:SEL 0"]);
tc.verifyFalse(any(info.scpiLog==":TRIG:BEG"));
snap = conn.snapshot();
tc.verifyEqual(snap.sequenceTable,info.sequenceTable);
tc.verifyEqual(snap.sequenceSelected,0);
tc.verifyEqual(snap.outputsEnabled,[true false true true]);
tc.verifyTrue(snap.continuous);
tc.verifyEqual(conn.query(':FUNC1:MODE?'),"STS");
tc.verifyEqual(conn.query(':INIT:CONT?'),"1");
tc.verifyEqual(conn.query(':TRAC1:CAT?'),"1,768,2,1024,3,1280");
tc.verifyEqual(snap.segmentBytes,snap.segments(1).segmentBytes);
tc.verifyEqual(snap.blocks,snap.segments(1).blocks);
for id = 1:3
    seg = snap.segments(id);
    tc.verifyEqual(seg.segmentSamples,lengths(id));
    tc.verifyEqual([seg.blocks.offsetSamples],0:512:lengths(id)-1);
    tc.verifyEqual([seg.blocks.numBytes]/2,diff([0:512:lengths(id)-1 lengths(id)]));
    tc.verifyEqual(typecast(seg.segmentBytes(1:2:end),'int8'), ...
        repmat(int8(round(127*levels(id)/4)),lengths(id),1));
    tc.verifyEqual(seg.segmentBytes(2:2:end),uint8(3*((1:lengths(id)).'<=7)));
end
% 同一连接切回 ARB，清理旧段，整段载荷须与逐帧拼接相同。
arb = hil_awg_stream_upload(conn,stream,cfg);
tc.verifyEqual(arb.segmentCount,1);
tc.verifyEqual(conn.query(':FUNC1:MODE?'),"ARB");
tc.verifyEqual(conn.query(':TRAC1:CAT?'),"1,3072");
tc.verifyEqual(conn.snapshot().segmentBytes,vertcat(snap.segments.segmentBytes));

    function [x,offset,count] = read_chunk(k)
        calls(k) = calls(k)+1;
        edges = [0 257 619 2401 3072];
        offset = edges(k);
        count = edges(k+1)-offset;
        x = raw(offset+1:offset+count)/4;
    end
end

function test_single_and_stop(tc)
%TEST_SINGLE_AND_STOP 验证单段序列、触发顺序和两种停播入口。
% 功能说明：单段合并所有标志，并检查停播不会释放调用方的已有连接。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
cfg = tc.TestData.cfg;
conn = hil_awg_connect(cfg);
tc.addTeardown(conn.close);
plan = struct('totalSamplesAwg',512,'rawSamplesAwg',512,'fsAwgHz',64e9, ...
    'frames',struct('offsetSamples',0));
stream = struct('plan',plan,'numChunks',1,'getChunk',@(~) deal(zeros(512,1),0,512));
opts = struct('playbackMode',"sequence",'sequenceLoopMode',"single");
info = hil_awg_stream_upload(conn,stream,cfg,opts);
tc.verifyTrue(any(info.scpiLog==":STAB:DATA 0,1895825408,1,1,1,0,#hFFFFFFFF"));
tc.verifyEqual(info.scpiLog(end-3:end),[":INIT:IMM";":TRIG:BEG";"*OPC?";":SYST:ERR?"]);
tc.verifyEqual(conn.query(':INIT:CONT?'),"0");
status = hil_awg_stop(conn);
tc.verifyTrue(status.stopped);
tc.verifyEqual(status.scpiLog,[":ABOR";":OUTP1 OFF";":OUTP3 OFF";":OUTP4 OFF";"*OPC?";":SYST:ERR?"]);
tc.verifyFalse(any(conn.snapshot().outputsEnabled));
% 删除、定义、数据和序列握手通过，在启动握手时注入故障。
for k = 1:4, conn.enqueueError('0,"No error"'); end
conn.enqueueError('-222,"Data out of range"');
tc.verifyError(@() hil_awg_stream_upload(conn,stream,cfg,opts),'hil:AwgScpi');
tc.verifyFalse(any(conn.snapshot().outputsEnabled));
tc.verifyEqual(conn.snapshot().sequenceTable,info.sequenceTable);
conn.writeLine(':FUNC1:MODE STSC');
tc.verifyEqual(conn.query(':FUNC1:MODE?'),"STSC");
conn.writeLine(':OUTP3 ON');
conn.enqueueError('-222,"Data out of range"');
tc.verifyError(@() hil_awg_stop(conn),'hil:AwgScpi');
tc.verifyFalse(any(conn.snapshot().outputsEnabled));
tc.verifyTrue(hil_awg_stop(cfg).stopped);
stream.plan.frames.offsetSamples = [0;257];
before = conn.getLog();
tc.verifyError(@() hil_awg_stream_upload(conn,stream,cfg,opts),'hil:AwgAlignment');
tc.verifyEqual(conn.getLog(),before);
end

function test_bench_plan_capacity_and_stop(tc)
%TEST_BENCH_PLAN_CAPACITY_AND_STOP 检查全尺寸只规划模式与停播摘要。
% 功能说明：禁止超预算计划、篡改会话计划以及摘要同名覆盖。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
folder = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
cfg = struct('waveform',"multiframe",'cyclicSequence',true,'playbackMode',"sequence", ...
    'sessionDir',folder.Folder,'scheduleOnly',true,'framesPerBatch',4,'batchIndex',4);
tc.verifyError(@() bench_awg_tx(cfg),'hil:BatchCapacity');
cfg.maxBatchSamplesAwg = 8589934592;
log = evalc('result = bench_awg_tx(cfg);');
tc.verifySubstring(log,'AWG_SCHEDULE_DONE');
tc.verifyEmpty(result.upload);
tc.verifyEqual([result.batches.samplesAwg],[8499200000 8499200000 8499200000 6374400000]);
original = fileread(result.schedulePath);
record = jsondecode(original);
tc.verifyEqual(record.batchEpochsSec,[1.6;1.8;2],'AbsTol',1e-14);
tc.verifyEqual(record.validEpochsSec,2);
tc.verifyEqual([record.overlapFrames record.overlapCount],[1 2]);
cfg.batchIndex = 3;
tc.verifyError(@() bench_awg_tx(cfg),'hil:ExistingSchedule');
tc.verifyEqual(fileread(result.schedulePath),original);
cfg = struct('useMock',true,'stopOutput',true,'resultJsonPath',result.schedulePath);
tc.verifyError(@() bench_awg_tx(cfg),'bench:Output');
cfg.resultJsonPath = fullfile(folder.Folder,'stop.json');
log = evalc('bench_awg_tx(cfg);');
tc.verifySubstring(log,'AWG_STOP_DONE');
saved = jsondecode(fileread(cfg.resultJsonPath));
tc.verifyTrue(saved.stop.stopped);
end

function test_bench_cyclic_arb(tc)
%TEST_BENCH_CYCLIC_ARB 检查 MATLAB 默认的循环多帧单段 ARB 回退。
% 功能说明：直接模拟上传，不预先生成计划，核对上传点数和记录的循环长度。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
folder = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
cfg = struct('waveform',"multiframe",'sessionDir',folder.Folder,'useMock',true, ...
    'targetIndices',1,'cyclicSequence',true,'frameEpochsSec',[0 0.2 0.4]);
result = bench_awg_tx(cfg);
record = jsondecode(fileread(result.schedulePath));
tc.verifyEqual(record.cycleLength,3);
tc.verifyEqual(result.upload.segmentCount,1);
tc.verifyEqual(result.upload.totalSamples,record.samplesAwg);
tc.verifyEqual(result.upload.playbackMode,"arb");
tc.verifyEmpty(result.upload.sequenceTable);
end

function test_bench_cyclic_upload(tc)
%TEST_BENCH_CYCLIC_UPLOAD 验证两种模型的循环计划复用和模拟上传。
% 功能说明：每批仅选一个目标、每帧一个 ISAR 脉冲，保留完整 RV 和双标记。
% 输入参数：tc 为标量测试用例。
% 输出参数：无。
for model = ["zxt4","rcs10"]
    folder = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
    cfg = struct('waveform',"multiframe",'targetModel',model,'sessionDir',folder.Folder, ...
        'useMock',true,'targetIndices',1,'playbackMode',"sequence",'cyclicSequence',true, ...
        'frameEpochsSec',0:0.2:2,'scheduleOnly',true,'batchIndex',2);
    planned = bench_awg_tx(cfg);
    file = fullfile(folder.Folder,'awg_cyclic_batch.json');
    original = fileread(file);
    tc.verifyEqual(planned.schedulePath,string(file));
    cfg.scheduleOnly = false;
    log = evalc('result = bench_awg_tx(cfg);');
    tc.verifySubstring(log,'AWG_TX_DONE');
    tc.verifySubstring(log,'exactScan');
    tc.verifyEqual(result.upload.segmentCount,3);
    tc.verifyEqual(result.upload.playbackMode,"sequence");
    tc.verifyEqual(result.upload.sequenceLoopMode,"continuous");
    tc.verifyEqual(result.upload.totalSamples,planned.batches(2).samplesAwg);
    tc.verifyEqual(fileread(file),original);
    record = jsondecode(original);
    tc.verifyEqual(string(record.targetModel),model);
    tc.verifyEqual(string(record.playbackMode),"sequence");
    tc.verifyEqual([record.batchIndex record.numBatches record.cycleLength],[2 5 3]);
    tc.verifyEqual(record.allEpochsSec,cfg.frameEpochsSec.','AbsTol',1e-14);
    tc.verifyEqual(record.batchEpochsSec,[0.4;0.6;0.8],'AbsTol',1e-14);
    tc.verifyEqual(record.validEpochsSec,[0.6;0.8],'AbsTol',1e-14);
    tc.verifyEqual([record.epochStepSec record.isarDelaySec],[0.2 0.0012],'AbsTol',1e-14);
    tc.verifyFalse(isfile(fullfile(folder.Folder,'epoch_schedule.json')));
end
end
