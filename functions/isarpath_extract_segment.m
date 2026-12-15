function [segment,starts]=isarpath_extract_segment(beat,cfg,prior,pulseTime,p)
%ISARPATH_EXTRACT_SEGMENT 按逐发本振时刻截取窄带拍频。
%
% 功能说明：异带宽按本振起点向上取整，同波形沿用原固定窗或随动窗。
% 输入参数：beat 为 Na×Nbeat 复拍频，cfg、prior、p 为波形、先验和后处理结构，
%           pulseTime 为 Na×1 慢时间 (s)。
% 输出参数：segment 为 Na×Nwin 复截窗矩阵，starts 为 Na×1 一基样点索引。
dt=pulseTime(:)-prior.epochSec;
starts=isarpath_partial_window(cfg,prior,pulseTime,p,size(beat,2));
if isempty(starts)
    starts=round((prior.loStartSec-p.timeMarginSamples/cfg.fs_scope)*cfg.fs_scope)+ones(size(dt));
    if p.timeWindowMode=="MOVING_PULSE"
        starts=round((prior.loStartSec+2*prior.velocityMps*dt/cfg.propagationSpeed- ...
            p.timeMarginSamples/cfg.fs_scope)*cfg.fs_scope)+1;
    end
end
segment=zeros(numel(dt),p.timeWindowSamples,'like',beat);
for j=1:numel(dt)
    source=max(1,starts(j)):min(size(beat,2),starts(j)+p.timeWindowSamples-1);
    segment(j,source-starts(j)+1)=beat(j,source);
end
end
