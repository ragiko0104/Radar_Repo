function [unwrapped, cyclicInfo] = md_zt_unwrap_cyclic_frames(rvFrames, options)
%MD_ZT_UNWRAP_CYCLIC_FRAMES 从采集顺序的 RV 观测恢复循环播放的物理历元。
%
% 功能说明：
%   仅用距速判断回卷。回卷后的第一条 count 仍有效，对应的 HRRP 及跨界空帧标错配。
%   两端不足一周期时按物理历元拼接，重叠历元只取一帧。多周期默认择优，
%   merge_cycles 则在每个历元优先选可成像、RV 有效且较新的帧。
%
% 输入参数：
%   rvFrames - M×1 或 1×M struct，含 frameId、等长向量 rangesM (m)、
%     velsMps (m/s)，可附 cpi、hasCompleteCpi（默认有 CPI 即完整）、
%     loError（默认 false）。成对的 NaN 视为目标漏检，空观测不参加 RV 拟合。
%   options - 标量 struct，必填正数 epochStepSec (s)。可选 strategy
%     (默认 'best_cycle')、expectedCycleLength (默认 [])、associationGateM
%     (默认 500 m，单步前向预测残差的上限)。
%
% 输出参数：
%   unwrapped - 标量 struct，frameIndices、rvIndices、isarIndices 为物理顺序的
%     一基采集下标列向量，firstIdx、lastIdx 为首末下标。wrapMismatched 为
%     M×1 logical 采集掩码。rvEpochsSec、isarEpochsSec 为相对周期起点的秒数。
%   cyclicInfo - 标量 struct，记录边界、周期长度、入选帧号和可用 CPI、
%     全部回卷错配帧及两套相对历元 (s)。合并策略的 selectedCycleIndex 为 []。

if nargin < 2 || isempty(options), options = struct(); end
validateattributes(options,{'struct'},{'scalar'});
assert(isfield(options,'epochStepSec'),'MD_ZT:CyclicStep','需要指定 epochStepSec。');
dt = options.epochStepSec;
validateattributes(dt,{'numeric'},{'scalar','real','positive','finite'},mfilename,'epochStepSec');
dt = double(dt);
strategy = field_value(options,'strategy',"best_cycle");
mustBeTextScalar(strategy);
strategy = lower(string(strategy));
assert(ismember(strategy,["best_cycle","merge_cycles"]),'MD_ZT:CyclicStrategy','无效的循环策略。');
expected = field_value(options,'expectedCycleLength',[]);
if ~isempty(expected)
    validateattributes(expected,{'numeric'},{'scalar','integer','positive','finite'});
    expected = double(expected);
end
gate = field_value(options,'associationGateM',500);
validateattributes(gate,{'numeric'},{'scalar','real','nonnegative','finite'});
validateattributes(rvFrames,{'struct'},{'vector','nonempty'});
assert(all(isfield(rvFrames,{'frameId','rangesM','velsMps'})), ...
    'MD_ZT:CyclicFrames','RV 帧需要 frameId、rangesM、velsMps。');
n = numel(rvFrames);
ids = zeros(n,1);
cpis = nan(n,1);
complete = false(n,1);
observations = cell(n,1);
for k = 1:n
    f = rvFrames(k);
    validateattributes(f.frameId,{'numeric'},{'scalar','nonnegative','integer','finite'});
    ids(k) = f.frameId;
    if ~isempty(f.rangesM) || ~isempty(f.velsMps)
        validateattributes(f.rangesM,{'numeric'},{'vector','real'});
        validateattributes(f.velsMps,{'numeric'},{'vector','real','numel',numel(f.rangesM)});
        pairs = [double(f.rangesM(:)),double(f.velsMps(:))];
        pairs(all(isnan(pairs),2),:) = [];
        assert(all(isfinite(pairs),'all') && all(pairs(:,1)>=0), ...
            'MD_ZT:CyclicFrames','第 %d 帧含无效距速观测。',k);
        observations{k} = sortrows(pairs,1);
    end
    cpi = field_value(f,'cpi',NaN);
    validateattributes(cpi,{'numeric'},{'scalar','real'});
    if ~isnan(cpi)
        validateattributes(cpi,{'numeric'},{'nonnegative','integer','finite'});
        cpis(k) = cpi;
    end
    hasCpi = field_value(f,'hasCompleteCpi',isfinite(cpis(k)));
    loError = field_value(f,'loError',false);
    validateattributes(hasCpi,{'numeric','logical'},{'scalar','binary'});
    validateattributes(loError,{'numeric','logical'},{'scalar','binary'});
    complete(k) = isfinite(cpis(k)) && hasCpi && ~loError;
