function [unwrapped, cyclicInfo] = md_zt_unwrap_cyclic_frames(rvFrames, options)
%MD_ZT_UNWRAP_CYCLIC_FRAMES 从采集顺序的 RV 观测恢复循环播放的物理历元。
%
% 功能说明：
%   仅用距速判断回卷。回卷后的第一条 count 仍有效，只有对应的 HRRP 错配。
%   两端不足一周期时按物理历元拼接，重叠历元只取一帧。多周期默认择优，
%   merge_cycles 则在每个历元优先选可成像、RV 有效且较新的帧。
%
% 输入参数：
%   rvFrames - M×1 或 1×M struct，含 frameId、等长向量 rangesM (m)、
%     velsMps (m/s)，可附 cpi、hasCompleteCpi（默认有 CPI 即完整）、
%     loError（默认 false）。成对的 NaN 视为目标漏检，空观测不参加 RV 拟合。
%   options - 标量 struct，必填正数 epochStepSec (s)。可选 strategy
%     (默认 'best_cycle')、expectedCycleLength (默认 [])、associationGateM
%     (默认 500 m，供漏检时配对)。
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
dr = motion(:,1);
pred = motion(:,2);
dv = motion(:,3);
steps = motion(:,4);
trend = median(dv(1:end-1));
nearZero = abs(pred)<1/32;  % 低于板端距离 Q5 的一格
reverse = dr.*pred<0 & abs(dr)>1.5*abs(pred);
% 正负目标抵消时用逐目标的方向投票。过零或接近静止时另查速度趋势。
velocityReset = dv*trend<0 & abs(dv)>1.5*abs(trend);
reverse(nearZero) = motion(nearZero,5)>0.5 | velocityReset(nearZero);
if abs(trend)>1e-9
    steps(~isfinite(steps)) = dv(~isfinite(steps))/trend;
end
% 匀加速过零可能使位移与起始速度反向，但梯形积分仍对应正向的一步。
reverse(abs(steps-1)<0.25) = false;
wraps = next(reverse(1:end-1))-1;
mismatch = false(n,1);
mismatch(wraps+1) = true;
usable = complete & ~mismatch;

% 整帧丢失时保留物理时间空洞。已有空记录占据的步数不重复计算。
ticks = (0:n-1).';
if ~isempty(wraps)
    gap = steps(1:end-1);
    extra = zeros(n,1);
    elapsed = diff(seen);
    missing = isfinite(gap) & gap>elapsed+0.5 & abs(gap-round(gap))<0.25 & ~reverse(1:end-1);
    extra(next(missing)) = round(gap(missing))-elapsed(missing);
    ticks = ticks+cumsum(extra);
end
starts = [1;wraps+1];
stops = [wraps;n];
spans = ticks(stops)-ticks(starts)+1;
if isempty(wraps)
    period = n;
elseif isscalar(wraps)
    % E(M) -> E(1) 为 +1 表示正好衔接，非正数表示有重复历元。
    seam = steps(end);
    if ~isfinite(seam) || abs(seam-round(seam))>0.35
        period = expected;
        if isempty(period)
            % 接缝观测不足时用末帧至首帧的反向跨度交叉检查。
            back = steps(next==wraps+1);
            period = sum(spans);
            if isfinite(back) && abs(back-round(back))<=0.35 && 1-round(back)>=max(spans)
                period = 1-round(back);
            end
        end
    else
        period = max(max(spans),sum(spans)-1+round(seam));
    end
else
    period = mode(spans(2:end-1));
end
if isempty(expected), expected = period; end

