function test_lo_offline(folder)
%TEST_LO_OFFLINE 以已知合成残差检查 B 表、校相方向、延时以及档位保护。
% 功能说明
%   独立临时目录中运行。不接设备，不保存可误发的测试候选。
% 输入参数
%   folder 为新的测试目录。
% 输出参数
%   无。断言失败即停。
arguments
    folder (1,1) string
end
assert(~isfolder(folder))
mkdir(folder)
file = fullfile(folder,"input_mock.mat");
target = fullfile(folder,"mock_only.mat");
source = 'lo';
freqGHz = linspace(17.999,12.001,3926).';
levelDb = 1.8*sin(1.4*freqGHz);
phaseRad = .12*cos(4*freqGHz);
coherence = ones(size(freqGHz));
referenceK = 30.5621768;
slopeFit = referenceK*ones(5,1);
T18 = 100.146;
sourceFiles = "mock"+(1:5)';
pulseV = repmat((10.^(levelDb/20).*exp(1i*phaseRad)).',10,1);
save(file,'freqGHz','levelDb','phaseRad','coherence','source','slopeFit', ...
    'referenceK','T18','pulseV','sourceFiles')
b = lo_plan();
report = fit_amplified_lo(file,target,"offline");
assert(report.ampChanges>100 && report.phaseChanges>100)
c = lo_plan(100,target,"offline");
t = lo_plan(552.9475,target,"offline");
assert(isequal(t.cal,c.cal) && isequal(c.dacWords,b.dacWords))
assert(t.delayWords==221179 && b.delayWords==40000)
rejected=false;
try
    lo_plan(100,target,"changed");
catch
    rejected=true;
end
assert(rejected)
% 码字量化后的 RF 相位变化应抵消已知相位残差。
for j=1:2
    fc = (b.calibrationSweep.originHz(j)+b.calibrationSweep.orientation(j)* ...
        ((0:4095)'+0.5)*6.4e9/8192)/1e9;
    table = report.freqCutPhase{j};
    use = fc>min(table(:,1)) & fc<max(table(:,1));
    ix = (j-1)*4096+find(use);
    code = double(bitand(t.cal(ix),65535))-double(bitand(b.cal(ix),65535));
    angleError = angle(exp(1i*(b.calibrationSweep.orientation(j)*code(:)*2*pi/65536 ...
        +interp1(table(:,1),table(:,3),fc(use)))));
    assert(max(abs(angleError))<.001)
end
delete(target)
fprintf('Offline LO OK. Amplitude changes %d, phase changes %d.\n',report.ampChanges,report.phaseChanges)
end