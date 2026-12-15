function segmentComp = isarpath_compensate_dispersion(segment, cfg, prior, pulseTimeSec, p)
%ISARPATH_COMPENSATE_DISPERSION 按拍频折叠方向与实际窗首频率补偿脉内色散。
%
% 功能说明：
%   共享主链与流式入口的 G3。公共库的 fL 为标量，异带宽时按脉冲传入。
%
% 输入参数：
%   segment - Na×Nwin complex double，G2 截窗拍频。
%   cfg, prior, p - 标量结构，波形、单目标先验和后处理参数。
%   pulseTimeSec - Na×1 double，各脉冲慢时间 (s)。
%
% 输出参数：
%   segmentComp - Na×Nwin complex double，补偿后的截窗拍频。

segmentComp = segment;
if ~p.dispersionCompensationEnabled, return; end
[~,fWindowHz] = isarpath_partial_window(cfg,prior,pulseTimeSec,p);
if isempty(fWindowHz)
    segmentComp = radar.doppler_dispersion_cmp( ...
        segment, cfg.fs_scope, cfg.fL, cfg.kr, ...
        prior.velocityMps * ones(1, size(segment, 1)), 'freq');
    return
end
velocityMps = prior.velocityMps;
if prior.beatOffsetHz < 0, velocityMps = -velocityMps; end
for k = 1:size(segment,1)
    segmentComp(k,:) = radar.doppler_dispersion_cmp( ...
        segment(k,:),cfg.fs_scope,fWindowHz(k),cfg.kr,velocityMps,'freq');
end
end
