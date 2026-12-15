function [H,refs,audit]=isarpath_synthesize_profiles(target,sensor,cfg,prior,t,p)
%ISARPATH_SYNTHESIZE_PROFILES 逐脉冲合成目标与 CV/CA 先验参考的距离像。
%
% 功能说明：
%   四点模型分别去斜后相干求和。RCS 模型通过 rcs_generate_isar_beat
%   在单发射频缓冲中完成去斜与抽取。两者共用时域截窗与距离像处理。
%   异带宽时保留完整射频回波，各诊断通道按同一发的实际本振起点去斜。
%
% 输入参数：
%   target - 四散射点目标或 metadata.rcs.enabled 为真的 RCS 目标，可为空。
%   sensor, cfg - 雷达状态与 ISAR 波形配置，采样率单位 Hz，时长单位 s。
%   prior - 单目标距离、速度、加速度先验及本振起点 loStartSec (s)。
%   t, p - np 个脉冲的绝对慢时间 (s) 与 isarpath_settings 后处理参数。
%
% 输出参数：
%   H - np×p.hrrfBins×5 复距离像，首通道为总场，后四通道为隔离点。
%   refs - np×p.hrrfBins×2 复距离像，依次为 CV、CA，关闭先验时为零。
%   audit - 合成诊断，hasIsolatedChannels 指示隔离点通道是否有效。
%           loStartSecPerPulse 为 np×1 生效本振起点 (s，含附加时延)。
hasTarget=~isempty(target);
isRcs=hasTarget && isstruct(target) && isfield(target,'metadata') && ...
    isfield(target.metadata,'rcs') && isfield(target.metadata.rcs,'enabled') && ...
    logical(target.metadata.rcs.enabled);
moving = isfield(p,'loTrackingMode') && p.loTrackingMode ~= "FIXED_FIRST_PULSE";
partial = false;
loDurationSec = cfg.Tr;
deltaFHz = 0;
if isfield(cfg,'lo') && ~isempty(cfg.lo)
    waveform = isarpath_resolve_waveform(cfg);
    partial = waveform.isPartialBand;
    if partial
        loDurationSec = waveform.lo.Tr;
        deltaFHz = waveform.deltaFHz;
    end
end
analyticLo = moving || partial;
txDelay = 0;
refDelay = 0;
frozen = analyticLo && isfield(cfg,'echoMode') && strcmpi(cfg.echoMode,'stopAndGo');
if analyticLo
    if isfield(prior,'tauTxSec'), txDelay = prior.tauTxSec; end
    if isfield(prior,'tauRefSec'), refDelay = prior.tauRefSec; end
    if moving
        nominal = prior.loStartSec + 2*prior.velocityMps*(t(:)-prior.epochSec)/cfg.propagationSpeed;
    else
        nominal = repmat(prior.loStartSec,numel(t),1);
    end
    if ~moving || ~isfield(prior,'loStartSecPerPulse') || isempty(prior.loStartSecPerPulse)
        prior.loStartSecPerPulse = nominal;
        if moving && p.loTrackingMode == "MOVING_QUANTIZED_400MHZ"
            prior.loStartSecPerPulse = round(nominal*p.loQuantizationHz)/p.loQuantizationHz;
        end
    end
    validateattributes(prior.loStartSecPerPulse,{'numeric'},{'column','numel',numel(t),'real','finite'});
    starts = prior.loStartSecPerPulse;
else
    starts = repmat(round(prior.loStartSec*cfg.fs)/cfg.fs,numel(t),1);
    nominal = prior.loStartSec;
end
firstErrorSec = NaN;
if ~isempty(starts), firstErrorSec = starts(1)-nominal(1); end
if isfield(cfg,'nativeWorkers')&&cfg.nativeWorkers>1&&numel(t)>1
    pool=gcp('nocreate');if isempty(pool),pool=parpool('Processes',cfg.nativeWorkers);end
    assert(~isa(pool,'parallel.ThreadPool'),'The library resample MEX requires process workers.');
    serial=cfg;serial.nativeWorkers=1;serial.workerThreadLimit=1;
    futures=parallel.FevalFuture.empty(0,numel(t));
    for j=1:numel(t)
        one=prior;one.verifySceneSum=j==1;
        if analyticLo, one.loStartSecPerPulse = starts(j); end
        futures(j)=parfeval(pool,@isarpath_synthesize_profiles,3,target,sensor,serial,one,t(j),p);
    end
    H=complex(zeros(numel(t),p.hrrfBins,5));refs=complex(zeros(numel(t),p.hrrfBins,2));
    audit=[];
    if isRcs, pulseMeta=cell(numel(t),1); end
    for j=1:numel(t)
        [index,h,r,a]=fetchNext(futures);H(index,:,:)=h;refs(index,:,:)=r;
        if isRcs, pulseMeta{index}=a.rcsMeta; end
        if isempty(audit),audit=a;
        else
            audit.coherentSumError=max(audit.coherentSumError,a.coherentSumError);
            audit.maximumRawBeatHz=max(audit.maximumRawBeatHz,a.maximumRawBeatHz);
        end
    end
    if isRcs
        % fetchNext 按完成顺序返回，逐发诊断按输入慢时间排列。
        meta=vertcat(pulseMeta{:});
        audit.rcsMeta.phiDegPerPulse=vertcat(meta.phiDegPerPulse);
        audit.rcsMeta.rangeMPerPulse=vertcat(meta.rangeMPerPulse);
        audit.rcsMeta.velocityMpsPerPulse=vertcat(meta.velocityMpsPerPulse);
        audit.rcsMeta.loStartSecPerPulse=vertcat(meta.loStartSecPerPulse);
    end
    audit.loStartSecPerPulse=starts+refDelay;
    if analyticLo, audit.referenceQuantizationSec=firstErrorSec; end
    audit.generatedPulseCount=numel(t);return
