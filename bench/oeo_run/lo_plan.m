function plan = lo_plan(delayUs, candidate, gainState)
%LO_PLAN 在已验证的 B 表描述字上选用独立幅相候选，纯离线。
% 功能说明
%   复用交接包的时序校验。只允许 32 根有限序列，留出组末间隔。
% 输入参数
%   delayUs 为首延时，默认 100 us。candidate 和 gainState 留空时使用原 B 表。
% 输出参数
%   plan 为发射计划，不连接设备。上机前另核对功率、档位和工程版本。
arguments
    delayUs (1,1) double {mustBeFinite,mustBeNonnegative} = 100
    candidate (1,1) string = ""
    gainState (1,1) string = ""
end
assert(abs(delayUs*400-round(delayUs*400))<1e-6 && delayUs<=789)
plan = mirror_beat_plan(Direction="down",DelayUs=delayUs,WidthUs=196.32125, ...
    PeriodUs=1001.04,PulseCount=32);
assert(plan.lastEndUs < 32*1001.04-15 && plan.widthSamples==1256456 && plan.periodWords==400416)
if candidate==""
    return
end
s = load(candidate,'report');
assert(s.report.gainState==gainState && strlength(gainState)>0)
[~,cal,~,sw] = multilfm.compileChassis18(candidate);
assert(isequal(cal,s.report.words) && isequal(sw,plan.calibrationSweep))
assert(all(bitshift(cal,-16)<=bitshift(plan.cal,-16)))
plan.cal = cal;
plan.modelFile = candidate;
end