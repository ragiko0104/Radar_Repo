function summary = bench_replay_compare(root,rf,ideal)
%BENCH_REPLAY_COMPARE 对比真实量化格式的仿真回波与理想差频参考成像。
%
% 功能说明：
%   两套 ADC 分别执行相同的导频检查、角反校正、配准、相位补偿和 FFT。
%   对齐前逐段评估复相关，并比较全幅与排除近零多普勒后的线性幅度图。
% 输入参数：
%   root - bench_replay_sim_adc 输出目录。rf、ideal - 可选，已有的仿真评估结构。
% 输出参数：
%   summary - 离线对比、波形量与 LO 的摘要，不代表任何实机检查。
root = string(root);
if nargin<2
    rf = bench_replay_eval(fullfile(root,'rf'),-6,true);
    ideal = bench_replay_eval(fullfile(root,'ideal'),-6,true);
end
assert(strcmp(rf.sid,'SIM_rf') && strcmp(ideal.sid,'SIM_ideal') && rf.passed && ideal.passed);
assert(strcmp(rf.focus,ideal.focus),'bench:ReplayMismatch','两组必须使用相同的聚焦配置。');
summary = struct('source',"simulation",'hardwareTested',false,'rf',rf,'ideal',ideal);
summary.awg = jsondecode(fileread(fullfile(root,'awg','mock.json')));
summary.lo = jsondecode(fileread(fullfile(root,'lo_model.json')));
a = load(fullfile(rf.folder,'profiles.mat'),'raw','corrected','q','slots');
b = load(fullfile(ideal.folder,'profiles.mat'),'raw','corrected','q','slots');
assert(isequal(a.slots,b.slots) && all(isfinite(a.raw),'all') && all(isfinite(b.raw),'all'));
pilot = readtable(fullfile(rf.folder,'pilot.csv'));
summary.shiftPilotMHz = median(pilot.pilotHz(2:2:end))/1e6;
summary.adcPeakCode = a.q.adcPeakCode;
rho = row_corr(a.raw,b.raw);
rhoCorrected = row_corr(a.corrected,b.corrected);
writetable(table(a.slots.group(13:552),a.slots.segment(13:552),rho,rhoCorrected, ...
    'VariableNames',{'group','segment','rawComplexCorr','correctedComplexCorr'}),fullfile(root,'correlation.csv'));
for label = ["corner","uav"]
    x = load(fullfile(rf.folder,label+".mat"),'image','rangeM','cycles','shift','ii','phased','fineRangeM','fineImage');
    y = load(fullfile(ideal.folder,label+".mat"),'image','rangeM','cycles','shift','ii','phased','fineRangeM','fineImage');
    assert(isequal(x.ii,y.ii) && isequal(x.cycles,y.cycles) && isequal(x.rangeM,y.rangeM));
    off = abs(x.cycles)>0.02;
    [~,k] = max(x.image(:));
    [~,m] = max(y.image(:));
    [row,col] = ind2sub(size(x.image),k);
    v = struct('rawCorrMin',min(rho(x.ii)),'rawCorrMedian',median(rho(x.ii)), ...
        'correctedCorrMin',min(rhoCorrected(x.ii)),'maxShiftErrorBins',max(abs(x.shift-y.shift)), ...
        'phasedComplexCorr',row_corr(x.phased(:).',y.phased(:).'), ...
        'imageCorr',corr2_linear(x.image,y.image),'offCenterCorr',corr2_linear(x.image(off,:),y.image(off,:)), ...
        'peakRangeM',x.rangeM(col),'peakCycles',x.cycles(row),'samePeak',k==m, ...
        'relativeImageError',norm(x.image(:)-y.image(:))/norm(y.image(:)));
    if label=="uav"
        keep = abs(x.cycles)<=0.035;
        roi = abs(x.fineRangeM)<=0.70;
        v.lowDopplerCorr = corr2_linear(x.fineImage(keep,roi),y.fineImage(keep,roi));
    end
    summary.(label) = v;
    disp(label); disp(v);
    if label=="uav", plot_compare(root,x,y); end
end
writelines(string(jsonencode(summary)),fullfile(root,'comparison.json'),'Encoding','UTF-8');
fprintf('REPLAY_SIMULATION_RESULT=%s\n',root);
end

function r = row_corr(x,y)
%ROW_CORR 每个复向量的归一化内积模，保留整幅复矩阵时展平成单行。
r = abs(sum(x.*conj(y),2))./(vecnorm(x,2,2).*vecnorm(y,2,2));
assert(all(isfinite(r)));
end

function r = corr2_linear(x,y)
%CORR2_LINEAR 在未裁剪、未取对数的幅度图上计算 Pearson 相关。
x = x(:)-mean(x(:));
y = y(:)-mean(y(:));
r = (x'*y)/(norm(x)*norm(y));
assert(isfinite(r));
end

function plot_compare(root,x,y)
%PLOT_COMPARE 共用同一个幅度色阶，显示全多普勒与零频附近的细节。
fig = figure('Visible','off','Color','w','Position',[30 30 1260 800]);
clean = onCleanup(@()close(fig));
tiledlayout(2,2,'TileSpacing','compact','Padding','compact');
titles = ["Ideal beat","64 GSa/s MARK   /   real mixer   /   200 MSa/s ADC"];
for j = 1:4
    z = x;
    if mod(j,2)==1, z = y; end
    nexttile;
    keep = j<=2 | abs(z.cycles)<=0.035;
    v = z.fineImage(keep,:);
    depth = 45-10*(j>2);
    imagesc(z.fineRangeM,z.cycles(keep),20*log10(max(v/max(v,[],'all'),1e-6)),[-depth 0]);
    axis xy; xlim([-0.70 0.70]);
    if j<=2
        title(titles(j),'FontWeight','normal');
    else
        ylim([-0.035 0.035]); xlabel('Relative range (m)');
    end
    if mod(j,2)==1, ylabel('Cycles / source segment'); end
    set(gca,'FontSize',11,'TickDir','out','Box','off');
    if mod(j,2)==0
        bar = colorbar;
        bar.Label.String = 'Normalized magnitude (dB)';
    end
end
colormap(turbo);
sgtitle('UAV   |   520 segments   |   12–18 GHz   |   100 µs   |   Offline simulation','FontWeight','bold');
exportgraphics(fig,fullfile(root,'comparison.png'),'Resolution',140);
end
