function result = md_track_extract_tip(options)
%MD_TRACK_EXTRACT_TIP 提取全场锥尖距离门的慢时间峰值与几何真值。
%
% 功能说明：
%   按先验处理中心选门。有隔离通道时审计主峰覆盖与尾点泄漏。
% 输入参数：
%   options - 可选，标量 struct，Cases 为工况表，DurationSec 默认 5 s，FrameIndices 为帧编号。
%             NativeWorkers 默认 1，Verbose 默认 false。
%             TargetPreset 默认 legacy_ZXT4。RcsOverrides、WaveformOverrides 为标量 struct。
%             TargetRange0M、TargetVelocityMps、TargetAccelerationMps2 默认为 10050、3400、100。
%             TipGateSearchBoundsM 为 1×2 相对距离窗 (m)，默认 [-0.70,-0.36]，
%             RCS 默认 [-0.85,-0.36]。
%             SavedDopplerHalfSpanHz 默认 90 Hz。CheckpointLoader(caseRow) 返回 one 或 []；
%             CheckpointSaver(one) 保存新场景；CaseCompletedFcn(one) 接收新算或复用的场景。
% 输出参数：
%   result - 标量 struct，含逐 CPI tracks、audits，逐毫秒 truth (s、m、Hz)，工况 summary、
%            sceneResults、选门策略、波形、identificationCfg 和通道标志 hasIsolatedChannels。

if nargin < 1 || isempty(options), options = struct(); end
validateattributes(options, {'struct'}, {'scalar'});
if isfield(options, 'Cases')
    cases = options.Cases;
else
    fp = [1;1;3;3];
    alpha = [1;3;1;3];
    caseId = "G1_s1_p" + fp + "_a" + alpha;
    cases = table(caseId, ones(4,1), repmat("coneSpin",4,1), ones(4,1), fp, alpha, ...
        zeros(4,1), zeros(4,1), 'VariableNames', {'caseId','family','mode','spinFrequencyHz', ...
        'precessionFrequencyHz','precessionHalfAngleDeg','swingAmplitudeDeg','swingFrequencyHz'});
end
waveform = opt(options,'WaveformOverrides',struct());
validateattributes(waveform, {'struct'}, {'scalar'});
waveform.nativeWorkers = opt(options,'NativeWorkers',opt(waveform,'nativeWorkers',1));
overrides.waveform = waveform;
overrides.target = struct('range0M',opt(options,'TargetRange0M',10050), ...
    'velocityMps',opt(options,'TargetVelocityMps',3400), ...
    'accelerationMps2',opt(options,'TargetAccelerationMps2',100), ...
    'rcsOverrides',opt(options,'RcsOverrides',struct()));
if isfield(options,'TargetPreset'), overrides.target.preset = options.TargetPreset; end
if isempty(cases)
    % An explicitly empty legacy case selection still has a waveform and processing grid.
    scene = md_zt_build_scene("tip_retest", overrides);
else
    assert(istable(cases), 'MD_ZT:Cases', 'Cases 必须为工况表。');
    columns = {'caseId','mode','spinFrequencyHz','precessionFrequencyHz','precessionHalfAngleDeg', ...
        'swingFrequencyHz','swingAmplitudeDeg'};
    scenes = table2struct(renamevars(cases(:,columns), columns, {'tag','mode','fs','fp','alpha','fw','A'}));
    overrides.ca = struct('scenes',scenes);
    scene = md_zt_build_scene("ca_chain", overrides);