end
if isfield(cfg,'workerThreadLimit'),maxNumCompThreads(cfg.workerThreadLimit);end
np=numel(t);
verifySceneSum=~isfield(prior,'verifySceneSum')||prior.verifySceneSum;
nModel=2;
if isfield(cfg,'generatePriorWaveform')&&~cfg.generatePriorWaveform,nModel=0;end
H=complex(zeros(np,p.hrrfBins,5));refs=complex(zeros(np,p.hrrfBins,2));
audit=struct('coherentSumError',0,'referenceQuantizationSec',firstErrorSec,'generatedPulseCount',np, ...
    'rfSampleRateHz',cfg.fs,'ifSampleRateHz',cfg.fs_scope,'recordLengthSec',cfg.T, ...
    'motionCompensatedDuringGeneration',false,'maximumRawBeatHz',0, ...
    'hasIsolatedChannels',hasTarget && ~isRcs);
audit.loStartSecPerPulse = starts + refDelay;
beatOptions=struct('Mode','ANALYTIC_IF','RemoveMirrorFrequency',true, ...
    'RemoveSamplingAlias',true,'RemoveTimeOverlapCrosstalk',true,'RemoveDc',true, ...
    'LowpassCenterHz',cfg.fs_scope/4,'LowpassBandwidthHz',cfg.fs_scope/2, ...
    'FilterSuppressionDb',120,'ReturnPerTarget',false);
if isRcs
    cfg.Na=np;
    cfg.kr=(cfg.fH-cfg.fL)/cfg.Tr;
    if ~isfield(cfg,'echoMode'), cfg.echoMode="fastTimeExact"; end
    miniScene=struct('cfg',cfg,'nTargets',1,'fsHighHz',cfg.fs,'fsScopeHz',cfg.fs_scope, ...
        'NHigh',round(cfg.T*cfg.fs),'NScope',round(cfg.T*cfg.fs_scope),'pulseTimeSec',t(:), ...
        'referenceStartTimeSec',prior.loStartSec,'tauTxSec',txDelay,'tauRefSec',refDelay, ...
        'radarState',sensor,'dechirpOptions',beatOptions);
    miniScene.sharedParameters = p;
    miniScene.priors = prior;
    [beatTotal,beatMeta]=rcs_generate_isar_beat(target,miniScene,1,ones(1,np),miniScene.dechirpOptions);
    segment=isarpath_extract_segment(beatTotal,cfg,prior,t(:),p);clear beatTotal
    H(:,:,1)=isarpath_range_profiles(segment,cfg,prior,t(:),p);clear segment
    audit.rfSampleRateHz=beatMeta.rfSampleRateHz;
    audit.rcsMeta=beatMeta;
    audit.maximumRawBeatHz=rcs_maximum_raw_beat_hz(beatMeta,cfg,starts+refDelay, ...
        txDelay,loDurationSec,deltaFHz);
    if nModel>0
        % 空目标入口只合成先验波形，保证 CV/CA 与散射点路径使用同一实现。
        [~,refs]=isarpath_synthesize_profiles([],sensor,cfg,prior,t,p);
    end
    return
end
tf=(0:round(cfg.fs*cfg.T)-1)/cfg.fs;
if hasTarget
    provider=target;provider.groupId=(1:4)';provider.groupKeys=["P1";"P2";"P3";"P4"];provider.groupNames=provider.groupKeys;
    % Auto-gating asks only for centre position. Computing full 3-D attitude
    % for a million empty-tail samples would change cost, not the waveform.
    provider.centerStateFcn=@(value,~,query) struct('position_I',value.payload.motion.positionFcn(query));
