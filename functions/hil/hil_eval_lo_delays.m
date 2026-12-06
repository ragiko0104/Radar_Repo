function report = hil_eval_lo_delays(capture, evalCfg)
%HIL_EVAL_LO_DELAYS 用示波器实射频记录评测合路 LFM 本振的起始时延。
%
% 功能说明：
%   按 PRI 在触发时间轴上分块下变频、多相抽取和重叠保留互相关。盲检
%   完成后才引入目标先验，以一对一共识匹配估计各 PRI 的公共时延。
%   时刻均相对本 PRI 起点；已知 hardwareDelaySec 计入期望时刻，绝对
%   误差为实测减期望，相对误差再减去本 PRI 的未知公共偏置（均带符号）。
%
% 输入参数：
%   capture - 标量结构，voltageV 为 N×1 实电压 (V)，sampleRateHz (Hz)，
%     timeOriginSec 为记录首点相对于触发沿的时刻 (s)，默认 0。
%   evalCfg - 可选标量结构。targetRangeM、frequencyBiasHz、fStartHz、
%     fStopHz、pulseWidthSec、priSec 和 c 默认取自 rv_isar_default_config。
%     biasMode 默认 "isar"，可选 "none"；hardwareDelaySec 默认 0；
%     useTimeOrigin 默认 true。numPulses 默认 [] 自动计算，maxPulses 默认 Inf。
%     windowType 默认 hamming，可选 hann/rect。minSnrDb/dynamicRangeDb
%     默认 15/25 dB，minPeakSeparationSec 默认 50 ns，relToleranceSec 默认
%     5 ns。consensusToleranceSec 默认 max(5 倍相对容差,50 ns)，matchGateSec
%     默认 max(20 倍相对容差,200 ns)。absToleranceSec、maxAmpSpreadDb 默认
%     Inf。allowExtraPeaks、enablePlot 默认 false。
%
% 输出参数：
%   report - 标量结构。expectedTable、perPulse(1×Np)、targetSummaryTable
%     给出先验、逐脉冲和逐目标统计；峰幅为正弦峰值 (V)，抖动为匹配
%     脉冲间相对误差的样本标准差和峰峰值。另含实际配置、采样信息、
%     整帧判定、原因及可选图窗。缺测指标为 NaN。需要 Signal Processing
%     Toolbox 的 upfirdn 和公共库 signal.Peak_fit。

if nargin<2 || isempty(evalCfg), evalCfg = struct(); end
cfg = configuration(evalCfg);
capture = hil_load_dso_waveform(capture);
fs = capture.sampleRateHz;
if fs <= 2*max(cfg.fStartHz,cfg.fStopHz)
    error('hil:LoNyquist','实射频采样率必须严格大于 %.6g GSa/s。',2*max(cfg.fStartHz,cfg.fStopHz)/1e9);
end
numSamples = numel(capture.voltageV);
durationSec = numSamples/fs;
origin = capture.timeOriginSec*double(cfg.useTimeOrigin);
np = cfg.numPulses;
if isempty(np)
    ratio = durationSec/cfg.priSec;
    np = max(1,floor(ratio+8*eps(ratio)));
end
np = min(np,cfg.maxPulses);
cfg.numPulses = np;
plan = compression_plan(cfg,fs,numSamples);
targetIndex = (1:numel(cfg.targetRangeM)).';
targetRangeM = cfg.targetRangeM;
frequencyBiasHz = cfg.frequencyBiasHz;
expectedStartSec = 2*targetRangeM/cfg.c + cfg.hardwareDelaySec;
if cfg.biasMode=="isar"
    expectedStartSec = expectedStartSec-frequencyBiasHz/plan.slope;