end

valid = ~cellfun(@isempty,observations);
seen = find(valid);
assert(~isempty(seen),'MD_ZT:CyclicFrames','没有有效 RV 观测。');
% 最后一对只用于检查采集尾、头的接缝，不把它当作已观测到的回卷。
next = circshift(seen,-1);
motion = zeros(numel(seen),5);
for k = 1:numel(seen)
    motion(k,:) = pair_motion(observations{seen(k)},observations{next(k)},dt,double(gate));
end
dv = motion(:,3);
steps = motion(:,4);
trend = median(dv(1:end-1));
% 正负速度混合时，中位位移与中位速度可能来自不同目标。仅全体近静止才看速度重置。
reverse = motion(:,5)>0.5;
nearZero = motion(:,2)==0 | motion(:,1)<1/32;  % 全部静止或预测位移均低于板端 Q5 的一格
velocityReset = dv*trend<0 & abs(dv)>1.5*abs(trend);
reverse(nearZero) = reverse(nearZero) | velocityReset(nearZero);
if abs(trend)>1e-9
    steps(~isfinite(steps)) = dv(~isfinite(steps))/trend;
end
% 匀加速过零可能使位移与起始速度反向，但梯形积分仍对应正向的一步。
reverse(abs(steps-1)<0.25) = false;
crossing = find(reverse(1:end-1));
wraps = seen(crossing);
following = seen(crossing+1);
mismatch = false(n,1);
for j = 1:numel(wraps)
    % 空观测位于哪一侧无法确定，以前一有效帧为锚，直到下一有效帧均不成像。
    mismatch(wraps(j)+1:following(j)) = true;
end
usable = complete & ~mismatch;

% 整帧丢失时保留物理时间空洞。已有空记录占据的步数不重复计算。
ticks = (0:n-1).';
if numel(seen)>=2
    gap = steps(1:end-1);
    extra = zeros(n,1);
    elapsed = diff(seen);
    missing = isfinite(gap) & gap>elapsed+0.5 & abs(gap-round(gap))<0.25 & ~reverse(1:end-1);
    extra(next(missing)) = round(gap(missing))-elapsed(missing);
    ticks = ticks+cumsum(extra);
end
starts = [1;following];
stops = [wraps;n];
spans = ticks(stops)-ticks(starts)+1;
seam = steps(end) - (seen(1)-1) - (n-seen(end));
[period,offsets] = cycle_offsets(spans,steps(crossing),following-wraps,seam,expected);

% 只有两端片段覆盖整个周期才进入整周期比较。内部周期由两次回卷界定。
phase = nan(n,1);
for j = 1:numel(starts)
    if spans(j)>period, continue; end  % 异常长段无法放入一个周期
    idx = starts(j):stops(j);
    phase(idx) = ticks(idx)-ticks(starts(j))+offsets(j);
end
candidates = find(spans==period);
if numel(wraps)>1
    inner = (2:numel(wraps)).';
    candidates = union(candidates,inner(spans(inner)<=period));