% 只有两端片段覆盖整个周期才进入整周期比较。内部周期由两次回卷界定。
segment = 1+cumsum(mismatch);
phase = ticks-ticks(starts(segment));
phase(1:stops(1)) = phase(1:stops(1))+period-spans(1);
candidates = find(spans==period);
if numel(wraps)>1
    candidates = union(candidates,(2:numel(wraps)).');
end
if isempty(candidates) || strategy=="merge_cycles"
    % 同一物理历元只保留一份，避免重复的慢时间进入拟合和识别。
    pool = find(phase>=0 & phase<period);
    [~,order] = sortrows([phase(pool),usable(pool),valid(pool),pool],[1 -2 -3 -4]);
    pool = pool(order);
    chosen = pool([true;diff(phase(pool))~=0]);
    numCycles = max(1,numel(candidates));
    selected = 1;
    if strategy=="merge_cycles", selected = []; end
else
    scores = zeros(numel(candidates),4);
    for j = 1:numel(candidates)
        c = candidates(j);
        idx = starts(c):stops(c);
        scores(j,:) = [nnz(usable(idx)),nnz(valid(idx)),spans(c)==expected,j];
    end
    sorted = sortrows(scores,[-1 -2 -3 -4]);
    selected = sorted(1,4);
    c = candidates(selected);
    chosen = (starts(c):stops(c)).';
    period = spans(c);
    numCycles = numel(candidates);
end
rvIdx = chosen(valid(chosen));
isarIdx = chosen(usable(chosen));
unwrapped = struct('firstIdx',chosen(1),'lastIdx',chosen(end),'frameIndices',chosen, ...
    'rvIndices',rvIdx,'isarIndices',isarIdx,'wrapMismatched',mismatch, ...
    'rvEpochsSec',phase(rvIdx)*dt,'isarEpochsSec',phase(isarIdx)*dt);
cyclicInfo = struct('detected',~isempty(wraps),'isCyclicShifted',spans(1)<period, ...
    'strategy',strategy,'numWraps',numel(wraps),'wrapAfterIndices',wraps, ...
    'cycleLength',period,'numCompleteCycles',numCycles,'selectedCycleIndex',selected, ...
    'firstFrameId',ids(chosen(1)),'lastFrameId',ids(chosen(end)), ...
    'selectedFrameIds',ids(chosen),'selectedCpis',cpis(isarIdx), ...
    'excludedWrapFrameIds',ids(mismatch),'excludedWrapCpis',cpis(mismatch & isfinite(cpis)), ...
    'rvEpochsSec',unwrapped.rvEpochsSec,'isarEpochsSec',unwrapped.isarEpochsSec);
end

function stats = pair_motion(a,b,dt,gate)
%PAIR_MOTION 计算两帧公共目标的中位距速变化与有符号历元差。
% 功能说明：等数时按距离排序配对，漏检时优先匹配距离门内的预测位置。
% 输入参数：a、b 为 N×2 和 P×2 距速矩阵 (m、m/s)，dt 为秒，gate 为米。
% 输出参数：stats 为 [位移 预测位移 速度差 步数 反向比例]。
if size(a,1)~=size(b,1)
    d = abs(a(:,1)+a(:,2)*dt-b(:,1).');
    cost = d/max(1,gate);
    cost(d>gate) = Inf;
    pairs = matchpairs(cost,min(size(d))+1);
    if isempty(pairs)
        % 回卷位移可以远大于关联门。
        pairs = matchpairs(d/max(1,max(d(:))),min(size(d))+1);
    end
    a = a(pairs(:,1),:);
    b = b(pairs(:,2),:);
end
dr = b(:,1)-a(:,1);
pred = a(:,2)*dt;
meanStep = 0.5*(a(:,2)+b(:,2))*dt;
moving = abs(meanStep)>1e-6;
step = NaN;
if any(moving), step = median(dr(moving)./meanStep(moving)); end
reverse = dr.*pred<0 & abs(dr)>1.5*abs(pred);
vote = nnz(reverse)/max(1,nnz(pred~=0));
stats = [median(dr),median(pred),median(b(:,2)-a(:,2)),step,vote];
end

function value = field_value(s,name,fallback)
%FIELD_VALUE 读取非空结构字段。
% 功能说明：缺失或空字段回退到默认值。
% 输入参数：s 为标量结构，name 为字段名，fallback 为默认值。
% 输出参数：value 为字段值或默认值。
value = fallback;
if isfield(s,name) && ~isempty(s.(name)), value = s.(name); end
end