end
cfg = scene.waveform;
sensor = scene.sensor;
r0 = scene.cfg.target.range0M;
v0 = scene.cfg.target.velocityMps;
a0 = scene.cfg.target.accelerationMps2;
isRcsPreset = ismember(lower(string(scene.cfg.target.preset)), ["rcs","rcs_cone"]);
defaultBoundsM = [-0.70, -0.36];
if isRcsPreset, defaultBoundsM = [-0.85, -0.36]; end
gateBoundsM = opt(options,'TipGateSearchBoundsM',defaultBoundsM);
validateattributes(gateBoundsM, {'numeric'}, {'real','finite','size',[1 2],'increasing'});
hasIsolatedChannels = ~isRcsPreset;
duration = opt(options,'DurationSec',5);
frames = opt(options,'FrameIndices',1:round(duration/.1));
validateattributes(duration, {'numeric'}, {'scalar','real','finite','positive'});
validateattributes(frames, {'numeric'}, {'vector','integer','positive','finite','nonempty'});
verbose = opt(options,'Verbose',false);
p=isarpath_settings(cfg);p.rangeAlignmentMode="FRACTIONAL";
p.phaseCompensationMode="MODEL_CA";
nf=64*cfg.Na;fd=(-nf/2:nf/2-1)'/(cfg.Ta*nf);
keep=abs(fd)<=opt(options,'SavedDopplerHalfSpanHz',90);
rangeBins = (0:p.hrrfBins-1) - floor(p.hrrfBins/2);
rx = rangeBins*p.rangeBinSpacingM + p.cropCenterOffsetBinsEffective*p.rangeBinSpacingM;
% Search ahead of the PRIOR-PREDICTED processed centre, not coordinate zero:
% the native CV dispersion/crop gauge leaves a velocity-dependent range
% offset even after the CA slow phase correction. Use no tip truth to track.
gateHalfWidthBins=3;gatePolicy="PRIOR_PROCESSING_CENTRE_V2";
loader = opt(options,'CheckpointLoader',[]);
saver = opt(options,'CheckpointSaver',[]);
callback = opt(options,'CaseCompletedFcn',[]);
% 新选项会改变同一 caseId 的回波和选门，检查点必须与本次提取配置匹配。
trackCfg = struct('target',scene.cfg.target,'waveform',cfg,'boundsM',gateBoundsM,'durationSec',duration);
legacyCheckpoint = ~isRcsPreset && ~any(isfield(options, {'TargetPreset','RcsOverrides', ...
    'WaveformOverrides','TargetRange0M','TargetVelocityMps','TargetAccelerationMps2','TipGateSearchBoundsM'}));
for hook = {loader,saver,callback}
    assert(isempty(hook{1}) || isa(hook{1},'function_handle'), 'MD_ZT:Callback', '回调必须为函数句柄。');
