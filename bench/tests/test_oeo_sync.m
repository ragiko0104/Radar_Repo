function test_oeo_sync(folder,outRoot)
%TEST_OEO_SYNC 用默认八对模拟记录检查 OEO 同步测量与原码回放。
%
% 功能说明：只读模拟会话，检查跨 PRI、时延、相位变化、限幅、无信号和时基。
% 输入参数：folder 为已有 mock 会话目录，outRoot 为新回放结果的父目录。
% 输出参数：无。异常时抛出错误。调用前将 bench/matlab、functions/hil、lib 加入路径。
arguments
    folder (1,1) string
    outRoot (1,1) string
end
saved = load(fullfile(folder,'result.mat'),'result');
s = saved.result;
assert(s.source=="mock" && s.summary.simulated && s.summary.validPairs==8);
assert(s.summary.usable==16 && abs(s.survey.delayUs-928.5)<0.005 && ~s.summary.continuousCapture);
assert(abs(s.summary.medianWidthUs-200)<0.001 && s.summary.maxAbsPriErrorNs<0.25);
assert(abs(s.summary.medianSlopeMHzUs-30)<0.001 && abs(s.summary.centerPpKHz-60)<2);
assert(abs(s.summary.edgePpNs-2)<0.25 && s.summary.pairPhaseResultant<0.02);
assert(all(abs(s.pairs.deltaPhaseDeg-90*(-1).^(1:8)')<0.5));
replay = bench_oeo_scope('file',InputDir=folder,OutputRoot=outRoot);
assert(replay.summary.simulated && replay.source=="file");
assert(isequaln(s.shots,replay.shots) && isequaln(s.pairs,replay.pairs) && isequaln(s.freqGHz,replay.freqGHz));
data = load(fullfile(folder,'shot_001.mat'),'capture');
c = data.capture;
assert(abs(c.xinc*40e9-1)<1e-8 && numel(c.rawWord)>=49600000);
assert(any(c.scpiLog==":ACQuire:MODE RTIM") && any(c.scpiLog==":TRIGger:EDGE:SOURce AUX"));
assert(~any(contains(upper(c.scpiLog),["TTAG","SEGMENTED","TRIGGER:FORCE"]),'all'));
c.rawWord = c.rawWord(1:9600000);
origin = s.survey.delayUs*1e-6;
a = bench_oeo_measure(c,origin);
delayed = c;
delayed.timeOriginSec = delayed.timeOriginSec+0.5*c.xinc;
b = bench_oeo_measure(delayed,origin);
assert(abs(angle(exp(1i*pi/180*(b.phaseDeg-a.phaseDeg+67.5))))<0.001);
clipped = c;
clipped.rawWord(3000000) = intmax('int16');
q = bench_oeo_measure(clipped,origin);
assert(q.clipRisk && ~q.rfValid);
bad = c;
bad.triggerSource = "CHAN2";
expect_failure(@()bench_oeo_measure(bad,origin),'oeo:Header');
bad = c;
bad.rawWord(:) = 0;
expect_failure(@()bench_oeo_measure(bad,origin),'oeo:NoPulse');
expect_failure(@()bench_oeo_measure(c),'oeo:Short');
bad = c;
bad.timeOriginSec = bad.timeOriginSec+1e-4;
expect_failure(@()bench_oeo_measure(bad,origin),'oeo:Window');
fprintf('OEO_SYNC_REPLAY_AND_NEGATIVE_TESTS_OK\n');
end

function expect_failure(f,id)
%EXPECT_FAILURE 检查拒绝原因。
% 功能说明：只接受预期的异常类型。
% 输入参数：f 为函数句柄，id 为预期错误标识符。
% 输出参数：无。
try
    f();
catch cause
    assert(strcmp(cause.identifier,id),'Unexpected error %s',cause.identifier);
    return
end
error('oeo:Test','Expected %s',id);
end