end
if isempty(candidates) || strategy=="merge_cycles"
    % 同一物理历元只保留一份，避免重复的慢时间进入拟合和识别。
    pool = find(phase>=0 & phase<period);
    [~,order] = sortrows([phase(pool),usable(pool),valid(pool),pool],[1 -2 -3 -4]);
    pool = pool(order);
    chosen = pool([true;diff(phase(pool))~=0]);
    selected = 1;
    if strategy=="merge_cycles", selected = []; end
else
    scores = zeros(numel(candidates),4);
    for j = 1:numel(candidates)
        c = candidates(j);
        idx = starts(c):stops(c);
        scores(j,:) = [nnz(usable(idx)),nnz(valid(idx)),spans(c)==period,j];
    end
    sorted = sortrows(scores,[-1 -2 -3 -4]);
    selected = sorted(1,4);
    c = candidates(selected);
    chosen = (starts(c):stops(c)).';
end
numCycles = numel(candidates);
if numel(wraps)<=1 && numCycles<2
    numCycles = double(numel(chosen)==period);
end
rvIdx = chosen(valid(chosen));
isarIdx = chosen(usable(chosen));
unwrapped = struct('firstIdx',chosen(1),'lastIdx',chosen(end),'frameIndices',chosen, ...
    'rvIndices',rvIdx,'isarIndices',isarIdx,'wrapMismatched',mismatch, ...
    'rvEpochsSec',phase(rvIdx)*dt,'isarEpochsSec',phase(isarIdx)*dt);
cyclicInfo = struct('detected',~isempty(wraps),'isCyclicShifted',offsets(1)>0, ...
    'strategy',strategy,'numWraps',numel(wraps),'wrapAfterIndices',wraps, ...
    'cycleLength',period,'numCompleteCycles',numCycles,'selectedCycleIndex',selected, ...
    'firstFrameId',ids(chosen(1)),'lastFrameId',ids(chosen(end)), ...
    'selectedFrameIds',ids(chosen),'selectedCpis',cpis(isarIdx), ...
    'excludedWrapFrameIds',ids(mismatch),'excludedWrapCpis',cpis(mismatch & isfinite(cpis)), ...
    'rvEpochsSec',unwrapped.rvEpochsSec,'isarEpochsSec',unwrapped.isarEpochsSec);
end

function [period,offsets] = cycle_offsets(spans,back,elapsed,seam,expected)
%CYCLE_OFFSETS 根据回卷前后的有效观测恢复各段首帧相位。
% 功能说明：相邻段起点之差等于前段跨度减一再加回跳步数，完整段提供零相位锚点。
% 输入参数：spans 为分段跨度列向量，back、elapsed 为跨界有符号步数及采集间隔，
%   seam 为末至首步数，expected 为预期周期或 []，单位均为历元。
% 输出参数：period 为周期长度，offsets 为各段起点在周期内的零基相位列向量。
reliable = isfinite(back) & back<0 & abs(back-round(back))<=0.35;
if ~isempty(expected) && all(spans<=expected)
    period = expected;
elseif isempty(back)
    period = spans(1);
elseif numel(back)>1
    % 内部跨度的众数平局时取大值。跨回卷至少经过 elapsed 步，可补足边界缺帧。
    [~,~,modes] = mode(spans(2:end-1));
    period = max(modes{1});
    if any(reliable)
        [~,~,bounds] = mode(elapsed(reliable)-round(back(reliable)));
        period = max(period,max(bounds{1}));
    end
else
    % 只有一次回卷，由采集首尾的接缝检查重复历元，接缝不可靠时采用反跳跨度。
    total = sum(spans)+elapsed-1;
    if isfinite(seam) && abs(seam-round(seam))<=0.35
        period = total-1+round(seam);
    elseif reliable
        period = elapsed-round(back);
    else
        period = total;
    end
    period = max(period,max(spans));
