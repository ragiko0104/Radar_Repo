function result = hil_process_rf_direct_capture(capture, scene, priorMotion, hilCfg, options)
%HIL_PROCESS_RF_DIRECT_CAPTURE 将复合实射频采集逐脉冲转换为 RV 基带和 ISAR 拍频。
%
% 功能说明：
%   用播放偏移寻址，用物理历元查询目标。RV 在有重叠的短块内下变频，
%   ISAR 仅解析各本振窗附近的射频样本。后端均使用 200 MSa/s 网格。
%
% 输入参数：
%   capture - 标量结构，voltageV 为实电压向量 (V)，sampleRateHz 为采样率 (Hz)。
%   scene - rv_isar_build_scene 返回的标量场景。
%   priorMotion - ISAR 段首的逐目标 rangeM (m)、velocityMps (m/s)，[] 自动选择。
%   hilCfg - 标量 HIL 配置，rx.hardwareDelaySec 单位 s。
%   options - 可选标量结构。frameIndex 和 compositeSliceMode 默认取 rx 设置。
%             captureStartsAtFrame 默认 false，短记录自动按当前帧触发对齐。
%             useTimeOrigin 默认 false，可选 rvOptions、isarOptions 透传给后端。
%
% 输出参数：
%   result - 标量结构，含实际运行的 rv、isar、先验和两段场景。
%            frameIndex 为播放序号，frameEpochSec 和 frameStartSec 单位 s。

if nargin < 5 || isempty(options), options = struct(); end
validateattributes(options,{'struct'},{'scalar'});
validateattributes(capture.voltageV,{'numeric'},{'vector','real','nonempty','nonsparse'});
fs = capture.sampleRateHz;
validateattributes(fs,{'numeric'},{'scalar','finite','real','positive'});
fs = double(fs);
baseHz = 200e6;
ratio = round(fs/baseHz);
if ratio < 200 || abs(fs-ratio*baseHz) > 16*eps(fs)
    error('hil:RfCaptureRate','射频直采需至少 40 GSa/s 且为 200 MSa/s 的整数倍。');
end
mustBeMember(string(hilCfg.tx.waveformType),["composite_rf","composite_200m"]);
[plan,source] = hil_plan_waveforms(scene,hilCfg);
idx = option(options,'frameIndex',hilCfg.rx.frameIndex);
validateattributes(idx,{'numeric'},{'scalar','integer','positive','<=',height(plan.frames)});
epoch = plan.frames.epochSec(idx);
isarOffset = plan.rvDurationSec + hilCfg.tx.rvIsarGapSec;
aligned = option(options,'captureStartsAtFrame',false);
validateattributes(aligned,{'logical','numeric'},{'scalar','binary'});
start = plan.frames.offsetSamples(idx)/plan.fsAwgHz;
if aligned || numel(capture.voltageV)/fs < 1.5*(isarOffset+plan.isarDurationSec)
    start = 0;
end
mode = string(option(options,'compositeSliceMode',hilCfg.rx.compositeSliceMode));
mustBeTextScalar(mode);
mustBeMember(mode,["auto","both","rv_only","isar_only"]);
if mode == "auto", mode = "both"; end
runMode = erase(mode,"_only");
rvScene = source.atEpoch("rv",epoch);
isarScene = source.atEpoch("isar",epoch+isarOffset);
result = struct('runMode',runMode,'ranRV',mode~="isar_only",'ranISAR',mode~="rv_only", ...
    'rv',struct(),'isar',struct(),'priorSource',"truth",'priorMotion',[], ...
    'frameIndex',idx,'frameEpochSec',epoch,'frameStartSec',start,'sliceMode',mode, ...
    'sceneRv',rvScene,'sceneIsar',isarScene);
