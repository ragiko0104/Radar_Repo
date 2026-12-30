function result = bench_replay_eval(folder,minPowerDb,simulation,focus)
%BENCH_REPLAY_EVAL 标定拍频链路或从 a4_r2 原始流恢复角反和无人机图像。
%
% 功能说明：
%   按实测边界定位各段。用两种已知信号判别混频方向和公共延迟。
%   仅对一轮唯一源段成像，保留组内复相位，载入时不拼接重复播放。
% 输入参数：
%   folder - 已经 raw verify 的会话目录。minPowerDb - 特显点相对功率门限 dB。
%   simulation - 默认为 false。仅显式 true 才评估离线模拟数据，禁用标定输出。
%   focus - 默认 robust，legacy 保留原有特显点补偿流程。
% 输出参数：
%   result - 标定参数或两组图像摘要。复数中间结果另存为 MAT。
if nargin<2, minPowerDb = -6; end
if nargin<3, simulation = false; end
if nargin<4, focus = "robust"; end
focus = lower(string(focus));
mustBeMember(focus,["robust","legacy"]);
validateattributes(simulation,{'logical'},{'scalar'});
validateattributes(minPowerDb,{'numeric'},{'real','finite','scalar','<=',0});
folder = string(folder);
q = jsondecode(fileread(fullfile(folder,'replay_plan.json'),'Encoding','UTF-8'));
assert(strcmp(q.mode,'reconstructed_100us') && q.rfStartUs==65 && ~isfile(fullfile(folder,'cancel.txt')), ...
    'bench:ReplayCapture','回放计划不符或实验已取消。');
passFile = fullfile(folder,'RAW_PASS.txt');
prefix = "";
if simulation
    assert(isfield(q,'source') && strcmp(q.source,'simulation') && startsWith(q.sid,'SIM_') && ...
        strcmp(q.kind,'run') && ~q.laserConfirmed && ~isfile(passFile) && strcmp(q.awgIp,'offline') && ...
        strcmp(q.ddsIp,'offline'),'bench:ReplaySimulation','只能评估仿真回放，禁止生成链路标定。');
    prefix = "Simulation "+replace(string(q.sid),"SIM_","")+" | ";
else
    assert(~startsWith(q.sid,'SIM_') && q.laserConfirmed && isfile(passFile) && ...
        strcmp(strip(fileread(passFile)),q.sid),'bench:ReplayCapture','未通过当前 SID 的采集检查。');
end
idx = readtable(fullfile(folder,'cpi_index.csv'));
events = readtable(fullfile(folder,'rx','events.csv'));
edges = events.sample_index;
period = (32000+q.leadUs)*200;
lead = 200*q.leadUs;
assert(q.cpiCount>=1 && q.cpiCount<=1023 && numel(edges)==q.cpiCount+1 && edges(1)==0 && all(abs(diff(edges)-period)<1e5) && ...
    isequal(idx.sample_begin_0based,edges(1:end-1)) && isequal(idx.sample_end_exclusive,edges(2:end)), ...
    'bench:ReplayIndex','CPI 索引与实采边界不匹配。');