end
offsets = 0;
if isempty(back), return; end
% 回跳不可辨时假设首段结束于周期末，后续段从零开始。
latest = max(0,period-spans);
delta = zeros(size(back));
delta(1) = -latest(1);
previousSpans = spans(1:end-1);
delta(reliable) = previousSpans(reliable)-1+round(back(reliable));
% 起点不能早于 E0 或晚于 K-spans。双向传播约束，整段自动锚定到 E0，
% 单次回跳估计的误差不会累积到下一完整段，也不会改变已确定的周期。
offsets = latest;
for j = 1:numel(back)
    offsets(j+1) = min(offsets(j+1),max(0,offsets(j)+delta(j)));
end
for j = numel(back):-1:1
    offsets(j) = min(offsets(j),max(0,offsets(j+1)-delta(j)));
end
end

function stats = pair_motion(a,b,dt,gate)
%PAIR_MOTION 计算两帧公共目标的中位距速变化与有符号历元差。
% 功能说明：优先匹配单步预测位置，命中稀少时检查回卷或缺帧的共同步数。
% 输入参数：a、b 为 N×2 和 P×2 距速矩阵 (m、m/s)，dt 为秒，gate 为米。
% 输出参数：stats 为 [最大预测位移幅度 非零预测数 速度差 步数 反向比例]。
% 等数也可能漏检不同目标。单步容差与主流程的 1/4 步一致，低速时保留一格 Q5。
pred = a(:,2)*dt;
d = abs(a(:,1)+pred-b(:,1).');
forwardGate = min(gate,max(1/32,0.25*abs(pred)));
cost = d/max(1,gate);
cost(d>forwardGate) = Inf;
unmatched = min(size(d))+1;
pairs = matchpairs(cost,unmatched);

% 零速目标不能单独证明正向连续。稀疏命中仅在其他步数获得一一配对的多数支持时让位。
movingRows = abs(pred)>=1/32;
capacity = min(nnz(movingRows),size(b,1));
if capacity>1 && 2*nnz(movingRows(pairs(:,1)))<=capacity
    % 梯形积分给出每个候选对的有符号步数。先找共同跳变，再消除重复行列的票。
    stepM = 0.5*(a(:,2)+b(:,2).')*dt;
    stepM(~movingRows | abs(stepM)<1/32) = NaN;
    candidateSteps = (b(:,1).'-a(:,1))./stepM;
    nearInteger = abs(candidateSteps-round(candidateSteps))<0.25;
    [jump,support] = mode(round(candidateSteps(nearInteger)));
    if support>capacity/2 && jump~=1
        cost = abs(candidateSteps-jump);
        cost(~nearInteger | cost>=0.25) = Inf;
        jumpPairs = matchpairs(cost,unmatched);
        if size(jumpPairs,1)>capacity/2, pairs = jumpPairs; end
    end
end
if isempty(pairs) || (capacity>0 && ~any(movingRows(pairs(:,1))))
    % 无运动配对时允许超出前向门，覆盖单目标、速度过零和非整数跳变。
    pairs = matchpairs(d/max(1,max(d(:))),unmatched);
end
a = a(pairs(:,1),:);
b = b(pairs(:,2),:);
dr = b(:,1)-a(:,1);
pred = pred(pairs(:,1));
meanStep = 0.5*(a(:,2)+b(:,2))*dt;
moving = abs(meanStep)>1e-6;
step = NaN;
if any(moving), step = median(dr(moving)./meanStep(moving)); end
reverse = dr.*pred<0 & abs(dr)>1.5*abs(pred);
count = nnz(pred~=0);
vote = nnz(reverse)/max(1,count);
stats = [max(abs(pred)),count,median(b(:,2)-a(:,2)),step,vote];
end

function value = field_value(s,name,fallback)
%FIELD_VALUE 读取非空结构字段。
% 功能说明：缺失或空字段回退到默认值。
% 输入参数：s 为标量结构，name 为字段名，fallback 为默认值。
% 输出参数：value 为字段值或默认值。
value = fallback;
if isfield(s,name) && ~isempty(s.(name)), value = s.(name); end
end
