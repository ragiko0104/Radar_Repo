function test_mirror_offline(folder)
%TEST_MIRROR_OFFLINE 复核已完成的单根 LFM 四相仿真会话。
%
% 功能说明
%   检查共同相位原点、主信号不变性、增益限制、相位符号和失败路径。
% 输入参数
%   folder - exp.ps1 mirror simulate 的输出目录。
% 输出参数
%   无。断言通过后输出 MIRROR_OFFLINE_OK。
folder = string(folder);
old = path;
guard = onCleanup(@() path(old));
addpath(fullfile(fileparts(fileparts(mfilename('fullpath'))),'matlab'));
p = load(fullfile(folder,'probes.mat'));
c = load(fullfile(folder,'correction.mat'));
a = load(fullfile(folder,'baseline_dac.mat'));
b = load(fullfile(folder,'corrected_dac.mat'));
s = jsondecode(fileread(fullfile(folder,'verification.json')));
m = p.base.meta;
assert(m.simulated && s.simulated && p.probes(1).aux.enabled==false);
assert(all(p.probes(1).aux.words==0) && all(p.probes(1).aux.coeff==0));
assert(isequal(size(a.baselineDac),[640000 2]) && isequal(a.baselineDac(:,2),b.correctedDac(:,2)));
assert(isequal(c.corrected.cal,p.base.cal) && isequal(c.corrected.mainWords,p.base.mainWords));
assert(all(isfinite(b.correctedDac),'all') && max(abs(b.correctedDac),[],'all')<=1);
active = false(640000,1);
active(m.gateSamples(1)+1:m.gateSamples(2)) = true;
assert(isequal(a.baselineDac(~active,:),b.correctedDac(~active,:)));
assert(all(a.baselineDac(active,1)==0) && any(b.correctedDac(active,1)~=0));
assert(isequal(p.base.mainWords(1:2,:),uint32([298667 0;640000 298667])));
for j = 2:5
    aux = p.probes(j).aux;
    assert(aux.phaseDeg==(j-2)*90 && aux.enabled && all(aux.words(3:6)==p.base.mainWords(3:6,2)));
    assert(isequal(aux.coeff,p.probes(2).aux.coeff) && all(diff(aux.digitalMHz)>0));
end
test0 = bench_mirror_samples(p.probes(2));
test180 = bench_mirror_samples(p.probes(4));
assert(max(abs(test0(active,1)+test180(active,1)))<1e-6);
assert(s.imageReductionDb>0 && abs(s.imageReductionDb-c.fit.predictedReductionDb)<1);
assert(s.maxMainChangeDb<1 && s.maxRelativePhaseDeg<5 && c.fit.gain<=m.maxAuxGain+eps);
if m.maxAuxGain==1 && m.probeGain==.25 && all(abs(m.gateUs-[46.075 46.425])<1e-6)
    assert(s.imageReductionDb>15 && s.worstOutsideIncreaseDb<1);
end
% Exact sign test with independent phases, without reusing the RF synthesis model.
obs = c.obs;
h = .75*exp(1i*deg2rad(-33));
for deg = [0 26 90 181 270 359]
    aim = .6*exp(1i*deg2rad(deg));
    leak = -h*conj(aim);
    signal = leak+h*m.probeGain*[0 1 -1i -1 1i];
    obs.imageV2 = repmat(abs(signal).^2,numel(obs.beatMHz),1);
    obs.mainV2(:) = 1;
    base = p.base;
    base.meta.maxAuxGain = 1;
    fitted = bench_mirror_fit(base,obs);
    assert(abs(fitted.weight-aim)<6e-5);
end
base.meta.maxAuxGain = .35;
limited = bench_mirror_fit(base,obs);
assert(limited.gainLimited && abs(limited.gain-.35)<2e-5 && limited.gain<=.35+eps);
obs.imageV2(:) = 1;
must_fail(@() bench_mirror_fit(base,obs),'mirror:Fit');
must_fail(@() bench_mirror_plan(base,.8),'mirror:Overdrive');
obs.labels([2 3]) = obs.labels([3 2]);
must_fail(@() bench_mirror_fit(base,obs),'mirror:Order');
doc = jsondecode(fileread(fullfile(folder,'captures.json')));
doc.records(1).label = doc.records(2).label;
file = string(tempname)+".json";
clean = onCleanup(@() delete(file));
writelines(string(jsonencode(doc)),file);
must_fail(@() bench_mirror_measure(base,file,p.labels),'mirror:Labels');
doc.simulated = false;
writelines(string(jsonencode(doc)),file);
must_fail(@() bench_mirror_measure(base,file,p.labels),'mirror:Source');
fprintf('MIRROR_OFFLINE_OK\n');
end

function must_fail(call,id)
%MUST_FAIL 检查无效输入的错误标识。
% 功能说明  输入为函数句柄和预期错误标识。没有异常时断言失败。
try
    call();
catch err
    assert(strcmp(err.identifier,id),'Unexpected failure: %s',err.message);
    return
end
error('mirror:Test','Expected error %s',id);
end