origin = 0;
useOrigin = option(options,'useTimeOrigin',false);
validateattributes(useOrigin,{'numeric','logical'},{'binary','scalar'});
if useOrigin, origin = capture.timeOriginSec; end
validateattributes(origin,{'numeric'},{'scalar','real','finite'});
delay = hilCfg.rx.hardwareDelaySec;
validateattributes(delay,{'numeric'},{'scalar','real','finite'});
if result.ranRV
    wf = source.rvWf;
    prep = empty_prep("rv",wf,start,fs,delay,origin);
    for p = 1:wf.Na
        pos = pulse_position(start+delay-origin,p,wf.Ta,fs);
        row = rv_record(capture.voltageV,pos,wf,fs,ratio);
        prep.frameMatrix(p,:) = align_grid(row,pos,fs);
    end
    result.rv = hil_process_rv_capture(prep,rvScene,hilCfg,option(options,'rvOptions',struct()));
    m = result.rv.measurement;
    result.priorSource = "rvMeasurement";
    result.priorMotion = struct('rangeM',m.calibratedRangeM(1,:).', ...
        'velocityMps',m.calibratedVelocityMps(1,:).');
end
if ~result.ranISAR, return, end
if ~isempty(priorMotion)
    validateattributes(priorMotion,{'struct'},{'scalar'});
    result.priorSource = "supplied";
elseif result.ranRV && hilCfg.rx.useRvPriorForIsar && ...
        m.matchedCount(1) == numel(isarScene.targets) && ...
        all(isfinite([result.priorMotion.rangeM; result.priorMotion.velocityMps]))
    priorMotion = result.priorMotion;
    priorMotion.rangeM = priorMotion.rangeM + isarOffset*priorMotion.velocityMps;
else
    result.priorSource = "truth";
end

lo = local_starts(isarScene,priorMotion,hilCfg.rx);
cfg = isarScene.cfgISAR;
prep = empty_prep("isar",cfg,start+isarOffset,fs,delay,origin);
for p = 1:cfg.Na
    pos = pulse_position(start+isarOffset+delay-origin,p,cfg.Ta,fs);
    row = isar_record(capture.voltageV,pos,cfg,lo,fs,ratio);
    prep.frameMatrix(p,:) = align_grid(row,pos,fs);
end
isar = hil_process_isar_capture(prep,isarScene,priorMotion,hilCfg,option(options,'isarOptions',struct()));
% atEpoch 的求值器已绑定连续姿态，记录实际使用的物理运动模式。
isar.cfg.bodyRotationMode = scene.cfgISAR.bodyRotationMode;
isar.cfg.omegaBody_B = scene.cfgISAR.omegaBody_B;
isar.scene.cfg = isar.cfg;
isar.targetsISAR = source.targets;
isar.scene.targetsISAR = source.targets;
isar.motion = source.motion;
isar.post.microMotion = source.motion;
isar.scene.microMotion = source.motion;
result.isar = isar;
result.priorMotion = struct('rangeM',isar.scene.priorRangeM,'velocityMps',isar.scene.priorVelocityMps);
end

function value = option(opts,name,fallback)
value = fallback;
if isfield(opts,name), value = opts.(name); end
end

function pos = pulse_position(start,p,pri,fs)
pos = (start+(p-1)*pri)*fs;
if abs(pos-round(pos)) <= 16*eps(max(1,abs(pos))), pos = round(pos); end
end

function prep = empty_prep(chain,timing,start,fs,delay,origin)
baseHz = 200e6;
prep = struct('chain',chain,'frameMatrix',complex(zeros(timing.Na,round(timing.T*baseHz))), ...
    'fsHz',baseHz,'Na',timing.Na,'Ta',timing.Ta,'T',timing.T,'inputSampleRateHz',fs, ...
    'hardwareDelaySec',delay,'timeOriginSec',origin,'segmentOffsetSec',start, ...
    'dcOffsetV',0,'paddedSamples',0);
end

function row = rv_record(volts,pos,wf,fs,ratio)
% 先用多相 FIR 分块降至 400 MHz，再对完整 PRI 作 200 MHz 带宽的理想低通。
% 16 个基带护卫点覆盖 resample 默认 FIR 两侧的瞬态。
n = wf.N;
intermediate = complex(zeros(1,2*n));
for first = 0:4096:n-1
    stop = min(n,first+4096);
    left = max(0,first-16);
    right = min(n,stop+16);
    samples = left*ratio:right*ratio-1;
    v = read_window(volts,round(pos),samples(1),samples(end)+1);
    t = (samples+(round(pos)-pos))/fs;
    mixed = 2*v.*exp((-2j*pi*wf.fc)*t);
    reduced = resample(mixed,2,ratio);
    intermediate(2*first+1:2*stop) = reduced(2*(first-left)+1:2*(stop-left));
end
filtered = signal.sig_ideal_filter_sim_opt(intermediate,2*wf.fs,0,wf.fs,Inf);
row = filtered(1:2:end);
end

function starts = local_starts(scene,prior,rx)
cfg = scene.cfgISAR;
if rx.loMode == "shared_lo"
    range = scene.truth.R0(:);
    if ~isempty(prior), range = prior.rangeM(:); end
    tau = 2*range/cfg.propagationSpeed;
    start = rx.sharedLoStartSec;
    if isempty(start)
        bias = rx.sharedBeatOffsetHz;
        if isempty(bias), bias = cfg.frequencyBiasHz(1); end
        start = tau(1)-bias/cfg.kr;
    end
    validateattributes(start,{'numeric'},{'scalar','real','finite'});
    scene.cfgISAR.frequencyBiasHz = cfg.kr*(tau-start);
end
if any(abs(scene.cfgISAR.frequencyBiasHz) >= cfg.fs_scope/2)
    error('hil:BeatOutsideNyquist','本振偏置超出可采拍频范围。');
end
s = isarpath_build_scene(scene,prior);
starts = s.referenceStartTimeSec;
if rx.loMode == "shared_lo", starts = start; end
end

function row = isar_record(volts,pos,cfg,starts,fs,ratio)
% 各本振独立取窗，重叠处线性叠加。每个窗的首点都落在同一抽取网格上。
n = round(cfg.T*cfg.fs_scope);
row = zeros(1,n);
width = round(cfg.Tr*fs);
fraction = pos-round(pos);
for k = 1:numel(starts)
    lo = round(starts(k)*fs);
    left = max(0,floor(lo/ratio)-64);
    right = min(n,ceil((lo+width)/ratio)+64);
    v = read_window(volts,round(pos),left*ratio,right*ratio);
    echo = hilbert(v);
    first = ceil(lo+fraction);
    last = min(right*ratio,ceil(lo+width+fraction));
    indices = max(left*ratio,first):last-1;
    local = indices-left*ratio+1;
    echo = echo(local);
    scale = sqrt(mean(abs(echo).^2));
    if scale == 0, continue, end
    t = (indices-lo-fraction)/fs;
    ref = exp(2j*pi*(cfg.fL*t+0.5*cfg.kr*t.^2));
    mixed = zeros(size(v));
    mixed(local) = radar.build_local_reference_dechirp(echo,[],ref,"ANALYTIC_IF",scale,1);
    % 两级抽取的中间采样率为 400 MHz，保留目标通带到最后一级理想滤波。
    reduced = resample(mixed,2,ratio);
    reduced = signal.sig_ideal_filter_sim_opt(reduced,2*cfg.fs_scope,0,cfg.fs_scope,Inf);
    row(left+1:right) = row(left+1:right) + real(reduced(1:2:end))/numel(starts);
end
row = signal.keep_positive_frequency(row);
row = row-mean(row);
end

function v = read_window(volts,start,left,right)
if start+left < 0 || start+right > numel(volts)
    error('hil:MissingPulse','射频采集未覆盖脉冲所需的样本区间 [%d,%d)。',start+left,start+right);
end
v = reshape(double(volts(start+left+1:start+right)),1,[]);
validateattributes(v,{'double'},{'finite'});
end

function row = align_grid(row,pos,fs)
fraction = pos-round(pos);
if fraction == 0, return, end
n = numel(row);
padded = [zeros(1,32),row,zeros(1,32+mod(n,2))];
padded = signal.circshift_frac_LONMP(padded,200e6,-fraction/fs);
row = padded(32+(1:n));
end