end
expectedTable = table(targetIndex,targetRangeM,frequencyBiasHz,expectedStartSec);
lastComplete = floor((numSamples-1)/plan.factor)+1-plan.nRef;
guard = max(17,ceil(cfg.minPeakSeparationSec*plan.rate)+1);
for p = 1:np
    epoch = (p-1)*cfg.priSec;
    % k 为从记录首点起算的零基基带样点号。右侧允许借用下一 PRI 的参考脉宽；
    % 每个起始时刻只归属一个 PRI，只评测有完整参考窗支持的时刻。
    first = max(0,grid_ceil((epoch-origin)*plan.rate));
    last = min(grid_ceil((p*cfg.priSec-origin)*plan.rate)-1,lastComplete);
    % 峰检测也借用边界两侧的邻点，否则下一 PRI 的主瓣上升沿可能被误报 EXTRA。
    left = max(0,first-guard);
    right = min(lastComplete,last+guard);
    if last<first, right = left-1; end
    t0 = origin-epoch+left/plan.rate;
    y = compress_pri(capture.voltageV,origin,left,right,plan);
    [peaks,noiseV,traceSec,traceV] = detect_peaks(y,t0,plan.rate,cfg,first-left+1,last-left+1);
    pulse = assess_pulse(peaks,expectedTable,cfg);
    pulse.pulseIndex = p;
    pulse.noiseFloorV = noiseV;
    pulse.compressedTimeSec = traceSec;
    pulse.compressedEnvelopeV = traceV;
    if p==1, perPulse = repmat(pulse,1,np); end
    perPulse(p) = pulse;
end
report = struct('passed',all([perPulse.passed]),'verdict',"PASS",'config',cfg, ...
    'waveformInfo',struct('sampleRateHz',fs,'numSamples',numSamples,'durationSec',durationSec, ...
    'timeOriginSec',capture.timeOriginSec,'analysisOriginSec',origin,'sourcePath',capture.sourcePath, ...
    'format',capture.format,'decimationFactor',plan.factor,'fsBbHz',plan.rate,'numPulses',np), ...
    'expectedTable',expectedTable,'perPulse',perPulse,'targetSummaryTable',summarize(perPulse), ...
    'summaryReason',"",'figureHandle',[]);
if ~report.passed, report.verdict = "FAIL"; end
report.summaryReason = verdict_reason(perPulse,cfg.allowExtraPeaks);
if cfg.enablePlot, report.figureHandle = diagnostic_plot(report); end
end

function cfg = configuration(overrides)
if ~isscalar(overrides) || ~isstruct(overrides)
    error('hil:LoConfig','evalCfg 必须是标量结构。');
end
sim = rv_isar_default_config();
cfg = struct('targetRangeM',sim.targets.R0,'frequencyBiasHz',sim.isar.frequencyBiasHz, ...
    'fStartHz',sim.isar.fL,'fStopHz',sim.isar.fH,'pulseWidthSec',sim.isar.Tr, ...
    'priSec',sim.isar.T,'c',sim.constants.c,'biasMode',"isar",'hardwareDelaySec',0, ...
    'numPulses',[],'maxPulses',Inf,'useTimeOrigin',true,'windowType',"hamming", ...
    'minSnrDb',15,'dynamicRangeDb',25,'minPeakSeparationSec',50e-9, ...
    'relToleranceSec',5e-9,'absToleranceSec',Inf,'maxAmpSpreadDb',Inf, ...
    'consensusToleranceSec',[],'matchGateSec',[],'allowExtraPeaks',false,'enablePlot',false);
for key = string(fieldnames(overrides)).'
    if ~isfield(cfg,key), error('hil:LoConfig','未知的评测参数 %s。',key); end
    cfg.(key) = overrides.(key);
end
for key = ["targetRangeM","frequencyBiasHz"]
    validateattributes(cfg.(key),{'numeric'},{'vector','nonempty','real','finite'},mfilename,char(key));
    cfg.(key) = double(cfg.(key)(:));