end
cached=[];cacheFirstTime=0;
request=struct('pulseTimeSec',0,'fastTimeSec',tf,'f0Hz',cfg.fL,'f1Hz',cfg.fH, ...
    'fLoHz',0,'pulseWidthSec',cfg.Tr,'deltaTauSec',txDelay,'propagationSpeed',cfg.propagationSpeed, ...
    'waveformType','LFM','pathLossMode','none','targetAmplitude',1);
options=struct('Mode','fastTimeExact','ReturnGroups',true,'ReturnPerTarget',false, ...
    'AutoFastTimeGate',true,'FastTimeChunkSize',32768,'ScattererChunkSize',4);
if frozen, options.Mode = 'stopAndGo'; end
beatRequest=struct('fastTimeSec',tf,'referenceStartTimeSec',prior.loStartSec, ...
    'f0Hz',cfg.fL,'f1Hz',cfg.fH,'pulseWidthSec',cfg.Tr,'referenceDelaySec',0,'outputSampleRateHz',cfg.fs_scope);
for j=1:np
    nch=nModel+4*hasTarget+double(hasTarget&&j==1&&verifySceneSum);
    rf=complex(zeros(nch,numel(tf)));first=1;
    if hasTarget
        useCache=~frozen && (~isfield(cfg,'cacheExactGeometry')||cfg.cacheExactGeometry);
        if useCache
            endTimes=t(j)+[0;cfg.T];
            centre=target.payload.motion.positionFcn(endTimes);
            sensorPosition=sensor.position_I;
            if isa(sensorPosition,'function_handle'), sensorPosition=sensorPosition(endTimes); end
            distances=vecnorm(centre-sensorPosition,2,2);
            firstSample=max(0,floor((2*(min(distances)-target.boundingRadiusM)/cfg.propagationSpeed+txDelay)*cfg.fs)-2);
            lastSample=min(numel(tf)-1,ceil((2*(max(distances)+target.boundingRadiusM)/cfg.propagationSpeed+cfg.Tr+txDelay)*cfg.fs)+2);
            cacheTimes=t(j)+tf(firstSample+1:lastSample+1);cacheFirstTime=cacheTimes(1);
            cached=scatterermodel.evaluateTarget(target,sensor,cacheTimes);
            queryFast=tf(firstSample+1:lastSample+1);
            lo=starts(j)+refDelay;
            delay=2*cached.rangeM/cfg.propagationSpeed+txDelay;
            echoTime=queryFast-delay;
            rawFrequency=cfg.kr*(delay-lo)+2*cached.rangeRateMps/cfg.propagationSpeed.*(cfg.fL+cfg.kr*echoTime);
            if partial, rawFrequency=rawFrequency+deltaFHz; end
            active=echoTime>=0&echoTime<cfg.Tr&queryFast>=lo&queryFast<lo+loDurationSec;
            audit.maximumRawBeatHz=max(audit.maximumRawBeatHz,max(abs(rawFrequency(active))));
            provider.evaluateFcn=@cached_state;
        else
            provider.evaluateFcn=target.evaluateFcn;
        end
        request.pulseTimeSec=t(j);
        [echo,generation]=radar.echo_generate_target_lfm(provider,sensor,request,options);
        assert(strcmp(generation.mode,options.Mode));
        for point=1:4,rf(point,:)=echo.groups(point).signal;end
        if j==1&&verifySceneSum,rf(end,:)=echo.total;end
        clear echo
        first=5;
    end
    % Prior RF generation is separate from all compensation. Model time is
    % absolute received time, matching fastTimeExact; no truth acceleration
    % enters the CV reference. The reference has one point at the body origin.
    for model=1:nModel
        acc=0;if model==2,acc=prior.accelerationMps2;end
        dt=t(j)-prior.epochSec+double(~frozen)*tf;
        R=prior.rangeM+prior.velocityMps*dt+.5*acc*dt.^2;
        delay=2*R/cfg.propagationSpeed+txDelay;
        u=tf-delay;
        valid=u>=0 & u<cfg.Tr;
        rf(first+model-1,valid)=exp(1j*2*pi*(cfg.fL*u(valid)+.5*cfg.kr*u(valid).^2));
        vr=double(~frozen)*(prior.velocityMps+acc*dt);
        lo=starts(j)+refDelay;
        f=cfg.kr*(delay-lo)+2*vr/cfg.propagationSpeed.*(cfg.fL+cfg.kr*u);
        if partial, f=f+deltaFHz; end
        overlap=valid & tf>=lo & tf<lo+loDurationSec;
        audit.maximumRawBeatHz=max(audit.maximumRawBeatHz,max(abs(f(overlap))));
    end
    if analyticLo
        % 此处每行是同一发的一个诊断通道，所有行使用同一目标、同一绝对起点。
        mini = struct('cfg',cfg,'nTargets',1,'fsHighHz',cfg.fs,'fsScopeHz',cfg.fs_scope, ...
            'fastTimeSec',tf,'tauRefSec',refDelay,'sharedParameters',p,'dechirpOptions',beatOptions, ...
            'referenceStartTimeSec',prior.loStartSec,'priors',struct('loStartSecPerPulse',repmat(starts(j),nch,1)));
        mini.cfg.Na = nch;
        mini.dechirpOptions.ReturnPerTarget = true;
        beat = isarpath_dechirp(struct('perTarget',struct('total',rf)),mini);
    else
        [beat,bi]=radar.lfm_local_reference_beat({rf},beatRequest,beatOptions);
        audit.referenceQuantizationSec=bi.referenceQuantizationErrorSec;
    end
    clear rf
    % Each diagnostic row is an independent channel with the SAME physical
    % target's LO. It must not be passed as a separate target (1/Ntarget).
    if hasTarget&&j==1&&verifySceneSum
        summed=sum(beat.total(1:4,:),1);direct=beat.total(end,:);
        audit.coherentSumError=norm(summed-direct)/max(norm(direct),eps);
        assert(audit.coherentSumError<1e-11);
    end
    rows=repmat(t(j),nch,1);
    rowPrior=prior;
    if partial, rowPrior.loStartSecPerPulse=repmat(starts(j),nch,1); end
    segment=isarpath_extract_segment(beat.total,cfg,rowPrior,rows,p);clear beat
    profiles=isarpath_range_profiles(segment,cfg,rowPrior,rows,p);clear segment
    if hasTarget
        H(j,:,2:5)=permute(profiles(1:4,:),[3 2 1]);H(j,:,1)=sum(H(j,:,2:5),3);
    end
    if nModel>0,refs(j,:,:)=permute(profiles(first:first+1,:),[3 2 1]);end
