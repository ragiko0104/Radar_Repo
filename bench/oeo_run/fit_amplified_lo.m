function report = fit_amplified_lo(rfMat, target, gainState)
%FIT_AMPLIFIED_LO 从放大后十根实测下扫生成独立的增量幅相补偿候选。
% 功能说明
%   相位保留整体时移，幅度仅衰减。过渡带回到 B 表，不上传、不修改原件。
% 输入参数
%   rfMat 为 rf_batch.py 的 lo 基准文件，target 为新 MAT 路径。
%   gainState 为固定放大器档位与测量参考面的文字记录。
% 输出参数
%   report 包含与原 B 表逐字比较的结果，候选需要上机复测。
arguments
    rfMat (1,1) string
    target (1,1) string
    gainState (1,1) string
end
assert(strlength(strtrim(gainState))>0 && ~isfile(target) && endsWith(target,".mat"))
base = mirror_beat_plan(DelayUs=100,WidthUs=196.32125,PeriodUs=1001.04,PulseCount=32);
model = load(base.modelFile,'calibration');
calibration = model.calibration;
s = load(rfMat);
assert(string(s.source)=="lo" && size(s.pulseV,1)==10 && numel(unique(string(s.sourceFiles)))==5)
assert(numel(s.slopeFit)==5 && all(abs(s.slopeFit(:)-30.5621768)<0.005) && abs(s.T18-100)<2)
f = s.freqGHz(:);
levels = s.levelDb(:);
ph = s.phaseRad(:);
assert(all(diff(f)<0) && all(isfinite([f levels ph]),'all'))
bounds = [14.85 17.95;12.05 14.75];
core = (f>=14.85 & f<=17.95) | (f>=12.05 & f<=14.75);
assert(prctile(s.coherence(core),5)>.90,'LO:Repeat','复测形状不稳定，先查参考、触发和增益。')
assert(prctile(abs(ph(core)),99)<pi/2,'LO:Phase','相位残差过大，先排查相位解缠和扫频斜率。')
u = s.pulseV(1:2:end,core);
v = s.pulseV(2:2:end,core);
corr = sum(conj(u).*v,2)./sqrt(sum(abs(u).^2,2).*sum(abs(v).^2,2));
assert(all(abs(corr)>.95),'LO:Pair','脉冲对相关性低，暂不更新。')
levelGoal = prctile(levels(core),3);
delta = cell(2,1);
for j=1:2
    lo = bounds(j,1);
    hi = bounds(j,2);
    ii = find(f>=lo & f<=hi);
    ii = flip(ii);
    x = f(ii);
    grid = calibration.frequencyHz{j}(:)/1e9;
    dist = max([lo-grid grid-hi zeros(size(grid))],[],2);
    taper = (1+cos(pi*min(1,dist/.02)))/2;
    gridClip = max(x(1),min(x(end),grid));
    % 约 15 MHz 宽平滑窗，抑制逐点噪声。相位已扣除公共线性项。
    db = interp1(x,smoothdata(levels(ii),'gaussian',11),gridClip);
    rad = interp1(x,smoothdata(ph(ii),'gaussian',11),gridClip);
    cut = taper.*min(8,max(0,db-levelGoal));
    phase = taper.*rad;
    old = calibration.H{j};
    updated = old(:).*10.^(cut/20).*exp(1i*phase);
    assert(all(isfinite(updated)) && all(abs(updated)>=abs(old(:))-1e-12))
    assert(isequal(old(taper==0),updated(taper==0)))
    calibration.H{j} = reshape(updated,size(old));
    delta{j} = [grid cut phase];
end
report = struct('state',"candidate_unverified",'baseline',base.modelFile,'source',rfMat, ...
    'gainState',gainState,'freqCutPhase',{delta},'referenceK',s.referenceK,'pairCorr',corr, ...
    'measuredRFVerified',false,'sourceNotes',"Parent calibration diagnostics refer to B. Verify candidate with a new ten-pulse capture.");
draft = string(tempname)+".mat";
cleanup = onCleanup(@()remove_draft(draft));
save(draft,'calibration','report','-v7')
[~,new] = multilfm.compileChassis18(draft);
old = base.cal;
assert(numel(new)==8192 && all(bitshift(new,-16)<=bitshift(old,-16)), ...
    'LO:Boost','LUT 归一化造成局部增益，候选已拒绝。')
report.ampChanges = nnz(bitshift(new,-16)~=bitshift(old,-16));
report.phaseChanges = nnz(bitand(new,65535)~=bitand(old,65535));
report.words = new;
assert(~isfile(target))
save(target,'calibration','report','-v7')
end

function remove_draft(path)
if isfile(path)
    delete(path)
end
end