end
if any(cfg.targetRangeM<0), error('hil:LoRange','目标斜距不能为负。'); end
biasIndex = mod((0:numel(cfg.targetRangeM)-1).',numel(cfg.frequencyBiasHz))+1;
cfg.frequencyBiasHz = reshape(cfg.frequencyBiasHz(biasIndex),[],1);
for key = ["c","fStartHz","fStopHz","pulseWidthSec","priSec","minPeakSeparationSec"]
    validateattributes(cfg.(key),{'numeric'},{'scalar','real','finite','positive'},mfilename,char(key));
    cfg.(key) = double(cfg.(key));
end
if cfg.fStartHz==cfg.fStopHz || cfg.pulseWidthSec>cfg.priSec
    error('hil:LoChirp','扫频带宽须非零，脉宽须小于或等于 PRI。');
end
validateattributes(cfg.hardwareDelaySec,{'numeric'},{'scalar','real','finite'});
cfg.hardwareDelaySec = double(cfg.hardwareDelaySec);
for key = ["relToleranceSec","minSnrDb","dynamicRangeDb"]
    validateattributes(cfg.(key),{'numeric'},{'scalar','real','finite','nonnegative'},mfilename,char(key));
    cfg.(key) = double(cfg.(key));
end
if isempty(cfg.consensusToleranceSec), cfg.consensusToleranceSec = max(5*cfg.relToleranceSec,50e-9); end
if isempty(cfg.matchGateSec), cfg.matchGateSec = max(20*cfg.relToleranceSec,200e-9); end
for key = ["consensusToleranceSec","matchGateSec"]
    validateattributes(cfg.(key),{'numeric'},{'scalar','real','finite','positive'},mfilename,char(key));
    cfg.(key) = double(cfg.(key));
end
for key = ["absToleranceSec","maxAmpSpreadDb"]
    validateattributes(cfg.(key),{'numeric'},{'scalar','real','nonnegative','nonnan'},mfilename,char(key));
    cfg.(key) = double(cfg.(key));
end
if ~isempty(cfg.numPulses)
    validateattributes(cfg.numPulses,{'numeric'},{'scalar','integer','positive','finite'});
    cfg.numPulses = double(cfg.numPulses);
end
if ~isequal(cfg.maxPulses,Inf)
    validateattributes(cfg.maxPulses,{'numeric'},{'scalar','integer','positive','finite'});
    cfg.maxPulses = double(cfg.maxPulses);
end
for key = ["useTimeOrigin","allowExtraPeaks","enablePlot"]
    validateattributes(cfg.(key),{'numeric','logical'},{'scalar','binary'},mfilename,char(key));
    cfg.(key) = logical(cfg.(key));
end
cfg.biasMode = validatestring(cfg.biasMode,{'isar','none'});
cfg.windowType = validatestring(cfg.windowType,{'hamming','hann','rect'});
cfg.biasMode = string(cfg.biasMode);
cfg.windowType = string(cfg.windowType);
end

function plan = compression_plan(cfg,fs,n)
bw = abs(cfg.fStopHz-cfg.fStartHz);
limit = fs/(1.25*bw);
m = max(1,floor(limit+4*eps(limit)));
% 优先选输入/输出均为整数 Hz 的时钟比（50 GHz -> 10 GHz，128 GHz -> 8 GHz）。
if abs(fs-round(fs))<=8*eps(fs) && m>1
    divisor = m;
    while divisor>1 && mod(round(fs),divisor)~=0, divisor = divisor-1; end
    if divisor>1, m = divisor; end
end
rate = fs/m;
nRef = grid_ceil(cfg.pulseWidthSec*rate);
if nRef<3, error('hil:LoReference','参考脉宽至少需要 3 个基带采样点。'); end
slope = (cfg.fStopHz-cfg.fStartHz)/cfg.pulseWidthSec;
fc = (cfg.fStartHz+cfg.fStopHz)/2;
index = (0:nRef-1).';
switch cfg.windowType
    case "hamming", win = hamming(nRef);
    case "hann",    win = hann(nRef);
    case "rect",    win = ones(nRef,1);
end
win = win/norm(win);
ref = single(win.*exp(1i*pi*slope*(index/rate-cfg.pulseWidthSec/2).^2));
nfft = 2^nextpow2(2*nRef);
% 参考先作单位能量归一。再除以相干增益，使纯正弦 chirp 的峰幅单位为 V。
response = conj(fft(ref,nfft))/single(sum(win));
half = m*max(8,ceil(64/m));
cutoffHz = (bw+rate)/4;
taps = single(fir1(2*half,2*cutoffHz/fs,kaiser(2*half+1,8)));
block = min(max(1,floor(2e6/m)),min(ceil(n/m),ceil(cfg.priSec*rate)+nRef+1));
span = (block-1)*m+1+2*half;
% 只缓存一个块的载波，每块另外乘绝对首点的相位；相位计算使用 double。
osc = single(2*exp((-2i*pi*fc/fs)*(0:span-1).'));
plan = struct('factor',m,'rate',rate,'slope',slope,'fc',fc,'fs',fs,'half',half, ...
    'taps',taps,'block',block,'osc',osc,'response',response,'nRef',nRef,'nfft',nfft);
end

function k = grid_ceil(x)
k = ceil(x-4*eps(max(1,abs(x))));
end

function y = compress_pri(v,origin,first,last,plan)
count = last-first+1;
if count<1, y = complex(zeros(0,1,'single')); return; end
m = plan.factor;
d = plan.half;
nBb = count+plan.nRef-1;
bb = complex(zeros(nBb,1,'single'));
for k = 1:plan.block:nBb
    nb = min(plan.block,nBb-k+1);
    start = (first+k-1)*m-d; % 零基 RF 输入，左右各留 d 点
    span = (nb-1)*m+1+2*d;
    lo = max(0,start);
    hi = min(numel(v)-1,start+span-1);
    if lo==start && hi==start+span-1
        raw = v(lo+1:hi+1);
    else
        raw = zeros(span,1,'single');
        raw(lo-start+1:hi-start+1) = v(lo+1:hi+1);
    end
    phase = single(exp(-2i*pi*mod(plan.fc*origin+start*(plan.fc/plan.fs),1)));
    mixed = (raw.*plan.osc(1:span)).*phase;
    decimated = upfirdn(mixed,plan.taps,1,m);
    % 输入从首中心前 d 点开始，卷积又延后 d 点；2d/M 始终为整数。
    skip = 2*d/m;
    bb(k:k+nb-1) = decimated(skip+1:skip+nb);
end
hop = plan.nfft-plan.nRef+1;
y = complex(zeros(count,1,'single'));
for k = 1:hop:count
    nb = min(hop,count-k+1);
    block = fft(bb(k:k+nb+plan.nRef-2),plan.nfft);
    corr = ifft(block.*plan.response);
    % 前 nb 点均有完整右侧重叠区，尾部环绕污染的 nRef-1 点丢弃。
    y(k:k+nb-1) = corr(1:nb);
end
end

function [peaks,noise,tTrace,vTrace] = detect_peaks(y,t0,rate,cfg,first,last)
peaks = table(zeros(0,1),zeros(0,1),zeros(0,1), ...
    'VariableNames',{'measuredStartSec','peakAmpV','snrDb'});
noise = NaN;
tTrace = zeros(0,1);
vTrace = zeros(0,1,'single');
if isempty(y), return; end
a = abs(y);
core = a(first:last);
[tTrace,vTrace] = envelope_trace(core,t0+(first-1)/rate,rate);
% 复高斯噪声包络为 Rayleigh，median/RMS = sqrt(log(2))。
noise = max(double(median(core))/sqrt(log(2)),double(realmin('single')));
strongest = double(max(core));
if strongest==0, return; end
threshold = max(noise*10^(cfg.minSnrDb/20),strongest*10^(-cfg.dynamicRangeDb/20));
idx = find(a>=threshold);
atLeastLeft = a(idx)>=a(max(idx-1,1));
aboveRight = a(idx)>a(min(idx+1,numel(a))) | idx==numel(a);
idx = idx(atLeastLeft & aboveRight);
[~,order] = sort(a(idx),'descend');
excluded = false(numel(a),1);
selected = zeros(numel(idx),1);
n = 0;
radius = max(0,grid_ceil(cfg.minPeakSeparationSec*rate)-1);
for j = order(:).'
    k = idx(j);
    if excluded(k), continue; end
    n = n+1;
    selected(n) = k;
    excluded(max(1,k-radius):min(numel(a),k+radius)) = true;
end
selected = sort(selected(1:n));
startSec = zeros(n,1);
amp = zeros(n,1);
for j = 1:n
    [pos,amp(j)] = refine_peak(y,selected(j));
    startSec(j) = t0+(pos-1)/rate;
end
peaks = table(startSec,amp,20*log10(amp/noise),'VariableNames',peaks.Properties.VariableNames);
peaks = peaks(startSec>=0 & startSec<cfg.priSec,:);
end

function [pos,amp] = refine_peak(y,k)
lo = max(1,k-16);
hi = min(numel(y),k+16);
pos = k;
amp = double(abs(y(k)));
if hi==lo, return; end
factor = 16;
fine = abs(interpft(double(y(lo:hi)),factor*(hi-lo+1)));
j = 1+(k-lo)*factor;
left = max(1,j-factor);
right = min(1+(hi-lo)*factor,j+factor);
[amp,i] = max(fine(left:right));
j = left+i-1;
delta = 0;
if j>left && j<right && 2*amp>fine(j-1)+fine(j+1)
    delta = signal.Peak_fit([-1 0 1],fine(j-1:j+1));
    amp = amp+0.25*(fine(j+1)-fine(j-1))*delta;
end
pos = lo+(j-1+delta)/factor;
end

function [t,v] = envelope_trace(a,t0,rate)
% 每个显示箱保留实际最大值及其时刻，细主瓣不会落在绘图抽样点之间。
stride = max(1,ceil(numel(a)/2048));
full = floor(numel(a)/stride);
[v,at] = max(reshape(a(1:stride*full),stride,full),[],1);
index = (0:full-1)*stride+at-1;
if full*stride<numel(a)
    [v(end+1),at] = max(a(full*stride+1:end));
    index(end+1) = full*stride+at-1;
end
t = t0+index(:)/rate;
v = v(:);
end

function pulse = assess_pulse(peaks,targets,cfg)
expected = targets.expectedStartSec;
detected = peaks.measuredStartSec;
offset = consensus_offset(expected,detected,cfg.consensusToleranceSec);
d = detected-expected.';
[row,col] = find(abs(d-offset)<=cfg.matchGateSec);
residual = abs(d(sub2ind(size(d),row,col))-offset);
[~,order] = sort(residual);
used = false(height(peaks),1);
match = zeros(height(targets),1);
for k = order(:).'
    i = col(k);
    j = row(k);
    if match(i)==0 && ~used(j)
        match(i) = j;
        used(j) = true;
    end
end
found = match>0;
measured = nan(size(expected));
amp = measured;
snr = measured;
measured(found) = detected(match(found));
amp(found) = peaks.peakAmpV(match(found));
snr(found) = peaks.snrDb(match(found));
absErr = measured-expected;
relErr = absErr-offset;
relAmp = nan(size(amp));
if any(found), relAmp(found) = 20*log10(amp(found)/max(amp(found))); end
status = repmat("PASS",height(targets),1);
status(-relAmp>cfg.maxAmpSpreadDb) = "FAIL_AMP";
status(snr<cfg.minSnrDb) = "FAIL_SNR";
status(abs(absErr)>cfg.absToleranceSec) = "FAIL_ABS";
status(abs(relErr)>cfg.relToleranceSec) = "FAIL_REL";
status(~found) = "MISSING";
targets.measuredStartSec = measured;
targets.absErrorSec = absErr;
targets.relErrorSec = relErr;
targets.equivRangeErrorM = (0.5*cfg.c)*relErr;
targets.absEquivRangeErrorM = (0.5*cfg.c)*absErr;
targets.peakAmpV = amp;
targets.relAmpDb = relAmp;
targets.snrDb = snr;
targets.status = status;
extras = peaks(~used,:);
extras.status = repmat("EXTRA",height(extras),1);
pulse = struct('targetTable',targets,'extraPeaksTable',extras,'commonOffsetSec',offset, ...
    'matchedCount',nnz(found),'missingCount',nnz(~found),'extraCount',height(extras), ...
    'maxAbsRelErrorSec',max(abs(relErr),[],'omitnan'), ...
    'passed',all(status=="PASS") && (cfg.allowExtraPeaks || isempty(extras)));
end

function offset = consensus_offset(expected,detected,tol)
offset = NaN;
if isempty(detected), return; end
expected = sort(expected);
detected = sort(detected);
d = sort(reshape(detected-expected.',[],1));
% 每条可行边在 [d-tol,d+tol] 内有效。只要检查所有闭区间端点
% 和相邻端点中点，即可覆盖全部可行图，包括仅在一个端点相交的边。
edges = unique([d-tol;d+tol]);
centers = unique([edges;edges(1:end-1)+diff(edges)/2;d]);
% 活动边数是独立配对数的上界，先检查最密的区间。
slack = 8*eps(max([abs(d);tol]));
lo = 1;
hi = 0;
counts = zeros(size(centers));
for k = 1:numel(centers)
    while hi<numel(d) && d(hi+1)<=centers(k)+tol+slack, hi=hi+1; end
    while lo<=hi && d(lo)<centers(k)-tol-slack, lo=lo+1; end
    counts(k) = hi-lo+1;
end
[~,order] = sort(counts,'descend');
bestCount = 0;
bestCost = Inf;
inliers = zeros(min(numel(expected),numel(detected)),1);
for k = order(:).'
    if counts(k)<bestCount, break; end
    center = centers(k);
    i = 1;
    j = 1;
    n = 0;
    % 两条有序时间轴：当前最早的一对可匹配时立即配对，保留最大的
    % 一对一内点数（交换任意交叉配对均不会减少后续可匹配数）。
    while i<=numel(expected) && j<=numel(detected)
        delta = detected(j)-expected(i);
        if delta<center-tol-slack
            j = j+1;
        elseif delta>center+tol+slack
            i = i+1;
        else
            n = n+1;
            inliers(n) = delta;
            i = i+1;
            j = j+1;
        end
    end
    if n<max(1,bestCount), continue; end
    value = median(inliers(1:n));
    cost = sum(abs(inliers(1:n)-value));
    if n>bestCount || cost<bestCost || (cost==bestCost && abs(value)<abs(offset))
        bestCount = n;
        bestCost = cost;
        offset = value;
    end
end
end

function s = summarize(pulses)
s = pulses(1).targetTable(:,{'targetIndex','targetRangeM','expectedStartSec'});
nt = height(s);
np = numel(pulses);
a = nan(nt,np);
r = a;
amp = a;
snr = a;
passed = false(nt,np);
for p = 1:np
    t = pulses(p).targetTable;
    a(:,p) = t.absErrorSec;
    r(:,p) = t.relErrorSec;
    amp(:,p) = t.peakAmpV;
    snr(:,p) = t.snrDb;
    passed(:,p) = t.status=="PASS";
end
s.meanAbsErrorSec = mean(a,2,'omitnan');  % 带符号绝对时延误差的均值
s.meanMeasuredStartSec = s.expectedStartSec+s.meanAbsErrorSec;
s.meanRelErrorSec = mean(r,2,'omitnan');
s.stdRelErrorSec = std(r,0,2,'omitnan');
s.peakToPeakJitterSec = max(r,[],2,'omitnan')-min(r,[],2,'omitnan');
s.maxAbsRelErrorSec = max(abs(r),[],2,'omitnan');
s.maxAbsErrorSec = max(abs(a),[],2,'omitnan');
s.meanPeakAmpV = mean(amp,2,'omitnan');
s.meanSnrDb = mean(snr,2,'omitnan');
s.matchedPulseCount = sum(isfinite(a),2);
s.passedPulseCount = sum(passed,2);
end

function msg = verdict_reason(pulses,allowExtra)
reason = strings(0,1);
for p = 1:numel(pulses)
    t = pulses(p).targetTable;
    for status = unique(t.status).'
        if status=="PASS", continue; end
        ids = join(string(t.targetIndex(t.status==status)),",");
        reason(end+1) = "脉冲 "+p+" "+status+" 目标 "+ids; %#ok<AGROW>
    end
    if pulses(p).extraCount>0 && ~allowExtra
        reason(end+1) = "脉冲 "+p+" EXTRA 多余峰 "+pulses(p).extraCount+" 个"; %#ok<AGROW>
    end
end
if isempty(reason)
    msg = "全部 "+numel(pulses)+" 个脉冲的目标均通过";
    if sum([pulses.extraCount])>0, msg = msg+"，已允许多余峰 "+sum([pulses.extraCount])+" 个"; end
else
    msg = join(reason(:),"；");
end
end

function fig = diagnostic_plot(report)
fig = figure('Name','合路 LFM 本振时延评测','NumberTitle','off');
layout = tiledlayout(fig,2,2);
ax1 = nexttile(layout);
ax2 = nexttile(layout);
ax3 = nexttile(layout);
ax4 = nexttile(layout);
hold(ax1,'on'); hold(ax2,'on'); hold(ax3,'on'); hold(ax4,'on');
for pulse = report.perPulse
    t = pulse.targetTable;
    label = "PRI "+pulse.pulseIndex;
    plot(ax1,pulse.compressedTimeSec*1e6,20*log10(max(pulse.compressedEnvelopeV,realmin('single'))), ...
        'DisplayName',label);
    scatter(ax1,t.measuredStartSec*1e6,20*log10(t.peakAmpV),16,'o','HandleVisibility','off');
    x = pulse.extraPeaksTable;
    scatter(ax1,x.measuredStartSec*1e6,20*log10(x.peakAmpV),32,'rx','HandleVisibility','off');
    plot(ax2,t.targetIndex,t.absErrorSec*1e9,'o-','DisplayName',label);
    plot(ax3,t.targetIndex,t.relErrorSec*1e9,'o-','DisplayName',label);
    yyaxis(ax4,'left'); plot(ax4,t.targetIndex,t.relAmpDb,'o-','DisplayName',label+" 幅度");
    yyaxis(ax4,'right'); plot(ax4,t.targetIndex,t.snrDb,'.--','DisplayName',label+" SNR");
end
xlabel(ax1,'本 PRI 起始时刻 (µs)'); ylabel(ax1,'压缩峰幅 (dBV)');
title(ax1,'压缩包络、匹配峰 (○) 与多余峰 (×)');
xlabel(ax2,'目标编号'); ylabel(ax2,'绝对时延误差 (ns)');
title(ax2,'含公共偏置的误差');
xlabel(ax3,'目标编号'); ylabel(ax3,'相对时延误差 (ns)');
title(ax3,'扣除每个 PRI 的公共偏置');
yline(ax3,report.config.relToleranceSec*1e9,'--');
yline(ax3,-report.config.relToleranceSec*1e9,'--');
xlabel(ax4,'目标编号'); yyaxis(ax4,'left'); ylabel(ax4,'相对峰幅 (dB)');
yyaxis(ax4,'right'); ylabel(ax4,'SNR (dB)'); title(ax4,'逐目标峰幅与信噪比');
for ax = [ax1 ax2 ax3 ax4], grid(ax,'on'); end
if numel(report.perPulse)<=8, legend(ax2,'show','Location','best'); end
title(layout,"合路本振时延评测  "+report.verdict);
end