end
timer = tic;
tracks = table();
audits = table();
allTruth = table();
sceneResults = cell(height(cases),1);
for ci=1:height(cases)
    q = cases(ci,:);
    one = [];
    if ~isempty(loader) && opt(options,'Resume',true), one = loader(q); end
    if isstruct(one) && isfield(one,'gatePolicy') && one.gatePolicy == gatePolicy && ...
            ((isfield(one,'trackCfg') && isequaln(one.trackCfg,trackCfg) && isequaln(one.scene,q)) || ...
            (~isfield(one,'trackCfg') && legacyCheckpoint))
        assert(isequal(one.frameIndices,frames),'Checkpoint frame indices differ.');
        assert(isequal(one.dopplerHz,fd(keep)),'Checkpoint Doppler coordinates differ.');
        if verbose, fprintf('REUSE %s\n',q.caseId); end
    else
        target = scene.targets(ci);
        powers=zeros(nnz(keep),numel(frames));tipPowers=powers;
        localTracks=table();localAudits=table();
        denseTime=cfg.startTimeSec+(0:.001:duration)';
        truthTarget = target;
        isRcs = isfield(target,'metadata') && isfield(target.metadata,'rcs') && ...
            isfield(target.metadata.rcs,'enabled') && target.metadata.rcs.enabled;
        indices = [];
        noseRadiusM = 0;
        if isRcs
            geometry = target.metadata.rcs.dataset.geometry;
            noseRadiusM = geometry.noseRadiusM;
            truthTarget.payload.positionTemplate_B(1,:) = [0, -(geometry.lengthM-noseRadiusM), 0];
            indices = 1;
        end
        state=scatterermodel.evaluateTarget(truthTarget,sensor,denseTime,indices);
        centreRange=r0+v0*denseTime+0.5*a0*denseTime.^2;
        centreRate=v0+a0*denseTime;
        tipRange=state.rangeM(1,:).'-centreRange-noseRadiusM;
        tipHz=2/cfg.lambda*(state.rangeRateMps(1,:).'-centreRate);
        separation = NaN;
        if ~isRcs, separation=min(abs(state.rangeM(2:4,:)-state.rangeM(1,:)),[],'all'); end
        truthTable=table(repmat(q.caseId,numel(denseTime),1),denseTime, ...
            tipRange,100*(tipRange-mean(tipRange)),tipHz, ...
            'VariableNames',{'caseId','slowTimeSec','tipRelativeCentreRangeM', ...
            'tipRangeDeviationCm','tipPhysicalDopplerHz'});
        for fi=1:numel(frames)
            frame=frames(fi);
            epoch=cfg.startTimeSec+(frame-1)*.1;
            t=epoch+(0:cfg.Na-1)'*cfg.Ta;
            prior=struct('epochSec',epoch,'rangeM',r0+v0*epoch+0.5*a0*epoch^2, ...
                'velocityMps',v0+a0*epoch,'accelerationMps2',a0,'beatOffsetHz',20e6);
            prior.loStartSec=2*prior.rangeM/cfg.propagationSpeed-prior.beatOffsetHz/cfg.kr;
            cfg.T=ceil((prior.loStartSec+cfg.Tr+16e-6)*cfg.fs/32000)*32000/cfg.fs;
            [H,~,audit]=isarpath_synthesize_profiles(target,sensor,cfg,prior,t,p);
            assert(audit.maximumRawBeatHz<cfg.fs_scope/2&&audit.coherentSumError<1e-11);
            [~,shifts]=isarpath_align_profiles(H(:,:,1),p);
            H=isarpath_align_profiles(H,p,shifts);
            ref=isarpath_prior_phase(cfg,prior,t,p,shifts,"MODEL_CA");
            H=H.*ref.phaseCorrection;
            predictedCentre=(p.cropCenterOffsetBinsEffective+ ...
                ref.fixedGateOffsetHz/p.frequencyBinSpacingHz)*p.rangeBinSpacingM;
            candidate=find(rx-predictedCentre>=gateBoundsM(1)&rx-predictedCentre<=gateBoundsM(2));
            assert(~isempty(candidate),'MD_ZT:EmptyTipGate','指定距离窗内没有距离单元。');
            [~,peak]=max(sum(abs(H(:,candidate,1)).^2,1));centreBin=candidate(peak);
            gate=max(1,centreBin-gateHalfWidthBins):min(size(H,2),centreBin+gateHalfWidthBins);
            % Integrate RD power over the small tip range gate, so a
            % sub-bin shift does not switch the phase of an extracted gate.
            spectrum=fftshift(fft(H(:,gate,:),nf,1),1)/cfg.Na;
            fullPower=sum(abs(spectrum(:,:,1)).^2,2);
            powers(:,fi)=fullPower(keep);
            observed=peak_frequency(fullPower,fd);
            receiveMid=mean(t)+2*prior.rangeM/cfg.propagationSpeed+cfg.Tr/2;
            midState=scatterermodel.evaluateTarget(truthTarget,sensor,receiveMid,indices);
            trueHz=2/cfg.lambda*(midState.rangeRateMps(1)-v0-a0*receiveMid);
            isolated = NaN;
            leakageDb = NaN;
            mainPeakInGate = false;
            if ~isfield(audit,'hasIsolatedChannels') || audit.hasIsolatedChannels
                [~,isolatedPeakBin]=max(sum(abs(H(:,:,2)).^2,1));
                mainPeakInGate=any(gate==isolatedPeakBin);
                assert(mainPeakInGate,'Measured tip gate missed the diagnostic tip main peak.');
                tipPower=sum(abs(spectrum(:,:,2)).^2,2);
                tipPowers(:,fi)=tipPower(keep);
                isolated=peak_frequency(tipPower,fd);
                tail=sum(H(:,gate,3:5),3);tip=H(:,gate,2);
                leakageDb=10*log10(sum(abs(tail).^2,'all')/sum(abs(tip).^2,'all'));
            else
                hasIsolatedChannels = false;
            end
            localTracks=[localTracks;table(q.caseId,frame,epoch,receiveMid,observed,isolated,trueHz, ...
                observed-isolated,observed-trueHz,rx(centreBin),leakageDb,max(abs(shifts)), ...
                predictedCentre,rx(centreBin)-predictedCentre,mainPeakInGate, ...
                'VariableNames',{'caseId','frameIndex','epochSec','receiveMidpointSec', ...
                'extractedTipPeakHz','isolatedTipPeakHz','physicalTipMidpointHz', ...
                'tailInducedPeakDifferenceHz','peakMinusPhysicalHz','tipGateCentreM', ...
                'tailLeakageRelativeTipDb','maximumRangeShiftBins', ...
                'priorProcessedCentreM','tipGateRelativePriorCentreM','tipMainPeakInGate'})]; %#ok<AGROW>
            localAudits=[localAudits;table(q.caseId,frame,audit.maximumRawBeatHz,audit.coherentSumError, ...
                'VariableNames',{'caseId','frameIndex','maximumRawBeatHz','coherentSumError'})]; %#ok<AGROW>
            if verbose
                fprintf('%s | %d/%d | tip %.3f Hz | physical %.3f Hz | tail %.1f dB | %.1f s\n', ...
                    q.caseId,fi,numel(frames),observed,trueHz,leakageDb,toc(timer));
            end
        end
        one=struct('scene',q,'frameIndices',frames,'dopplerHz',fd(keep), ...
            'tipGatePower',powers,'isolatedTipGatePower',tipPowers, ...
            'tracks',localTracks,'audits',localAudits,'truth',truthTable, ...
            'minimumTipTailRangeSeparationM',separation, ...
            'gateHalfWidthM',gateHalfWidthBins*p.rangeBinSpacingM, ...
            'rawEchoSaved',false,'hrrpSaved',false,'slowTimeMeanRemoved',false, ...
            'typicalPointCompensationEnabled',false,'rangeGateSelectedFromFullScene',true, ...
            'gatePolicy',gatePolicy);
        if ~legacyCheckpoint, one.trackCfg = trackCfg; end
        if ~isempty(saver), saver(one); end
    end
    sceneResults{ci} = one;
    tracks = [tracks; one.tracks]; %#ok<AGROW>
    audits = [audits; one.audits]; %#ok<AGROW>
    allTruth = [allTruth; one.truth]; %#ok<AGROW>
    if ~isempty(callback),callback(one);end
end
summary=table();
for ci=1:height(cases)
    one=sceneResults{ci};q=one.scene;X=one.tracks;
    row=q;row.minimumTipTailRangeSeparationM=one.minimumTipTailRangeSeparationM;
    row.maximumTipPhysicalDopplerHz=max(abs(one.truth.tipPhysicalDopplerHz));
    row.tipRangeHalfSpanCm=.5*(max(one.truth.tipRangeDeviationCm)-min(one.truth.tipRangeDeviationCm));
    row.maximumTailLeakageDb=max(X.tailLeakageRelativeTipDb);
    row.maximumTailInducedPeakDifferenceHz=max(abs(X.tailInducedPeakDifferenceHz));
    row.medianPeakMinusPhysicalHz=median(X.peakMinusPhysicalHz);
    row.maximumAbsExtractedPeakHz=max(abs(X.extractedTipPeakHz));
    summary=[summary;row]; %#ok<AGROW>
end
result = struct('task',"tip_tracks",'configuration',cfg,'processing',p,'cases',cases, ...
    'identificationCfg',scene.cfg.identification,'hasIsolatedChannels',hasIsolatedChannels, ...
    'sceneResults',{sceneResults},'summary',summary,'tracks',tracks,'audits',audits, ...
    'truth',allTruth,'rangeGatePolicy',gatePolicy,'displayNormalizedPerCpi',true, ...
    'typicalPointCompensationEnabled',false,'slowTimeMeanRemoved',false,'durationSec',duration);
end

function hz = peak_frequency(power, f)
[~, i] = max(power);
offset = 0;
if i > 1 && i < numel(power)
    y = log(max(power(i + (-1:1)), realmin));
    if y(1) - 2*y(2) + y(3) < 0
        % Reverse both axes so Peak_fit sums the curvature in the legacy order.
        offset = signal.Peak_fit([1 0 -1], y(3:-1:1));
    end
end
hz = f(i) + offset * (f(2) - f(1));
end

function v = opt(s, name, fallback)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = fallback;
end
end
