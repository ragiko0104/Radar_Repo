function report = test_oeo_waveform(modelFile,outputDir)
%TEST_OEO_WAVEFORM 逐点还原 200 µs 的双 DAC 射频轨迹并核对原补偿表。
%
% 功能说明：
%   从下发描述符独立解码相位、频率、覆盖区间，检查起播边界及量化。
%   可选保存本轮数字参考和报告，不连接设备。
% 输入参数：
%   modelFile - 原始标定文件路径，字符串标量。
%   outputDir - 参考输出目录，字符串标量，可选，默认不写文件。
% 输出参数：
%   report - 标量结构，含逐点误差上限、端点和补偿字数。
arguments
    modelFile (1,1) string
    outputDir (1,1) string = ""
end
plan = bench_oeo_compile(modelFile,0);
[oldWaves,oldCal] = multilfm.compileChassis18(modelFile);
native = multilfm.compileSingleLfm(200,1000,0,1,modelFile,ReuseChassis18=true);
assert(isequal(native.cal,plan.cal) && native.widthSamples==1280000 && native.periodWords==400000);
assert(all(oldWaves(2:6:60)==640000) && isa(plan.cal,'uint32') && ...
    numel(plan.cal)==8192 && isequal(oldCal,plan.cal));
assert(plan.frameWords==400000 && isequal(size(plan.dac),[128 2]));
expected = [repmat([400000 128000 0 0 0 0],1,10) zeros(1,36)];
assert(isequal(double(plan.waves),expected));
for pair = [0 35.1676 800; 0 14067 320000]
    delays = bench_oeo_delays(pair(1));
    assert(isequal(delays,repmat((pair(2)+(0:9)*8000)/400,32,1)));
    assert(delays(end)+20<=1000);
end
assert(isequal(plan.delaysUs,bench_oeo_delays(0)));
for v = [-1 NaN Inf 800.0001 900]
    must_reject(@()bench_oeo_delays(v));
end
must_reject(@()bench_oeo_compile("unity",0));
must_reject(@()bench_oeo_compile(modelFile,800.0001));
fs = 6.4e9;
count = 1280000;
step = floor(6e9*2^48/(fs*(count-1)));
deltaHz = step*fs/2^48;
slope = deltaHz*fs;
origin = [18e9 11.6e9];
side = [-1 1];
rfHz = nan(1,count);
phaseCycles = nan(1,count);
path = zeros(1,count,'uint8');
for channel = 1:2
    for j = 0:15
        w = plan.dac(8*j+(1:8),channel);
        if w(1)==w(2)
            assert(~any(w));
            continue
        end
        assert(j<10 && w(1)<w(2) && w(2)<=128000);
        u = double(w(1)):(double(w(2))-1);
        n = j*128000+u;
        assert(~any(path(n+1)));
        path(n+1) = channel;
        f0 = double(w(3))+double(w(4))*2^32;
        df = double(w(5))+double(typecast(w(6),'int32'))*2^32;
        p0 = double(w(7))+double(w(8))*2^32;
        assert(df==side(channel)*step && f0<2^48 && p0<2^49);
        digital = mod((f0+u.*df)/2^48+0.5,1)-0.5;
        rfHz(n+1) = origin(channel)+side(channel)*digital*fs;
        phaseCycles(n+1) = origin(channel)*n/fs+side(channel)* ...
            (p0/2^49+u.*(f0/2^48+u*df/2^49));
    end
end
n = 0:count-1;
referenceHz = 12e9+n*deltaHz;
referenceCycles = n/fs.*(12e9+n*deltaHz/2);
assert(all(path==1+(referenceHz<14.8e9)) && nnz(path==2)==597333);
errHz = max(abs(rfHz-referenceHz));
errCycles = max(abs(mod(phaseCycles-referenceCycles+0.5,1)-0.5));
assert(errHz<0.01 && errCycles<1e-6 && all(diff(rfHz)>0));
assert(abs(rfHz(end)-18e9)<10 && abs(plan.waveform.slopeHzPerS-slope)<1);
assert(plan.waveform.pulseUs==200 && plan.waveform.priUs==1000 && plan.waveform.adcSamples==40000);
report = struct('samples',count,'calWordsIdentical',numel(oldCal),'seamSample',nnz(path==2), ...
    'calibrationCrc32',plan.waveform.calibrationCrc32,'firstHz',rfHz(1),'lastHz',rfHz(end),'slopeHzPerS',slope,'maxErrorHz',errHz, ...
    'maxErrorCycles',errCycles,'startMaxUs',delays(1),'stopMaxUs',delays(end)+20);
if outputDir~=""
    assert(isfolder(outputDir) && ~isfile(fullfile(outputDir,"oeo_reference.mat")) && ...
        ~isfile(fullfile(outputDir,"waveform.json")));
    save(fullfile(outputDir,"oeo_reference.mat"),'plan','report','referenceHz','referenceCycles','path');
    fid = fopen(fullfile(outputDir,"waveform.json"),'w','n','UTF-8');
    assert(fid>=0);
    closer = onCleanup(@()fclose(fid));
    fprintf(fid,'%s\n',jsonencode(report,PrettyPrint=true));
end
fprintf('OEO_WAVEFORM_OK %s\n',jsonencode(report));
end

function must_reject(fn)
%MUST_REJECT 确认无效输入会被拒绝。
% 功能说明：执行一次反向测试。
% 输入参数：fn 为无参函数句柄。
% 输出参数：无。
try
    fn();
catch
    return
end
error('bench:OeoTest','Invalid input accepted.');
end
