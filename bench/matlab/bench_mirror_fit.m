function fit = bench_mirror_fit(base,obs)
%BENCH_MIRROR_FIT 用基线和四个数字初相测量值估计限幅后的 DAC0 复系数。
%
% 功能说明
%   上侧 RF 由下边带变频产生，数字正相位对 RF 为负相位。功率法无需跨次
%   记录保持绝对相位，但要求两路在同一脉冲内相干且相对响应稳定。
% 输入参数
%   base - 标定批次的编译结果。
%   obs - bench_mirror_measure 的基线、0、90、180、270 度功率测量。
% 输出参数
%   fit - 原始和受限复权重、预测抑制、主峰变化与拟合质量。
m = base.meta;
assert(isequal(obs.labels,["baseline","p000","p090","p180","p270"]), ...
    'mirror:Order','Expected baseline followed by digital phases 0,90,180,270.');
mask = obs.beatMHz>=m.fitBandMHz(1) & obs.beatMHz<=m.fitBandMHz(2);
p = obs.imageV2(mask,:);
b = p(:,1);
assert(all(isfinite(p(:)) & p(:)>=0) && all(b>0) && nnz(mask)>=3,'mirror:Power','Invalid image power.');
% I(phi) = |B + Q exp(-j phi)|^2, cross = conj(B)*Q, Q is the probe response.
cross = (p(:,2)-p(:,4)+1i*(p(:,3)-p(:,5)))/4;
predQ = abs(cross).^2./b;
obsQ = mean(p(:,2:5),2)-b;
pairError = p(:,2)+p(:,4)-p(:,3)-p(:,5);
contrast = norm(cross)/norm(b);
balance = norm(pairError)/(4*max(eps,norm(cross)));
consistency = norm(predQ-obsQ)/max(eps,norm(cross));
main = obs.mainV2(mask,:);
mainDb = 10*log10(main(:,2:5)./main(:,1));
assert(all(isfinite(mainDb(:))) && max(abs(mainDb(:)))<=2,'mirror:Main','Check trigger alignment and gain.');
assert(contrast>.015 && balance<.2 && consistency<.25 && sum(obsQ)>0, ...
    'mirror:Fit','Four-phase data lack modulation or disagree with the coherent power model.');
raw = -m.probeGain*sum(cross)/sum(predQ);
weight = min(abs(raw),m.maxAuxGain)*exp(1i*angle(raw));
plan = bench_mirror_plan(base,weight);
weight = plan.aux.gain*exp(1i*deg2rad(plan.aux.phaseDeg));
pred = b+predQ*abs(weight/m.probeGain)^2+2*real(cross*conj(weight/m.probeGain));
predDb = 10*log10(sum(b)/max(realmin,sum(max(0,pred))));
assert(isfinite(predDb) && predDb>0 && abs(weight)>0,'mirror:Null','No consistent improvement predicted.');
fit = struct('unconstrainedGain',abs(raw),'gain',abs(weight),'phaseDeg',plan.aux.phaseDeg, ...
    'gainLimited',abs(raw)>m.maxAuxGain,'weight',weight,'predictedReductionDb',predDb, ...
    'probeMainMaxDeltaDb',max(abs(mainDb(:))),'contrast',contrast, ...
    'pairImbalance',balance,'modelError',consistency);
end
