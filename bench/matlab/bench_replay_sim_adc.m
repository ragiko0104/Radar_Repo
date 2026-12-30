function bench_replay_sim_adc(libraryDir,modelFile,root)
%BENCH_REPLAY_SIM_ADC 从已导出的 AWG 段和编译的 LO 生成模拟 ADC 与理想参考。
%
% 功能说明：
%   64 GSa/s 实混频，再经两级线性相位 FIR 抽取至 200 MSa/s。
%   只计算有效段，静默区填充同分布噪声。另以包络直接计算解析差频。
% 输入参数：
%   libraryDir - 复包络目录。modelFile - .1 标定文件。root - 含 awg 的目录。
% 输出参数：
%   无。生成 rf 和 ideal 两套带有仿真标识的 ADC、事件和计划文件。
root = string(root);
awg = fullfile(root,'awg');
assert(~isfolder(fullfile(root,'rf')) && ~isfolder(fullfile(root,'ideal')));
data = load(fullfile(libraryDir,'envelopes.mat'),'env');
idx = readtable(fullfile(awg,'segments.csv'));
slots = readtable(fullfile(awg,'slots.csv'),'TextType','string');
path = fullfile(awg,'mark.i16le');
assert(height(idx)==545 && height(slots)==576 && dir(path).bytes==6941440000 && ...
    all(idx.sampleCount(4:end)==6400000) && isequal(slots.wave(13:552),(3:542)'));
[lo,metrics] = bench_replay_lo_model(modelFile,root);
% 一级 64 GHz -> 1 GHz，二级 1 GHz -> 200 MHz。去除各级 FIR 群延迟。
b1 = single(fir1(640,500e6/32e9,kaiser(641,8)));
b2 = single(fir1(160,100e6/500e6,kaiser(161,8)));
[h1,f1] = freqz(double(b1),1,131072,64e9);
[h2,f2] = freqz(double(b2),1,32768,1e9);
ripDb = sum([max(abs(20*log10(abs(h1(f1<=80e6))))),max(abs(20*log10(abs(h2(f2<=80e6)))))]);
stopDb = 20*log10(max([abs(h1(f1>=900e6));abs(h2(f2>=120e6))]));
assert(ripDb<0.1 && stopDb < -55,'bench:ReplayFilter','抽取滤波器不满足仿真条件。');
save(fullfile(root,'filters.mat'),'b1','b2','ripDb','stopDb');
rfIf = zeros(20000,542,'single');
idealIf = zeros(size(rfIf),'single');
ts = (0:19999)'/200e6;
dt = (65-metrics.startUs)*1e-6;
ref = exp(2i*pi*(12e9*dt+0.5*metrics.slopeHzPerSec*dt^2+metrics.nominalBeatHz*ts));
ref(ts>=metrics.overlapUs*1e-6) = 0;
reader = fopen(path,'r','ieee-le');
assert(reader>=0);
guard = onCleanup(@()fclose(reader));
loScale = 2*sqrt(2*mean(lo.^2));
for j = 1:542
    k = j+3;
    assert(fseek(reader,2*idx.offsetSamples(k),'bof')==0);
    word = fread(reader,6400000,'*int16');
    assert(numel(word)==6400000 && all(word>=0 & word<=255) && sum(typecast(word,'uint8'))==idx.byteSum(k));
    x = single(typecast(uint8(word),'int8'))/127;
    % 抵消公共库的逐行 RMS 归一化，保持组内各段的原始幅度比。
    m = radar.build_local_reference_dechirp([],x.',lo.','REAL_RF',sqrt(2*mean(x.^2)),loScale);
    assert(isrow(m) && all(isfinite(m)),'bench:ReplayMixer','实混频必须沿快时间行归一化。');
    y = upfirdn(m.',b1,1,64);
    z = upfirdn(y(6:100005),b2,1,5);
    rfIf(:,j) = z(17:20016);
    if j==1
        env = 0.65;
    elseif j==2
        env = 0.65*exp(2i*pi*6e6*ts);
    else
        env = interpft(double(data.env(j-2,:).'),20000);
    end
    idealIf(:,j) = real(ref.*conj(env));
    assert(all(isfinite(rfIf(:,j))) && max(abs(rfIf(:,j)))>0);
    if j<=2
        r = 301:19500;
        assert(norm(rfIf(r,j)-idealIf(r,j))/norm(idealIf(r,j))<0.05,'bench:ReplayPilotModel','导频误差异常。');
    end
    if mod(j,50)==0 || j==542, fprintf('Real RF -> IF %d/542\n',j); end
end
clear guard
save(fullfile(root,'beat.mat'),'rfIf','idealIf','metrics','-v7.3');
q = struct('source','simulation','leadUs',0,'cpiCount',18,'laserConfirmed',false, ...
    'modelFile',modelFile,'awgIp','offline','ddsIp','offline','rfStartUs',65,'startUs',metrics.startUs, ...
    'mode','reconstructed_100us','kind','run','adcGain',26000,'adcRateHz',200e6, ...
    'noiseSeed',20261224,'firRippleDb',ripDb,'firStopDb',stopDb);
q.noiseRmsCodes = 8;
q.quantumCodes = 4;
write_simulation(root,"rf",q,slots,rfIf);
q.noiseRmsCodes = 0;
q.quantumCodes = 1;
write_simulation(root,"ideal",q,slots,idealIf);
end

function write_simulation(root,label,q,slots,x)
%WRITE_SIMULATION 连续写出一轮带静默、导频和边界事件的 int16 数据。
folder = fullfile(root,label);
mkdir(folder);
mkdir(fullfile(folder,'rx'));
q.sid = "SIM_"+label;
edges = (0:18)'*6400000;
writetable(table(edges,'VariableNames',{'sample_index'}),fullfile(folder,'rx','events.csv'));
writetable(table(edges(1:end-1),edges(2:end),'VariableNames',{'sample_begin_0based','sample_end_exclusive'}), ...
    fullfile(folder,'cpi_index.csv'));
writetable(slots,fullfile(folder,'slots.csv'));
file = fullfile(folder,'rx','adc.i16le');
fid = fopen(file,'w','ieee-le');
assert(fid>=0);
guard = onCleanup(@()fclose(fid));
rngStream = RandStream('mt19937ar','Seed',q.noiseSeed);
q.adcPeakCode = 0;
for k = 1:18
    buf = zeros(200000,32,'single');
    buf(13001:33000,:) = x(:,slots.wave(slots.cpi==k))*q.adcGain;
    if q.noiseRmsCodes>0
        buf = buf+q.noiseRmsCodes*randn(rngStream,size(buf),'single');
    end
    buf = round(buf/q.quantumCodes)*q.quantumCodes;
    assert(all(isfinite(buf),'all'));
    q.adcPeakCode = max(q.adcPeakCode,double(max(abs(buf),[],'all')));
    assert(q.adcPeakCode<32767 && fwrite(fid,buf,'int16')==6400000);
end
clear guard
assert(dir(file).bytes==2*edges(end));
writelines(string(jsonencode(q)),fullfile(folder,'replay_plan.json'),'Encoding','UTF-8');
end