end

    function state=cached_state(~,~,query,indices)
        column=round((query(:).'-cacheFirstTime)*cfg.fs)+1;
        assert(all(column>=1&column<=size(cached.rangeM,2)));
        assert(max(abs(cacheFirstTime+(column-1)/cfg.fs-query(:).'))<2e-14);
        state=struct('rangeM',cached.rangeM(indices,column),'alpha',cached.alpha(indices,column), ...
            'position_I',cached.position_I(indices,:,column),'velocity_I',cached.velocity_I(indices,:,column), ...
            'rangeRateMps',cached.rangeRateMps(indices,column),'dopplerHz',cached.dopplerHz(indices,column));
    end
end

function peakHz=rcs_maximum_raw_beat_hz(meta,cfg,loSec,txDelay,loDurationSec,deltaFHz)
%RCS_MAXIMUM_RAW_BEAT_HZ 估算各脉冲中心回波在有效本振交集内的最大绝对拍频。
%
% 功能说明：
%   echo_generate_rcs_lfm 的接收相位取自发射时刻 scale*(t-arrival)。
%   本振和接收瞬时频率之差在交集内为仿射函数，只需检查首末射频样点。
%
% 输入参数：
%   meta, cfg - 逐发 RCS 运动元数据与波形配置。loSec - 量化本振起点 (s)。
%   txDelay, loDurationSec - 发射附加时延与本振脉宽 (s)。
%   deltaFHz - 本振与回波起频差 (Hz)。
%
% 输出参数：
%   peakHz - 所有脉冲中心回波的最大绝对拍频 (Hz)，无交集时为零。
v = meta.velocityMpsPerPulse;
c = cfg.propagationSpeed;
arrivalSec = txDelay + 2 * meta.rangeMPerPulse ./ (c - v);
scale = ones(size(v));
if ~strcmpi(meta.intraPulseModel,'FROZEN')
    scale = (c - v) ./ (c + v);
end
fs = meta.rfSampleRateHz;
first = ceil(max(arrivalSec,loSec) * fs);
recordSamples = round(cfg.T*cfg.fs_scope) * round(fs/cfg.fs_scope);
loEnd = min(ceil(loSec*fs + loDurationSec*fs), recordSamples);
last = min(ceil((arrivalSec + cfg.Tr./scale) * fs), loEnd) - 1;
active = first <= last;
offsetSec = [first(active),last(active)] / fs - arrivalSec(active);
scale = scale(active);
beatAtArrivalHz = cfg.kr * (arrivalSec(active) - loSec(active)) + (1-scale) * cfg.fL;
if deltaFHz ~= 0, beatAtArrivalHz = beatAtArrivalHz + deltaFHz; end
rawHz = beatAtArrivalHz + cfg.kr * (1-scale.^2) .* offsetSec;
peakHz = max([0; abs(rawHz(:))]);
end
