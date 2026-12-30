function plan = bench_oeo_compile(modelFile,startUs)
%BENCH_OEO_COMPILE 使用原机箱频响编译 12–18 GHz、200 µs 的单根 OEO 本振。
%
% 功能说明：
%   原标定加载器完整验证 100 µs 探针和 DAC 映射，原样保留两路补偿字。
%   仅重新编译 200 µs 的整根扫频，再按同一量化原点划分十个时间段。
% 输入参数：
%   modelFile - 原机箱 chassis18_H.mat 路径，仅读取。
%   startUs - 0–800 µs 的绝对起点，默认 0。
% 输出参数：
%   plan - 标量结构，含波形字、双 DAC 描述符、原补偿表、时延表和物理参数。
arguments
    modelFile (1,1) string
    startUs (1,1) double {mustBeReal,mustBeFinite,mustBeInRange(startUs,0,800)} = 0
end
assert(modelFile~="unity" && isfile(modelFile),'bench:OeoCalibration','Real chassis18_H.mat required.');
% Mirror 原生单根模式与循环模式共用整根描述符，再将其转换为可在线调表的 32 × 10 格式。
singlePlan = multilfm.compileSingleLfm(200,1000,startUs,1,modelFile,ReuseChassis18=true);
cal = singlePlan.cal;
frameWords = singlePlan.frameWords;
sweep = singlePlan.sweep;
seam = sweep.segmentSamples(1,1);
base = singlePlan.dacWords;
span = 128000;
assert(singlePlan.periodWords==400000 && frameWords==400000 && ...
    singlePlan.widthSamples==10*span && ~any(base(9:end,:),'all') && ...
    singlePlan.calibrationSweep.durationS==100e-6 && numel(cal)==8192 && ...
    isequal(sweep.segmentSamples,[597333 10*span; 0 597333]), ...
    'bench:OeoSweep','Unexpected Mirror DAC geometry or calibration.');
waves = singlePlan.waves;
waves(1:6:60) = frameWords;
waves(2:6:60) = span;
dac = zeros(128,2,'uint32');
for channel = 1:2
    w = base(1:8,channel);
    f0 = double(w(3))+double(w(4))*2^32;
    df = double(w(5))+double(typecast(w(6),'int32'))*2^32;
    p0 = double(w(7))+double(w(8))*2^32;
    for j = 0:9
        n = j*span;
        first = max(0,double(w(1))-n);
        stop = min(span,double(w(2))-n);
        if first>=stop, continue, end
        % F(n) modulo 2^48. P(n) modulo 2^49 uses twice the frequency word.
        % This keeps the seam within the fifth descriptor at sample 85333.
        freq = mod(f0+n*df,2^48);
        phase = mod(p0+phase_advance(n,2*f0+n*df),2^49);
        dac(j*8+(1:8),channel) = [uint32(first);uint32(stop);split_word(freq);w(5:6);split_word(phase)];
    end
end
meta = struct('pulseUs',200,'priUs',1000,'startHz',12e9,'stopHz',18e9,'slopeHzPerS',sweep.slopeHzPerS, ...
    'dacRateHz',sweep.sampleRateHz,'seamSample',seam,'dacSamples',span*10,'segmentUs',20, ...
    'adcRateHz',200e6,'adcSamples',40000,'calibrationPulseUs',100,'modelFile',modelFile, ...
    'source',"Mirror",'mode',"cyclicBurst",'calibrationWords',numel(cal), ...
    'calibrationCrc32',multilfm.crc32(multilfm.wordsToBytes(cal)));
plan = struct('waves',waves,'cal',cal,'frameWords',frameWords,'dac',dac, ...
    'delaysUs',bench_oeo_delays(startUs),'waveform',meta);
end

function words = split_word(value)
%SPLIT_WORD 拆分非负整数字。
% 功能说明：以低字在前的顺序编码。
% 输入参数：value 为最多 49 位的整数。
% 输出参数：words 为 2×1 uint32。
words = uint32([mod(value,2^32);floor(value/2^32)]);
end

function result = phase_advance(n,b)
%PHASE_ADVANCE 在 49 位相位域内精确计算乘积。
% 功能说明：逐次倍增并取模，避免浮点大乘积丢失低位。
% 输入参数：n 为起始样点，b 为对应相位增量因子。
% 输出参数：result 为模 2^49 的非负整数。
result = 0;
b = mod(b,2^49);
while n>0
    if mod(n,2)==1, result = mod(result+b,2^49); end
    n = floor(n/2);
    b = mod(2*b,2^49);
end
end