slots = readtable(fullfile(folder,'slots.csv'),'TextType','string');
cal = strcmp(q.kind,'calibrate');
assert(cal || (strcmp(q.kind,'run') && q.cpiCount>=18));
n = height(slots);
assert(n==32+544*(~cal) && isequal(slots.pri0,mod((0:n-1)',32)) && ...
    isequal(slots.cpi,1+floor((0:n-1)'/32)),'bench:ReplaySlots','CPI 或 PRI 顺序错误。');
if ~cal
    assert(all(slots.group(13:32)=="corner") && all(slots.group(33:552)=="uav") && ...
        isequal(slots.segment(13:552),[(1:20)';(1:520)']),'bench:ReplayOrder','回放源顺序错误。');
end
file = fullfile(folder,'rx','adc.i16le');
fid = fopen(file,'r','ieee-le');
assert(fid>=0 && dir(file).bytes==edges(end)*2,'bench:ReplayFile','ADC 长度错误。');
closer = onCleanup(@()fclose(fid));
out = fullfile(folder,"eval_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
assert(~isfolder(out)); mkdir(out);
% 每个 CPI 重新锚定 CH4。禁止把 1.2 ms 前导当作新脉冲。
start = edges(slots.cpi)+round((lead+200000*slots.pri0+13000).* ...
    (edges(slots.cpi+1)-edges(slots.cpi))/period);
pilot = find(startsWith(slots.group,"pilot"));
assert(all(slots.group(pilot(1:2:end))=="pilot") && all(slots.group(pilot(2:2:end))=="pilot_shift"));
pos = start(pilot);
if cal && q.cpiCount>1
    % 另在采集末尾核对参考频率，避免仅依据首帧标定。
    pos = [pos;edges(end-1)+lead+[13000;213000]];
end
[pilotHz,contrastDb,onsetUs] = measure_pilots(fid,pos);
report = table(pos,pilotHz,contrastDb,onsetUs);
writetable(report,fullfile(out,'pilot.csv'));
f = pilotHz(1:2:end);
delta = f-pilotHz(2:2:end);
center = median(f);
% LO 早到会增大正拍频。若 RF 上移 6 MHz 后拍频反而升高，不自动套用正支公式。
assert(all(contrastDb>10) && all(abs(delta-6e6)<0.25e6) && all(abs(f-center)<0.3e6) && ...
    center>12e6 && center<88e6 && all(abs(onsetUs-median(onsetUs))<0.8), ...
    'bench:ReplayPilot','导频过弱、极性错误或时间不稳定，查看 pilot.csv 并检查光路和触发。');
next = round((q.startUs+(center/1e6-50)/60)*400)/400;
result = struct('kind',"replay_pilot_v1",'sid',string(q.sid),'leadUs',q.leadUs,'passed',false,'modelFile',q.modelFile, ...
    'awgIp',q.awgIp,'ddsIp',q.ddsIp,'targetMHz',50,'measuredMHz',center/1e6, ...
    'rfMinusLoPathUs',center/60e6-(q.rfStartUs-q.startUs),'adcOnsetUs',median(onsetUs), ...
    'priorStartUs',q.startUs,'nextStartUs',next,'minContrastDb',min(contrastDb),'folder',out);
fprintf('Pilot %.5f MHz | RF-LO delay %.6f us | ADC onset %+0.3f us | new LO %.4f us\n', ...
    result.measuredMHz,result.rfMinusLoPathUs,result.adcOnsetUs,next);
if cal
    assert(next>=60 && next<=68,'bench:ReplayDelay','本振调整量异常。');
    result.passed = true;
    file = fullfile(out,'calibration.json');
    writelines(string(jsonencode(result)),file,'Encoding','UTF-8');
    fprintf('REPLAY_CALIBRATION=%s\n',file);
    return
end
assert(abs(center-50e6)<1e6,'bench:ReplayDrift','回放与标定差异超过 1 MHz，请重新标定。');
% 已知点的实测起点后留 1.5 us，取 96 us。实数 IF 混到复基带，再截取正频邻域。
N = 19200;
first = start(13:552)+round((median(onsetUs)+1.5)*200);
raw = complex(zeros(540,1024));
mix = 2*exp(-2i*pi*(center/200e6)*(0:N-1))/N;
take = mod(-512:511,20000)+1;
for k = 1:540
    x = read_adc(fid,first(k),N);
    y = fft((x-mean(x)).*mix,20000);
    raw(k,:) = y(take);
end
[peak,strengthBin] = max(abs(raw),[],2);
snrDb = 20*log10(peak./max(median(abs(raw),2),eps));
writetable(table((1:540)',first,strengthBin,snrDb,'VariableNames', ...
    {'sourceRow','adcSample0','peakBin','peakToMedianDb'}),fullfile(out,'profiles.csv'));
assert(all(isfinite(snrDb)) && min(snrDb)>0 && median(snrDb(1:20))>12 && median(snrDb(21:end))>12, ...
    'bench:ReplaySignal','角反或无人机信号异常，检查时间窗和模拟链路。');
% 角反强点移到零格后取快时间相位。窗外为零，不放大幅度凹陷。
[~,bin] = max(movsum(abs(raw(1:20,:)).^2,5,2),[],2);
off = -56:56;
gate = min(1,(56-abs(off))/16);
refs = complex(zeros(20,1024));
for j = 1:20
    assert(bin(j)>56 && bin(j)<=968,'bench:ReplayEdge','角反峰触及距离窗边界。');
    refs(j,mod(off,1024)+1) = raw(j,bin(j)+off).*gate;
end
[~,ref] = max(sum(abs(refs).^2,2));
mask = exp(-1i*angle(ifft(refs(ref,:))));
corrected = fft(ifft(raw,[],2).*mask,[],2);
result.kind = "reconstructed_100us";
if simulation, result.kind = "simulation_100us"; end
result.cornerReference = ref;
result.focus = focus;
if focus=="legacy", result.minPowerDb = minPowerDb; end
result.gateSamples = N;
result.rangeSpacingM = 3e8/(2*60e12)*1e4;
save(fullfile(out,'profiles.mat'),'raw','corrected','mask','first','ref','slots','snrDb','q');
for label = ["corner","uav"]
    ii = find(slots.group==label)-12;
    state = bench_replay_focus(corrected(ii,:),label=="corner",focus,minPowerDb);
    state.ii = ii;
    save(fullfile(out,label+".mat"),'-struct','state','-v7');
    prob = state.image(:).^2; prob = prob(prob>0)/sum(prob);
    stats = struct('pulses',numel(ii),'referenceBin',state.point.referenceBin, ...
        'medianPeakDb',median(snrDb(ii)),'entropy',-sum(prob.*log(prob)), ...
        'alignment',state.registration.mode,'phaseMode',state.point.mode,'window',state.p.windowType, ...
        'slowTimePadding',state.p.slowTimeZeroPaddingFactor,'rangeInterpolation',state.p.rangeInterpolation);
    if label=="uav"
        reg = state.registration;
        stats.pairCount = sum(reg.pairs(:,1));
        stats.iterations = numel(reg.radiiBins);
        stats.rmsResidualBins = reg.fitRmsBins;
        if isfield(reg,'edgeTable')
            stats.outlierCount = reg.outlierCount;
            writetable(reg.edgeTable,fullfile(out,'uav_pairs.csv'));
        end
        if isfield(state.point,'phaseCoherence')
            stats.medianPhaseCoherence = median(state.point.phaseCoherence);
            stats.phaseBinLimits = state.p.phaseBins([1 end]);
        end
        writetable(table((1:numel(ii))',state.shift,state.shift*result.rangeSpacingM, ...
            angle(state.factor),[NaN;reg.adjacentRho],'VariableNames', ...
            {'segment','shiftBins','shiftM','correctionRad','adjacentRho'}),fullfile(out,'uav_track.csv'));
    end
    result.(label) = stats;
    plot_focus(state,label,prefix,out);
end
result.passed = true;
writelines(string(jsonencode(result)),fullfile(out,'summary.json'),'Encoding','UTF-8');
fprintf('REPLAY_IMAGES=%s\n',out);
end

function x = read_adc(fid,offset,n)
%READ_ADC 从有符号小端 int16 无头长流按零基样点取一行。
assert(fseek(fid,2*offset,'bof')==0,'bench:ReplaySeek','ADC seek failed');
x = fread(fid,[1 n],'int16=>double');
assert(numel(x)==n && any(x~=0) && ~any(x<=-32768 | x>=32767), ...
    'bench:ReplayADC','ADC 短读、全零或满量程。');
end

function [hz,contrast,onset] = measure_pilots(fid,starts)
%MEASURE_PILOTS 检查已知点的通带、前沿与频率，剔除前导静默区。
hz = zeros(size(starts)); contrast = hz; onset = hz;
for k = 1:numel(starts)
    a = read_adc(fid,starts(k)-4000,28000);
    a = a-mean(a(1:2000));
    power = movmean(a.^2,100);
    mid = median(power(6001:22000));
    contrast(k) = 10*log10(mid/max(mean(power(1:2000)),eps));
    rise = find(power>mid/2,1);
    assert(~isempty(rise) && rise>2000 && rise<=5801,'bench:ReplayOnset','未找到导频前沿。');
    onset(k) = (rise-4001)/200;
    spectrum = abs(fft(a(rise+(800:17799)),65536));
    [~,j] = max(spectrum(2:32768)); j = j+1;
    hz(k) = (j-1)*200e6/65536;
end
end

function plot_focus(s,label,prefix,out)
%PLOT_FOCUS 同时保留全多普勒与近零多普勒视图，各图按峰值归一化。
uav = label=="uav";
fig = figure('Visible','off','Color','w','Position',[20 20 1000+440*uav 445]);
clean = onCleanup(@()close(fig));
lay = tiledlayout(1,2+uav,'Padding','compact','TileSpacing','compact');
nexttile;
r = abs(s.fineHrrp);
imagesc(s.fineRangeM,1:size(r,1),20*log10(max(r/max(r,[],'all'),1e-6)),[-32 0]);
axis xy; xlim([-0.7 0.7]); title('Aligned HRRP'); ylabel('Segment'); xlabel('Relative range (m)');
for k = 1:1+uav
    keep = true(size(s.cycles));
    depth = 45;
    heading = 'ISAR';
    if k==2
        keep = abs(s.cycles)<=0.035;
        depth = 35;
        heading = 'Near zero Doppler';
    end
    v = s.fineImage(keep,:);
    nexttile;
    imagesc(s.fineRangeM,s.cycles(keep),20*log10(max(v/max(v,[],'all'),1e-6)),[-depth 0]);
    axis xy; xlim([-0.7 0.7]); xlabel('Relative range (m)'); ylabel('Cycles / segment'); title(heading);
    colorbar;
end
colormap(turbo);
title(lay,prefix+label+" | 100 µs | "+s.p.focus+" | "+replace(s.point.mode,"_"," ")+" | "+s.p.windowType);
exportgraphics(fig,fullfile(out,label+".png"),'Resolution',135);
end
