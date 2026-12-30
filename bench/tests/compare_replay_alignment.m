function report = compare_replay_alignment(root)
%COMPARE_REPLAY_ALIGNMENT 对同一批模拟 ADC 分别采用旧版累计筛选和稳健距离对齐。
%
% 功能说明：
%   复用每个会话已做角反校正的 520 条距离像，固定相位算法和 FFT 设置。
%   对两种算法分别计算其各自的无扰动参考，不能把相关性直接当作成像真值。
% 输入参数：
%   root - 含 comparison.json 的仿真目录，可选含 test_replay_impairments 结果。
% 输出参数：
%   report - 每种条件下的幅度图相关系数、配准模式和异常约束统计表。
root = string(root);
base = jsondecode(fileread(fullfile(root,'comparison.json')));
cases = {base.ideal,base.rf};
extra = dir(fullfile(root,'stress_*','stress.json'));
for k = 1:numel(extra)
    cases{end+1} = jsondecode(fileread(fullfile(extra(k).folder,extra(k).name)));
end
dest = fullfile(root,"alignment_"+string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
assert(~isfolder(dest));
mkdir(dest);
report = table();
for j = 1:numel(cases)
    q = cases{j};
    assert(startsWith(q.sid,'SIM_') && strcmp(q.kind,'simulation_100us'));
    a = load(fullfile(q.folder,'uav.mat'),'h','p','shift','rangeM','cycles');
    focus = "legacy";
    minDb = -6;
    if isfield(a.p,'focus'), focus = string(a.p.focus); end
    if isfield(a.p,'phaseMinPowerDb'), minDb = a.p.phaseMinPowerDb; end
    if j==1, referenceMode = focus; end
    assert(referenceMode==focus,'不可混用两套聚焦模式的参考图。');
    left = bench_replay_focus(a.h,false,focus,minDb,false);
    right = bench_replay_focus(a.h,false,focus,minDb,true);
    expected = right.shift;
    if focus=="legacy", expected = left.shift; end
    assert(max(abs(expected-a.shift))<1e-7,'bench:ReplayRegression','位移与存档不一致。');
    shift = right.shift;
    registration = right.registration;
    pt = right.point;
    img = right.image;
    if j==1
        ref0 = left.image;
        ref1 = img;
    end
    r0 = corrcoef(ref0(:),left.image(:));
    r1 = corrcoef(ref1(:),img(:));
    rCross = corrcoef(ref0(:),img(:));
    row = table(string(q.sid),focus,r0(2),r1(2),registration.outlierCount,rCross(2), ...
        'VariableNames',{'scenario','focus','gatedCorr','robustCorr','outliers','robustVsGatedIdeal'});
    report = [report;row]; %#ok<AGROW>
    save(fullfile(dest,string(q.sid)+".mat"),'shift','registration','pt','img');
    if strcmp(q.sid,'SIM_stress_20dB_50ps_flat')
        fig = figure('Visible','off','Color','w','Position',[30 30 1200 760]);
        clean = onCleanup(@()close(fig));
        tiledlayout(2,2,'TileSpacing','compact','Padding','compact');
        panels = {ref0,left.image,ref1,img};
        headings = ["Gated   /   ideal","Gated   /   perturbed", ...
            "Robust   /   ideal","Robust   /   perturbed"];
        for k = 1:4
            nexttile;
            imagesc(a.rangeM,a.cycles,20*log10(max(panels{k},1e-6)),[-35 0]);
            axis xy; xlim([-0.85 0.85]); ylim([-0.02 0.02]);
            title(headings(k)); xlabel('Relative range (m)'); ylabel('Cycles / source segment');
            set(gca,'FontSize',11,'TickDir','out','Box','off');
        end
        colormap(turbo);
        bar = colorbar;
        bar.Layout.Tile = 'east';
        bar.Label.String = 'Normalized magnitude (dB)';
        sgtitle('UAV   |   Simulated 20 dB SNR and 50 ps RMS delay jitter   |   Near zero Doppler');
        exportgraphics(fig,fullfile(dest,'alignment.png'),'Resolution',130);
        clear clean
    end
end
writetable(report,fullfile(dest,'alignment.csv'));
disp(report);
fprintf('REPLAY_ALIGNMENT=%s\n',dest);
end
