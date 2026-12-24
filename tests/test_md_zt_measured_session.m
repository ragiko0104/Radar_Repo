function tests = test_md_zt_measured_session()
%TEST_MD_ZT_MEASURED_SESSION 核验实测 HRRP、count 日志和双帧历元计划的闭环。
%
% 功能说明：
%   11 个物理历元用 ca_chain 四点锥体合成浮点总场，另放一条负速度校准轨。
%   交替交换两个目标的板内槽号，按小端协议写盘。独立浮点图谱作为峰位参考。
%   同时检查双帧短会话、两个接收器的归档格式及 AWG 计划的 Python 字段。
%   另用带有已知门内谱线的定点 HRRP 检查整数步进本振、距离门与识别的联合闭环。
%   用模式 A 单点回波检查测速抖动下拟合速度与板端锁存速度的分离。
%   用缺失 G6 位移的模式 A 会话验证自动估计、搜索限幅和含离群点的距离拟合。
%   对同一条进动叠加摆动轨迹验证等效多普勒载频对识别角度的影响。
%   分别验证带静态偏置的 count 漏检、锥尖跳点剔除和逐帧多普勒聚焦度。
%   核验 H2 波谷毛刺的残差剔除，以及两种采样步长下高频 H3 的完整保留。
%   验证循环移位、多周期择优和自定义负速度目标的 RV 与成像分流。全程使用临时目录。
% 输入参数：
%   无。无需 FPGA、仪器或已有采集文件。
% 输出参数：
%   tests - 1×N matlab.unittest.Test，供 runtests 发现各用例。无输出调用时直接执行。

tests = functiontests(localfunctions);
if nargout==0
    assertSuccess(run(tests));
end
end

function setup(testCase)
%SETUP 为每条用例加载项目路径，结束后恢复原路径。
% 功能说明：允许单独运行循环解卷用例，并为完整流程保留共享工程根目录。
% 输入参数：testCase 为标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，工程根目录存入 TestData。
root = fileparts(fileparts(mfilename('fullpath')));
testCase.addTeardown(@path,path);
run(fullfile(root,'startup_project.m'));
testCase.TestData.rvIsarPathRoot = rv_isar_path_root;
end

function test_session_workflow(testCase)
%TEST_SESSION_WORKFLOW 核验原有实测会话与采集计划的完整流程。
% 功能说明：合成会话并依次检查解卷、成像、拟合与识别结果。
% 输入参数：testCase 为标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，失败时抛出断言。
rvIsarPathRoot = testCase.TestData.rvIsarPathRoot;
tmp = tempname;
mkdir(tmp);
clean = onCleanup(@() rmdir(tmp,'s'));
pairDir = fullfile(tmp,'pair'); mkdir(pairDir);

board = rv_isar_default_config();
w = struct('fL',board.isar.fL,'fH',board.isar.fH,'nativeWorkers',1, ...
    'postprocess',struct('timeWindowMode',"MOVING_PULSE"));
aTrue = 1.5625;
sceneCase = struct('tag','bench_cone','mode',"coneSpin",'fp',1,'alpha',10,'fw',0,'A',0);
% 锥尖主导，但生成器仍产生四个散射点并经射频、去斜与截取形成总场。
target = struct('range0M',10050,'velocityMps',10,'accelerationMps2',aTrue, ...
    'spec',struct('alpha0',[1;0.01;0.01;0.01]));
scene = md_zt_build_scene("ca_chain",struct('target',target,'waveform',w, ...
    'ca',struct('scenes',sceneCase,'frameStepSec',0.2,'durationSec',2.0)));
t = scene.tFrames;
delay = board.rv.Na*board.rv.Ta;
firstId = 217;
ids = firstId+(0:numel(t)-1).';
bias = [20e6,45e6];
expected = cell(numel(t),1);
shifts = cell(numel(t),1);
referenceHz = zeros(size(t));
slot = zeros(size(t));
udpFrames = [hex2dec('abcdef01');hex2dec('abcdef02')];
stamps = ["1700000000000000001";"1700000000000000002"];
binFiles = compose("cpi_%08x_frame_%08x_%s.bin",ids(1:2),udpFrames,stamps);
for k = 1:numel(t)
    % 描述符来自前一 RV 的 CV 外推。第一帧的锁存值模拟实验前的初始化。
    previous = count_record(t(k)-0.2,aTrue);
    q = extrapolate(previous,0.2+delay);
    order = slot_order(k);
    q = q(order,:);
    slot(k) = find(order==1);
    rec = struct('t',t(k)+delay,'rangeM',q(slot(k),1)/32, ...
        'velocityMps',q(slot(k),2)/32,'mode',"measured");
    prior = isar_cone_processing_prior(rec,1,aTrue,bias(slot(k)),scene.waveform);
    [~,aligned,bins,ref,~,p] = md_ca_synthesize_frame(scene.targets(1),scene.sensor, ...
        scene.waveform,prior,prior,rec.t+scene.tLocal,scene.frameOpts);
    h = aligned(:,:,1);
    referenceHz(k) = reference_peak(isarpath_phase_compensate(h,p,ref),scene.fd, ...
        scene.cfg.ca.gateHalfWidthBins);
    gain = 2^27/max(abs(h(:)));
    iq = complex(zeros(32,1024,2));
    iq(:,:,slot(k)) = complex(round(gain*real(h)),round(gain*imag(h)));
    other = 3-slot(k);
    % 非对称的校准通道可检出 I/Q 交换、脉冲或距离维转置和串槽。
    pattern = (1:32).'+(1:1024)*41+k;
    iq(:,:,other) = complex(pattern,-3*pattern-1);
    shifts{k} = zeros(32,2);
    shifts{k}(:,slot(k)) = bins;
    expected{k} = struct('iq',iq,'cpi',ids(k),'rangeM',q(:,1)/32, ...
        'velocityMps',q(:,2)/32,'targetId',[0;1],'epochSec',t(k)+delay);
    % 文件名字典序与 CPI 顺序相反。
    file = sprintf('cpi_%03d.bin',numel(t)-k);
    write_bin(fullfile(tmp,file),ids(k),q,iq);
    if k<=2, copyfile(fullfile(tmp,file),fullfile(pairDir,binFiles(k))); end
end
write_logs(tmp,t,ids,aTrue,delay,bias);
opts = struct('targetIds',0,'associationGateM',100,'rcmcShifts',{shifts});
full = md_zt_eval_measured_session(tmp,opts);
assert(full.sessionInfo.wireIdOffset==0 && full.sessionInfo.wireIdAlignmentSource=="direct");
assert(full.sessionInfo.phaseCompensationMode=="MODEL_CA" && ...
    ~full.sessionInfo.useFittedVelocityPrior && full.sessionInfo.tipGateReference=="prior");
T = full.summaryTable;
tr = full.perTarget;
assert(isscalar(tr) && T.numFrames==11 && T.status=="OK");
assert(T.selectedMode=="H1" && tr.identification.precession && ~tr.identification.swing, ...
    '预设纯进动应识别为 H1，实际为 %s。',T.selectedMode);
assert(max(abs(tr.tracksHz-referenceHz))<1e-4,'定点链路偏离独立的浮点门内峰位。');
assert(abs(tr.aHat-aTrue)<1e-8 && abs(T.velSlopeAccelMps2-aTrue)<1e-9);
assert(T.rangeFitRmsM<1e-8 && all(tr.fitRecord.isCount) && ...
    max(abs(tr.fitRecord.epochSec-t))<1e-12);
assert(max(abs(tr.tFrames-(t+delay)))<1e-12 && isequal(tr.targetId,slot-1));
assert(all(ismissing(full.sessionInfo.captureIndex.rxUnixNs)) && ...
    isempty(full.sessionInfo.rcmcSearchRadiusBins));
for k = 1:numel(t)
    f = full.sessionInfo.hrrpFrames(k);
    assert(f.cpi==ids(k) && isequal(f.iq,expected{k}.iq));
    assert(isequal(f.rangeM,expected{k}.rangeM) && isequal(f.velocityMps,expected{k}.velocityMps));
    assert(isequal(f.targetId,[0;1]) && f.velocityMps(3-slot(k))<0);
    assert(isequal(size(tr.isarImages{k}),[scene.nf,1024]));
end

% 同一份文件供 MATLAB 和 relay 使用。pair 模式只写计划，不打开仪器。
schedule = export_pair(pairDir,t(1:2),firstId,rvIsarPathRoot);
assert(isequal(schedule.epochs(:),t(1:2)) && isequal(schedule.epochs,schedule.epochs_sec));
assert(schedule.isar_delay_s==delay && schedule.rv_duration_sec==delay && ...
    schedule.isar_delay_s==schedule.isar_delay_sec && ...
    schedule.rv_ref_offset_s==schedule.rv_ref_offset_sec && schedule.first_frame_id==firstId);
assert(schedule.batch_mode=="pair_first_and_n" && schedule.batches.samples_awg<=8e9);
assert(schedule.epochs(2)-schedule.epochs(1)+schedule.isar_delay_s-schedule.rv_ref_offset_s>0);
write_logs(pairDir,t(1:2),ids(1:2),aTrue,delay,bias);
write_viewer_log(pairDir,expected(1:2),binFiles,udpFrames,stamps);
pairOpts = struct('rcmcShifts',{shifts(1:2)},'includeVarianceImage',true,'rcmcSearchRadiusBins',32);
short = md_zt_eval_measured_session(pairDir,pairOpts);
idx = short.sessionInfo.captureIndex;
assert(isequal(idx.binFile,binFiles) && isequal(idx.cpi,ids(1:2)) && ...
    isequal(idx.udpFrame,udpFrames) && isequal(idx.rxUnixNs,stamps) && all(idx.viewerLogged));
assert(short.sessionInfo.rcmcSearchRadiusBins==32);
assert(all(short.summaryTable.numFrames==2 & short.summaryTable.status=="INSUFFICIENT_FRAMES"));
primary = short.perTarget(1);
assert(isequal(primary.frameMetadata.loManifestSource,["none";"manifest_burst"]) && ...
    all(primary.frameMetadata.loSource=="scalar_fallback") && ...
    numel(short.sessionInfo.hrrpFrames(2).lo_ticks_10)==10);
assert(isempty(primary.identification) && primary.accelerationSource=="velocity_slope" && ...
    abs(primary.aHat-aTrue)<1e-10 && isnan(short.summaryTable.rangeFitRmsM(1)));
assert(max(abs(primary.tracksHz-referenceHz(1:2)))<1e-4);
assert(all(cellfun(@(im) max(im(:))==1,primary.isarImages)) && numel(primary.varianceIsarImages)==2);
varianceOpts = pairOpts;
varianceOpts.phaseCompensationMode = "VARIANCE_UNIT";
variance = md_zt_eval_measured_session(pairDir,varianceOpts);
assert(variance.sessionInfo.phaseCompensationMode=="VARIANCE_UNIT" && ...
    isequal(variance.perTarget(1).isarImages,primary.varianceIsarImages));

% 只传 BIN 和显式首脉冲时刻，以及内存结构数组 / 逐历元 count，均应可用。
bareDir = fullfile(tmp,'bins'); mkdir(bareDir);
copyfile(fullfile(pairDir,'cpi_*.bin'),bareDir);
pairOpts.frameEpochsSec = t(1:2)+delay;
pairOpts.rcmcSearchRadiusBins = 0;
bare = md_zt_eval_measured_session(bareDir,pairOpts);
assert(bare.sessionInfo.wireIdOffset==0 && bare.sessionInfo.wireIdAlignmentSource=="direct");
idx = bare.sessionInfo.captureIndex;
assert(~any(idx.viewerLogged) && isequal(idx.udpFrame,udpFrames) && isequal(idx.rxUnixNs,stamps));
assert(~any(bare.perTarget(1).fitRecord.isCount) && ...
    max(abs(bare.perTarget(1).tracksHz-primary.tracksHz))<1e-6);
% 首个 CPI 的日志时间戳与文件名仅差 1 ns，回放仍以完整 BIN 为准。
write_viewer_log(bareDir,expected(1:2),binFiles,udpFrames,[stamps(2);stamps(2)]);
conflict = md_zt_eval_measured_session(bareDir,pairOpts);
idx = conflict.sessionInfo.captureIndex;
assert(isequal(idx.viewerLogged,[false;true]) && isequal(idx.rxUnixNs,stamps) && ...
    isequaln(conflict.summaryTable,bare.summaryTable));
memory.hrrpFrames = [expected{2},expected{1}];
for k = 1:2
    measured = count_record(t(k),aTrue);
    memory.rvMeasurements(k) = struct('epochSec',t(k),'rangeM',measured(:,1), ...
        'velocityMps',measured(:,2));
end
inMemory = md_zt_eval_measured_session(memory,pairOpts);
assert(all(inMemory.perTarget(1).fitRecord.isCount) && ...
    isequaln(inMemory.summaryTable,short.summaryTable) && ...
    inMemory.sessionInfo.rcmcSearchRadiusBins==0 && ...
    isequal(inMemory.perTarget(1).isarImages,primary.isarImages));
check_batch_limits(tmp,rvIsarPathRoot,t);
check_step2x10_tip_gate(tmp,board);
check_lo_fallbacks();
check_signed_gate(board);
check_empty_gate(board);
check_cycle_boundaries();
check_cyclic_fallbacks(tmp);
check_cyclic_sessions(tmp,board);
check_wire_offset(tmp,board);
check_peak_reference(board);
check_fitted_velocity(board);
check_processing_velocity(board);
check_fixed_crop_fit(board);
check_adc_delay(board);
fprintf(['PASS test_md_zt_measured_session: legacy 11-frame a=%.12g, absErr=%.3g m/s^2, ', ...
    'velocitySlope=%.12g m/s^2, rangeRMS=%.3g m, peakMaxErr=%.3g Hz, mode=%s; ', ...
    'pair a=%.12g m/s^2, status=%s; receiver timestamps %s, %s ns\n'], ...
    tr.aHat,abs(tr.aHat-aTrue),T.velSlopeAccelMps2,T.rangeFitRmsM, ...
    max(abs(tr.tracksHz-referenceHz)),T.selectedMode,primary.aHat,primary.status,stamps(1),stamps(2));
end

function test_count_bias_dropout(testCase)
%TEST_COUNT_BIAS_DROPOUT 验证 count 漏检时距离和速度拟合使用同一组观测。
% 功能说明：用带 90 m 偏置的 CSV 和无偏锁存 BIN 模拟漏检，另检查短航迹补点。
% 输入参数：testCase 为标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，拟合记录或加速度不符时断言失败。
folder = tempname;
mkdir(folder);
testCase.addTeardown(@rmdir,folder,'s');
cpi = (1:8).';
rvTime = (cpi-1)/4;
delaySec = 1/16;
t = rvTime+delaySec;
a = -16;
rangeM = @(s) 10050+80*s+0.5*a*s.^2;
velocityMps = @(s) 80+a*s;
keep = cpi~=3;
iq = zeros(32,1024);
iq(:,513) = 1;
for k = 1:numel(t)
    % 漏检帧另加测速误差，确保速度斜率也排除了该锁存值。
    q = 32*[rangeM(t(k)),velocityMps(t(k))+12*~keep(k)];
    write_bin(fullfile(folder,sprintf('cpi_%04d.bin',k)),cpi(k),q,iq);
end
r = rangeM(rvTime)+90;
v = velocityMps(rvTime);
header = "rx_unix_ns,frame_id,sequence,proc_latency_cycles,proc_latency_us,target_index,range_m,vel_mps,r_q5,v_q5";
rows = compose("%d,%d,%d,2400,12,0,%.12g,%.12g,%d,%d",cpi*33000000,cpi,cpi,r,v,32*r,32*v);
writelines([header;rows(keep)],fullfile(folder,'rv_frames.csv'));
opts = struct('frameEpochsSec',t,'isarDelaySec',delaySec,'phaseCompensationMode',"DOMINANT");
result = md_zt_eval_measured_session(folder,opts);
T = result.summaryTable;
tr = result.perTarget;
assert(T.rangeFitRmsM<1e-3 && abs(T.fittedAccelMps2-a)<1e-3 && abs(T.velSlopeAccelMps2-a)<1e-3);
assert(isequal(tr.rangeM,rangeM(t)) && T.numFrames==numel(t) && ...
    all(tr.fitRecord.isCount) && isequal(tr.fitRecord.epochSec,rvTime(keep)) && ...
    isequal(tr.fitRecord.rangeM,r(keep)));

% 三个独立历元恰好可辨，只有一两个历元时按公共锚点对齐后再补锁存距离。
data.hrrpFrames = result.sessionInfo.hrrpFrames;
for count = [3,2,1]
    pick = find(keep,count);
    data.rvMeasurements = struct('epochSec',rvTime(pick),'rangeM',r(pick),'velocityMps',v(pick));
    short = md_zt_eval_measured_session(data,opts);
    record = short.perTarget.fitRecord;
    assert(nnz(record.isCount)==count);
    if count==3
        assert(all(record.isCount));
    else
        assert(height(record)==numel(t) && max(abs(record.rangeM-rangeM(record.epochSec)-90))<1e-8);
    end
    assert(short.summaryTable.rangeFitRmsM<1e-3 && abs(short.perTarget.aHat-a)<1e-3);
end
end

function test_tip_track_outliers(~)
%TEST_TIP_TRACK_OUTLIERS 核验含两个反向跳点的 H1 轨迹及多普勒聚焦度。
% 功能说明：在带线性漂移的 14 帧纯进动上注入 ±400 Hz 跳点，对照关闭剔除和内点不足。
% 输入参数：框架传入的标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，逐帧标记、模式或参数不符时断言失败。
[cfg,p,local] = tip_track_settings();
t = (0:13).'*0.1;
truth = [1.2,8,0,0,0.4,0];
tipHz = isar_tip_motion_doppler(t,truth,cfg,300*(t-mean(t)));
jumps = zeros(size(t));
jumps([4,9]) = [400;-400];
tipHz = tipHz+jumps;
[data,opts] = tip_track_session(t,tipHz,p,local);
result = md_zt_eval_measured_session(data,opts);
tr = result.perTarget;
T = result.summaryTable;
meta = tr.frameMetadata;
assert(result.sessionInfo.rejectTrackOutliers && islogical(meta.trackOutlier) && ...
    isequal(meta.trackOutlier,jumps~=0) && max(abs(tr.tracksHz-tipHz))<0.05);
assert(T.numFrames==12 && numel(tr.identification.selected.residual)==12 && ...
    T.status=="OK" && T.selectedMode=="H1" && abs(T.fpHz-truth(1))<0.01 && abs(T.alphaDeg-truth(2))<0.1);
for k = 1:numel(t)
    col = tr.isarImages{k}(:,548);
    assert(abs(meta.dopplerFocusDb(k)-20*log10(max(col)/max(median(col),eps)))<1e-10);
end

opts.rejectTrackOutliers = false;
raw = md_zt_eval_measured_session(data,opts);
assert(~raw.sessionInfo.rejectTrackOutliers && ~any(raw.perTarget.frameMetadata.trackOutlier) && ...
    isequal(raw.perTarget.tracksHz,tr.tracksHz) && raw.summaryTable.numFrames==14 && ...
    numel(raw.perTarget.identification.selected.residual)==14 && raw.summaryTable.selectedMode=="H0");

% 留下 10 个有效峰，空门在首个野值之前，检查剔除掩码回填到原始帧号。
opts.rejectTrackOutliers = true;
data.hrrpFrames = data.hrrpFrames(1:11);
data.hrrpFrames(2).iq(:,548) = 0;
short = md_zt_eval_measured_session(data,opts);
meta = short.perTarget.frameMetadata;
T = short.summaryTable;
assert(isnan(meta.dopplerFocusDb(2)) && isequal(meta.trackOutlier,jumps(1:11)~=0));
assert(T.numFrames==8 && T.status=="INSUFFICIENT_FRAMES" && T.selectedMode=="" && ...
    isempty(short.perTarget.identification) && all(isnan([T.fpHz,T.alphaDeg,T.swingAmpDeg,T.fwHz])));

% 大幅进动的正常峰值超过 165 Hz，应由 MAD 放宽阈值。剔除一帧后恰好可识别。
data.hrrpFrames = data.hrrpFrames(1:10);
wideHz = isar_tip_motion_doppler(t(1:10),[2,18,0,0,0,0],cfg);
wideHz(6) = wideHz(6)+400;
for k = 1:10
    data.hrrpFrames(k).iq(:,548) = exp(2i*pi*wideHz(k)*local);
end
wide = md_zt_eval_measured_session(data,opts);
assert(isequal(find(wide.perTarget.frameMetadata.trackOutlier),6) && ...
    wide.summaryTable.numFrames==9 && wide.summaryTable.status=="OK" && ...
    numel(wide.perTarget.identification.selected.residual)==9);
end

function test_tip_track_swing_glitch(~)
%TEST_TIP_TRACK_SWING_GLITCH 验证 H2 波谷处未越过直线阈值的单帧毛刺。
% 功能说明：将 12 GHz 下约 -80 Hz 的波谷改为 +144 Hz，检查回填及重拟合。
% 输入参数：框架传入的标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，剔除位置、内点数或纯摆动参数不符时断言失败。
[cfg,p,local] = tip_track_settings();
cfg.lambdaM = 3e8/12e9;
t = (0:59).'*0.0332;
truth = [0,0,11.5,1.5,0,0.47];
tipHz = isar_tip_motion_doppler(t,truth,cfg);
k = 24;  % t = 0.7636 s
assert(tipHz(k)<min(tipHz([k-1,k+1])) && abs(tipHz(k)+80)<3);
% 毛刺距 Theil-Sen 直线约 147 Hz，距原波谷约 225 Hz。
tipHz(k) = 144;
[data,opts] = tip_track_session(t,tipHz,p,local);
opts.dopplerCarrierHz = 12e9;
opts.rejectTrackOutliers = true;
result = md_zt_eval_measured_session(data,opts);
tr = result.perTarget;
T = result.summaryTable;
assert(isequal(find(tr.frameMetadata.trackOutlier),k) && abs(tr.tracksHz(k)-144)<0.05, ...
    '应只标记第 %d 帧并保留其原始峰值。',k);
assert(T.numFrames==59 && numel(tr.identification.selected.residual)==59 && ...
    T.selectedMode=="H2" && abs(T.fwHz-truth(4))<1e-3 && abs(T.swingAmpDeg-truth(3))<0.01, ...
    '重拟合得到 %d 帧，模式 %s，摆频 %.6f Hz，摆幅 %.6f°。',T.numFrames,T.selectedMode,T.fwHz,T.swingAmpDeg);
end

function test_tip_track_clean_high_frequency(~)
%TEST_TIP_TRACK_CLEAN_HIGH_FREQUENCY 验证高频双微动在疏密采样下均无误剔。
% 功能说明：对同一 H3 轨迹分别取 18 帧和 60 帧，检查全部峰值和两个频率。
% 输入参数：框架传入的标量 matlab.unittest.FunctionTestCase。
% 输出参数：无，误剔或模式、频率不符时断言失败。
[cfg,p,local] = tip_track_settings();
truth = [1.6,6,5,2.8,0,0];
for times = {(0:17).'*0.1,(0:59).'*0.0332}
    t = times{1};
    tipHz = isar_tip_motion_doppler(t,truth,cfg);
    [data,opts] = tip_track_session(t,tipHz,p,local);
    opts.rejectTrackOutliers = true;
    result = md_zt_eval_measured_session(data,opts);
    tr = result.perTarget;
    T = result.summaryTable;
    assert(~any(tr.frameMetadata.trackOutlier) && T.numFrames==numel(t), ...
        '%d 帧干净 H3 轨迹只保留了 %d 帧。',numel(t),T.numFrames);
    assert(T.selectedMode=="H3" && abs(T.fpHz-truth(1))<0.01 && abs(T.fwHz-truth(4))<0.01, ...
        '%d 帧识别为 %s，进动频率 %.6f Hz，摆频 %.6f Hz。',numel(t),T.selectedMode,T.fpHz,T.fwHz);
end
end

function [cfg,p,local] = tip_track_settings()
%TIP_TRACK_SETTINGS 生成锥尖轨迹测试共用的波形参数。
% 功能说明：按板端波形匹配合成轨迹和成像的载频、驻留时间与脉冲周期。
% 输入参数：无。
% 输出参数：cfg、p 为识别和成像配置标量结构，local 为 Na×1 double 脉冲时刻 (s)。
board = rv_isar_default_config();
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
local = (0:w.Na-1).'*w.Ta;
cfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
end

function [data,opts] = tip_track_session(t,tipHz,p,local)
%TIP_TRACK_SESSION 构造带固定参考点和锥尖谱线的内存会话。
% 功能说明：按给定峰频逐帧合成 HRRP，将提取门限制在锥尖附近。
% 输入参数：t、tipHz 为 N×1 double 历元 (s) 和峰频 (Hz)，p 为成像配置标量结构，
%   local 为 Na×1 double 脉冲时刻 (s)。
% 输出参数：data、opts 为实测评估所需的标量会话和选项结构。
validateattributes(tipHz,{'double'},{'column','real','finite','numel',numel(t)});
for k = 1:numel(t)
    iq = zeros(numel(local),p.hrrfBins);
    iq(:,513) = 8;
    iq(:,548) = exp(2i*pi*tipHz(k)*local);
    data.hrrpFrames(k) = struct('iq',iq,'cpi',k,'epochSec',t(k),'rangeM',10000,'velocityMps',0);
end
opts = struct('phaseCompensationMode',"DOMINANT",'tipGateReference',"peak", ...
    'tipGateSearchBoundsM',[34,36]*p.rangeBinSpacingM,'gateHalfWidthBins',0);
end

function check_wire_offset(tmp,board)
%CHECK_WIRE_OFFSET 检查独立计数器的全槽匹配和回卷剔除。
% 功能说明：九条 RV 记录的前八条外推到下一 CPI，仅回卷时外推描述符与场景不符。
% 输入参数：tmp 为临时根目录，board 为板端配置结构。
% 输出参数：无，关联、解卷或时间戳校验错误时抛出断言。
folder = fullfile(tmp,'wire_offset');
mkdir(folder);
phase = [5:8,0:4].';
dt = 0.1;
delay = board.rv.Na*board.rv.Ta;
cpi = (10455:10462).';
wire = cpi+22204;
lines = strings(size(cpi));
names = strings(size(cpi));
iq = zeros(32,1024,2);
iq(:,513,:) = 100;
csv = strings(1+2*numel(phase),1);
csv(1) = "rx_unix_ns,frame_id,sequence,proc_latency_cycles,proc_latency_us,target_index,range_m,vel_mps,r_q5,v_q5";
for k = 1:numel(phase)
    rv = [10000+10*phase(k),100;16000-5*phase(k),-50];
    src = wire(1)+k-2;
    stamp = int64(1700000000)*int64(1000000000)+int64(k*33000000);
    for j = 1:2
        csv(2*k+j-1) = sprintf('%d,%d,%d,2400,12,%d,%d,%d,%d,%d', ...
            stamp,src,k,j-1,rv(j,:),32*rv(j,:));
    end
    if k>numel(cpi), continue; end
    q = extrapolate(rv,dt+delay);
    entry = struct('rv_frame_id',src,'hrrp_frame_id',src+1,'dt_sec',dt+delay, ...
        'targets_q5',q,'hrrp_tx_unix_ns',stamp+1000000,'lo_ticks_10',k+(1:10));
    lines(k) = jsonencode(entry);
    names(k) = sprintf('cpi_%08x_frame_%08x_%d.bin',cpi(k),700+k,stamp+3000000);
    write_bin(fullfile(folder,names(k)),cpi(k),q,iq);
end
writelines(csv,fullfile(folder,'rv_frames.csv'));
writelines(flipud(lines),fullfile(folder,'frame_manifest.jsonl'));
opts = struct('cyclicMode',"auto",'cyclicEpochStepSec',dt);
result = md_zt_eval_measured_session(folder,opts);
info = result.sessionInfo;
c = result.cyclicInfo;
keep = [5:8,1:3].';
assert(info.wireIdOffset==22204 && info.wireIdAlignmentSource=="manifest_q5_offset" && ...
    ~info.timing.pairedByIndex && isequal(info.timing.hrrpFrameIds,wire(keep)));
assert(c.detected && c.cycleLength==9 && c.excludedWrapFrameIds==wire(4) && ...
    c.excludedWrapCpis==cpi(4) && isequal(c.selectedCpis,cpi(keep)));
assert(isequal(info.captureIndex.cpi,cpi(keep)) && all(result.summaryTable.numFrames==7));
assert(all(result.perTarget(1).fitRecord.isCount) && height(result.perTarget(1).fitRecord)==9);
for k = 1:numel(keep)
    assert(isequal(info.hrrpFrames(k).lo_ticks_10(:),keep(k)+(1:10).'));
end

% 单帧候选中依次混入第二槽相差一格、晚发 1 ns、早发恰好 0.5 s 的伪匹配。
one = fullfile(tmp,'wire_single');
mkdir(one);
copyfile(fullfile(folder,names(end)),one);
rxNs = entry.hrrp_tx_unix_ns+2000000;
rows = repmat(entry,4,1);
for k = 2:4
    rows(k).rv_frame_id = entry.rv_frame_id+k;
    rows(k).hrrp_frame_id = entry.hrrp_frame_id+k;
end
rows(2).targets_q5(2,2) = rows(2).targets_q5(2,2)+1;
rows(3).hrrp_tx_unix_ns = sprintf('%d',rxNs+1);
rows(4).hrrp_tx_unix_ns = sprintf('%d',rxNs-500000000);
manifestPath = fullfile(one,'frame_manifest.jsonl');
writelines(arrayfun(@(r) string(jsonencode(r)),rows),manifestPath);
singleOpts = struct('frameEpochsSec',0);
matched = md_zt_eval_measured_session(one,singleOpts);
assert(matched.sessionInfo.wireIdOffset==22204 && matched.sessionInfo.timing.hrrpFrameIds==wire(end));
rows(3).hrrp_tx_unix_ns = sprintf('%d',rxNs);
writelines(arrayfun(@(r) string(jsonencode(r)),rows),manifestPath);
ambiguous = md_zt_eval_measured_session(one,singleOpts);
assert(ambiguous.sessionInfo.wireIdOffset==0 && ambiguous.sessionInfo.wireIdAlignmentSource=="direct");
singleOpts.hrrpFrameIds = rows(3).hrrp_frame_id;
manual = md_zt_eval_measured_session(one,singleOpts);
assert(manual.sessionInfo.wireIdAlignmentSource=="explicit" && ...
    manual.sessionInfo.timing.hrrpFrameIds==singleOpts.hrrpFrameIds);
end

function check_peak_reference(board)
%CHECK_PEAK_REFERENCE 验证双散射体在距速和公共相位抖动下的聚焦与锥尖提取。
% 功能说明：将等能量双频锥尖置于主峰高 bin 侧，另测低 bin 侧的裁剪和空门。
% 输入参数：board 为板端配置结构。
% 输出参数：无，轨迹、诊断量或判决不符时抛出断言。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
dr = p.rangeBinSpacingM;
t = (0:17).'*0.1;
local = (0:w.Na-1).'*w.Ta;
cfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
tipHz = isar_tip_motion_doppler(t,[1,6,4,1.5,1.2,0],cfg);
stream = RandStream('mt19937ar','Seed',47);
rangeErrorM = 3*(-1).^(1:numel(t)).';
% ±30 m/s 在本波形下恰好折叠到整倍 PRF，加入中间速度以覆盖非零折叠多普勒。
velocityErrorMps = 30*cos(2*pi*(0:numel(t)-1).'/8);
baseBin = 513-round(rangeErrorM/dr);
tipBin = baseBin+35;
frames = cell(size(t));
for k = 1:numel(t)
    common = exp(1i*(2*pi*(2*velocityErrorMps(k)/cfg.lambdaM+123)*local + ...
        0.7*randn(stream,size(local))));
    iq = 0.01*ones(w.Na,p.hrrfBins);
    iq(:,baseBin(k)) = 8*common;
    iq(:,tipBin(k)) = common.*exp(2i*pi*tipHz(k)*local);
    frames{k} = struct('iq',iq,'cpi',k,'epochSec',t(k),'rangeM',10000+80*t(k)+rangeErrorM(k), ...
        'velocityMps',80+velocityErrorMps(k));
end
opts = struct('phaseCompensationMode',"DOMINANT",'tipGateReference',"peak", ...
    'tipGateSearchBoundsM',[31.2,34.8]*dr,'tipGateRangeOffsetM',2*dr,'gateHalfWidthBins',0);
result = md_zt_eval_measured_session(struct('hrrpFrames',{frames}),opts);
tr = result.perTarget;
meta = tr.frameMetadata;
assert(result.sessionInfo.phaseCompensationMode=="DOMINANT" && result.sessionInfo.tipGateReference=="peak");
assert(isequal(meta.basePeakBin,baseBin) && isequal(meta.tipGateSearchBins,baseBin+[33,37]));
assert(all(meta.tipGateHit) && isequal(meta.tipRangeBin,tipBin) && max(abs(tr.tracksHz-tipHz))<0.05);
assert(all(abs(meta.hrrpSnrDb-20*log10(800))<1e-10) && all(abs(meta.tipRelDb+20*log10(8))<0.1));
assert(tr.identification.model=="H3" && tr.identification.ladder.Fjoint>cfg.parsimonyF);
for k = 1:numel(t)
    im = tr.isarImages{k};
    [~,row] = max(im(:,baseBin(k)));
    assert(result.sessionInfo.dopplerHz(row)==0 && ...
        abs(meta.tipRelDb(k)-20*log10(max(im(:,tipBin(k)))))<1e-10);
end
fprintf('DOMINANT + peak: %d gates, max error %.4g Hz, mode %s\n',numel(t),max(abs(tr.tracksHz-tipHz)),tr.identification.model);

% 零幅参考脉冲不应污染其他脉冲或整幅图像。
f = frames{1};
f.iq(:) = 0;
f.iq(2:end,5) = 8i;
f.iq(:,2) = 1i;
opts.tipGateRangeOffsetM = 0;
opts.tipGateSearchBoundsM = [-10,-2]*dr;
low = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
assert(isequal(low.perTarget.frameMetadata.tipGateSearchBins,[1,3]) && ...
    low.perTarget.tipRangeBin==2 && all(isfinite(low.perTarget.isarImages{1}),'all'));
opts.tipGateSearchBoundsM = [-10,-6]*dr;
miss = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
assert(all(isnan(miss.perTarget.frameMetadata.tipGateSearchBins)) && ...
    isnan(miss.perTarget.frameMetadata.tipRelDb) && ~miss.perTarget.frameMetadata.tipGateHit);
opts.tipGateSearchBoundsM = [];
wide = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
assert(isequal(wide.perTarget.frameMetadata.tipGateSearchBins,[1,p.hrrfBins]) && wide.perTarget.tipRangeBin==5);
end

function check_fitted_velocity(board)
%CHECK_FITTED_VELOCITY 验证 MODEL_CA 按距离曲线导数恢复首脉冲速度。
% 功能说明：用不同时刻的 RV 拟合距离，成像时校验锥尖频率及原始锁存速度。
% 输入参数：board 为板端配置结构。
% 输出参数：无，断言失败即报错。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
local = (0:w.Na-1).'*w.Ta;
rvTime = (0:4).'/4;
t = rvTime+0.025;
a = 8;
r = @(s) 10000+80*s+0.5*a*s.^2;
v = 80+a*t;
noisy = v+30*(-1).^(1:numel(t)).';
data.rvMeasurements = struct('epochSec',rvTime,'rangeM',r(rvTime),'velocityMps',noisy);
rec = struct('t',t,'rangeM',r(t),'velocityMps',v,'mode',"measured");
for k = 1:numel(t)
    prior = isar_cone_processing_prior(rec,k,a,20e6,w);
    prior.processingVelocityMps = noisy(k);
    ref = isarpath_prior_phase(w,prior,t(k)+local,p,zeros(w.Na,1),"MODEL_CA");
    iq = zeros(w.Na,p.hrrfBins);
    iq(:,513) = exp(2i*pi*37*local).*conj(ref.phaseCorrection);
    data.hrrpFrames(k) = struct('iq',iq,'epochSec',t(k),'cpi',k,'rangeM',r(t(k)),'velocityMps',noisy(k));
end
result = md_zt_eval_measured_session(data,struct('useFittedVelocityPrior',true));
tr = result.perTarget;
assert(result.sessionInfo.useFittedVelocityPrior && tr.accelerationSource=="range_quadratic" && ...
    all(tr.fitRecord.isCount) && isequal(tr.velocityMps,noisy) && max(abs(tr.tracksHz-37))<0.05);
assert(all(tr.frameMetadata.cropWindowMode=="MOVING_VELOCITY" & ...
    tr.frameMetadata.rcmcShiftSource=="zero" & tr.frameMetadata.rcmcMaxAbsShiftBins==0));
end

function check_processing_velocity(board)
%CHECK_PROCESSING_VELOCITY 验证模式 A 拟合速度先验消除平动后无测速抖动泄漏。
%
% 功能说明：
%   匀速单点的回波按真值生成，量化本振、G2 和 G3 使用逐帧带噪锁存速度。
%   用实测峰位对齐，评估时由固定 G5 频窗自动估计位移，预期残余多普勒为零。
% 输入参数：
%   board - 1×1 struct，板端默认配置，含 ISAR 波形和物理常量。
% 输出参数：
%   无。旧耦合对照未产生泄漏、位移或残余多普勒超差时断言失败。
trueVelocityMps = 3000;
dvMps = [-60;-45;-30;30;45;60];
dvMps = dvMps(randperm(RandStream('mt19937ar','Seed',73),numel(dvMps)));
latchedMps = trueVelocityMps+dvMps;
t = (0:numel(dvMps)-1).'*0.1;
board.targets.R0 = 9050;
board.targets.v_Mach = trueVelocityMps/board.constants.Mach;
board.targets.a_g = 0;
board.targets.motionLosAngleDeg = 0;
board.scatterer.modelTypes = "point";
board.isar.T = 200e-6;
board.isar.frequencyBiasHz = 20e6;
board.isar.priorAccelerationMps2 = 0;
board.isar.postprocess.timeWindowMode = "MOVING_PULSE";
board.isar.postprocess.cropWindowMode = "FIXED_FIRST_PULSE";
board.isar.postprocess.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
board.isar.postprocess.dispersionCompensationEnabled = true;
board.isar.postprocess.phaseCompensationMode = "MODEL_CA";
scene = rv_isar_build_scene(board);
maxShift = zeros(size(t));
coupledHz = zeros(size(t));
for k = 1:numel(t)
    scene.cfgISAR.startTimeSec = t(k);
    rangeM = board.targets.R0+trueVelocityMps*t(k);
    hardware = struct('rangeM',rangeM,'velocityMps',latchedMps(k));
    s = isarpath_build_scene(scene,hardware);
    p = s.sharedParameters;
    beat = isarpath_dechirp(isarpath_generate_echo(s),s);
    segment = isarpath_window_and_dispersion(beat.total,s.cfg,s.priors,s.pulseTimeSec,p);
    h = isarpath_form_hrrp(segment,s.cfg,s.priors,s.pulseTimeSec,p);
    [~,bins] = max(abs(h),[],2);
    shifts = bins-bins(1);
    maxShift(k) = max(abs(shifts));
    iq = isarpath_align_profiles(h,p,shifts);
    data.hrrpFrames(k) = struct('iq',iq,'epochSec',t(k),'cpi',k,'rangeM',rangeM, ...
        'velocityMps',latchedMps(k));

    % 旧公式把目标真速也用于 G2/G3。保持本振和位移不变，单独测量此项泄漏。
    coupled = s.priors;
    coupled.velocityMps = trueVelocityMps;
    coupledSignal = isarpath_phase_compensate(iq(:,bins(1)),p,s.cfg,coupled,s.pulseTimeSec,shifts);
    coupledHz(k) = reference_peak(coupledSignal,s.slowTimeDopplerAxisHz,0);
end
opts = struct('phaseCompensationMode',"MODEL_CA",'useFittedVelocityPrior',true, ...
    'loTrackingMode',p.loTrackingMode,'cropWindowMode',p.cropWindowMode, ...
    'frequencyBiasHz',board.isar.frequencyBiasHz,'gateHalfWidthBins',0);
result = md_zt_eval_measured_session(data,opts);
tr = result.perTarget;
assert(tr.accelerationSource=="range_quadratic" && isequal(tr.velocityMps,latchedMps));
assert(all(maxShift>0) && all(tr.frameMetadata.rcmcShiftSource=="model_fixed_crop") && ...
    isequal(tr.frameMetadata.rcmcMaxAbsShiftBins,maxShift));
edge = abs(dvMps)==60;
expectedHz = 2*board.isar.frequencyBiasHz*dvMps/board.constants.c;
assert(all(abs(coupledHz(edge)-expectedHz(edge))<1),'±60 m/s 的旧耦合对照应泄漏约 ±8 Hz。');
assert(all(isfinite(tr.tracksHz)),'模式 A 各帧均应恢复出有限的多普勒峰值。');
maxErrorHz = max(abs(tr.tracksHz));
assert(maxErrorHz<0.2,'模式 A 测速抖动下最大残余多普勒为 %.4g Hz。',maxErrorHz);
end

function check_fixed_crop_fit(board)
%CHECK_FIXED_CROP_FIT 验证模式 A 缺失 G6 位移及 count 离群时的锥尖闭环。
% 功能说明：用逐脉冲独立参考门合成已对齐 HRRP，比较自动补偿、显式位移和 OLS。
% 输入参数：board 为 1×1 struct，含板端 ISAR 波形。
% 输出参数：无，频率、模式、位移或距离拟合不符时断言失败。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
p.cropWindowMode = "FIXED_FIRST_PULSE";
p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
clockHz = 400e6;
biasHz = -18e6;
m = (0:w.Na-1).';
local = m*w.Ta;
t = (0:19).'*0.1;
rvTime = t-0.025;
a = 8;
rangeAt = @(s) 10000-310*s+0.5*a*s.^2;
v = -310+a*t;
noisy = v+4*randn(RandStream('mt19937ar','Seed',71),size(t));
data.rvMeasurements = struct('epochSec',rvTime,'rangeM',rangeAt(rvTime),'velocityMps',noisy);
rec = struct('t',t,'rangeM',rangeAt(t),'velocityMps',v,'mode',"measured");
cfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
tipHz = isar_tip_motion_doppler(t,[1,6,4,1.5,1.2,0],cfg);
shifts = zeros(w.Na,numel(t));
for k = 1:numel(t)
    prior = isar_cone_processing_prior(rec,k,a,biasHz,w);
    prior.processingVelocityMps = noisy(k);
    init = round(prior.loStartSec*clockHz)-38;
    step = round(2*noisy(k)*w.Ta/w.propagationSpeed*clockHz);
    prior.loStartSecPerPulse = (init+m*step)/clockHz;
    prior.tauRefSec = 95e-9;
    % 将每个脉冲单独作为首脉冲，以一基 G5 中心 1 直接读出绝对拍频整数门。
    % 保持原运动历元，避免测试端复写入口的拍频、折叠和色散推导。
    one = prior;
    for j = 1:w.Na
        one.loStartSecPerPulse = prior.loStartSecPerPulse(j);
        gate = isarpath_prior_phase(w,one,t(k)+local(j),p,0,"MODEL_CA",1);
        shifts(j,k) = round(gate.fixedGateOffsetHz/p.frequencyBinSpacingHz);
    end
    shifts(:,k) = shifts(:,k)-shifts(1,k);
    ref = isarpath_prior_phase(w,prior,t(k)+local,p,shifts(:,k),"MODEL_CA");
    base = floor(p.hrrfBins/2)+1+round(ref.fixedGateOffsetHz/p.frequencyBinSpacingHz);
    iq = zeros(w.Na,p.hrrfBins);
    iq(:,base) = 8*conj(ref.phaseCorrection);
    iq(:,base+35) = conj(ref.phaseCorrection).*exp(2i*pi*tipHz(k)*local);
    data.hrrpFrames(k) = struct('iq',iq,'epochSec',t(k),'cpi',k,'rangeM',rec.rangeM(k), ...
        'velocityMps',noisy(k),'lo_offset_us',-0.095,'lo_init_ticks_10',[init,zeros(1,9)], ...
        'lo_step_ticks_10',[step,zeros(1,9)]);
end
maxShift = max(abs(shifts),[],1).';
assert(all(maxShift>20));
opts = struct('phaseCompensationMode',"MODEL_CA",'useFittedVelocityPrior',true, ...
    'frequencyBiasHz',biasHz,'tipGateReference',"peak",'tipGateSearchBoundsM',[33,37]*p.rangeBinSpacingM);
clean = md_zt_eval_measured_session(data,opts);
tr = clean.perTarget;
meta = tr.frameMetadata;
assert(all(meta.loSource=="manifest_step2x10" & meta.cropWindowMode=="FIXED_FIRST_PULSE" & ...
    meta.rcmcShiftSource=="model_fixed_crop") && isequal(meta.rcmcMaxAbsShiftBins,maxShift));
errHz = sqrt(mean((tr.tracksHz-tipHz).^2));
assert(all(meta.tipGateHit & meta.tipRangeBin==meta.basePeakBin+35) && ...
    isequal(tr.velocityMps,noisy) && errHz<0.1 && tr.identification.model=="H3");
check_doppler_carrier(data,opts,clean);

% 用同一小段的显式位移作逐幅对照。即使半径为零，也不得改写显式值。
short = struct('hrrpFrames',data.hrrpFrames(1:5));
for radius = [12,0]
    limited = opts;
    limited.rcmcSearchRadiusBins = uint32(radius);
    auto = md_zt_eval_measured_session(short,limited);
    limited.rcmcSearchRadiusBins = 0;
    limited.rcmcShifts = max(-radius,min(radius,shifts(:,1:5)));
    explicit = md_zt_eval_measured_session(short,limited);
    assert(all(auto.perTarget.frameMetadata.rcmcShiftSource=="model_fixed_crop" & ...
        auto.perTarget.frameMetadata.rcmcMaxAbsShiftBins==radius));
    assert(all(explicit.perTarget.frameMetadata.rcmcShiftSource=="explicit" & ...
        explicit.perTarget.frameMetadata.rcmcMaxAbsShiftBins==radius) && ...
        isequal(auto.perTarget.isarImages,explicit.perTarget.isarImages));
    if radius==0
        assert(sqrt(mean((auto.perTarget.tracksHz-tipHz(1:5)).^2))>100);
    end
end

% 特显点补偿仅在先验距离门需要参考时估计 G6，固定标量本振也要支持。
gateOpts = opts;
gateOpts.phaseCompensationMode = "DOMINANT";
peak = md_zt_eval_measured_session(short,gateOpts);
assert(all(peak.perTarget.frameMetadata.rcmcShiftSource=="zero" & ...
    peak.perTarget.frameMetadata.rcmcMaxAbsShiftBins==0));
gateOpts.tipGateReference = "prior";
gateOpts.tipGateSearchBoundsM = [-3,3]*p.rangeBinSpacingM;
gateOpts.loTrackingMode = "FIXED_FIRST_PULSE";
priorOnly = md_zt_eval_measured_session(short,gateOpts);
assert(all(priorOnly.perTarget.frameMetadata.rcmcShiftSource=="model_fixed_crop" & ...
    priorOnly.perTarget.frameMetadata.rcmcMaxAbsShiftBins>20));

% count 首帧和中间帧错一个斜率 bin，锁存位置及 IQ 保持原样。
data.rvMeasurements.rangeM([1,11]) = data.rvMeasurements.rangeM([1,11])+[5;-3];
robust = md_zt_eval_measured_session(data,opts);
tr = robust.perTarget;
robustHz = sqrt(mean((tr.tracksHz-tipHz).^2));
assert(robust.sessionInfo.rangeFitMethod=="robust" && all(tr.fitRecord.isCount) && ...
    tr.rangeFitInlierCount==numel(t)-2 && abs(tr.aHat-a)<0.2 && robustHz<0.1 && tr.identification.model=="H3");
assert(abs(robust.summaryTable.rangeFitRmsM-sqrt(34/numel(t)))<1e-8);
opts.rangeFitMethod = "ols";
ols = md_zt_eval_measured_session(data,opts);
expected = isar_ca_record_acceleration(struct('t',rvTime-mean(rvTime),'rangeM',data.rvMeasurements.rangeM));
assert(ols.sessionInfo.rangeFitMethod=="ols" && abs(ols.perTarget.aHat-expected)<1e-12 && ...
    abs(expected-a)>4 && ols.perTarget.rangeFitInlierCount==numel(t));
fprintf('Mode A G6 max %d bins, RMS %.4g Hz, outliers RMS %.4g Hz, accel errors %.4g / %.4g m/s^2 (robust / OLS)\n', ...
    max(maxShift),errHz,robustHz,abs(tr.aHat-a),abs(expected-a));
check_range_fit_guards(data.hrrpFrames(1));
end

function check_doppler_carrier(data,opts,baseline)
%CHECK_DOPPLER_CARRIER 验证等效载频只改变识别波长和角度尺度。
% 功能说明：复用模式 A 的 H3 会话，对照默认波长、显式波长和 12 GHz 载频。
% 输入参数：data、opts、baseline 为标量结构，分别为内存帧、评估选项和默认结果。
% 输出参数：无，元数据、识别尺度或异常处理不符时断言失败。
info = baseline.sessionInfo;
w = info.waveform;
assert(w.fc==15e9 && info.dopplerCarrierHz==w.fc && info.dopplerLambdaM==w.lambda);
assert(isa(info.dopplerCarrierHz,'double') && isa(info.dopplerLambdaM,'double'));
legacyOpts = opts;
legacyOpts.dopplerCarrierHz = [];
legacyOpts.idCfg.lambdaM = w.lambda;
legacy = md_zt_eval_measured_session(data,legacyOpts);
assert(isequaln(legacy.summaryTable,baseline.summaryTable) && isequaln(legacy.perTarget,baseline.perTarget));

opts.dopplerCarrierHz = 12e9;
adjusted = md_zt_eval_measured_session(data,opts);
lambdaM = w.propagationSpeed / 12e9;
assert(adjusted.sessionInfo.dopplerCarrierHz==12e9 && adjusted.sessionInfo.dopplerLambdaM==lambdaM);
assert(isequal(adjusted.sessionInfo.waveform,w) && ...
    isequal(adjusted.perTarget.tracksHz,baseline.perTarget.tracksHz));
a = baseline.summaryTable;
b = adjusted.summaryTable;
assert(a.selectedMode=="H3" && b.selectedMode==a.selectedMode && a.alphaDeg>0 && a.swingAmpDeg>0);
% 非线性运动模型下角度仅近似按波长比变化，允许拟合频率有微小偏移。
ratios = [b.alphaDeg/a.alphaDeg,b.swingAmpDeg/a.swingAmpDeg];
assert(all(abs(ratios-15/12)<0.02) && max(abs([b.fpHz-a.fpHz,b.fwHz-a.fwHz]))<0.01, ...
    '载频修正后角度比为 %.5f、%.5f，频率变化为 %.5g、%.5g Hz。', ...
    ratios(1),ratios(2),b.fpHz-a.fpHz,b.fwHz-a.fwHz);

% 单帧也应记录实际波长。容差内保留显式波长，超出容差必须拒绝。
short.hrrpFrames = data.hrrpFrames(1);
legacyOpts.idCfg.lambdaM = lambdaM;
manual = md_zt_eval_measured_session(short,legacyOpts);
assert(manual.sessionInfo.dopplerCarrierHz==12e9 && manual.sessionInfo.dopplerLambdaM==lambdaM);
opts.idCfg.lambdaM = lambdaM*(1+5e-10);
matched = md_zt_eval_measured_session(short,opts);
assert(matched.sessionInfo.dopplerLambdaM==opts.idCfg.lambdaM && ...
    matched.sessionInfo.dopplerCarrierHz==w.propagationSpeed/opts.idCfg.lambdaM);
opts.idCfg.lambdaM = lambdaM*(1+2e-9);
try
    md_zt_eval_measured_session(short,opts);
    error('Test:MissingError','应拒绝冲突的多普勒载频与波长。');
catch ex
    if ~strcmp(ex.identifier,'MD_ZT:DopplerCarrierConflict'), rethrow(ex); end
end
for invalid = {0,-1,NaN,Inf,[12e9,15e9],12e9+1i,"12e9"}
    try
        md_zt_eval_measured_session(short,struct('dopplerCarrierHz',invalid{1}));
        error('Test:MissingError','应拒绝非法的多普勒载频。');
    catch ex
        if ~contains(ex.message,'dopplerCarrierHz'), rethrow(ex); end
    end
end
end

function check_adc_delay(board)
%CHECK_ADC_DELAY 验证模式 A 公共窗延时补偿消除整数步进切换处的多普勒阶跃。
% 功能说明：合成带公共延时的纯进动 HRRP，在锥尖等频的相邻帧切换步进，
%   在 MODEL_CA 下对比公共延时补偿前后的阶跃，核验 G6 位移、先验搜索门和识别结果。
% 输入参数：board 为 1×1 struct，含板端 ISAR 波形。
% 输出参数：无，频率、距离门、模式或延时记录不符时断言失败。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
p.cropWindowMode = "FIXED_FIRST_PULSE";
m = (0:w.Na-1).';
local = m*w.Ta;
t = (0:19).'/10;
a = -40;
v0 = 3612.5;
rec = struct('t',t,'rangeM',10050+v0*t+0.5*a*t.^2,'velocityMps',v0+a*t,'mode',"measured");
step = round(2*rec.velocityMps*w.Ta/w.propagationSpeed*p.loQuantizationHz);
cfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
tipHz = isar_tip_motion_doppler(t,[1.05,8,0,1,-pi/8,0],cfg);
% 1.25 s 时速度跨过 9.5 tick/脉冲，恰逢进动多普勒极大值。
k0 = find(step(1:end-1)==10 & step(2:end)==9);
assert(isscalar(k0) && abs(tipHz(k0+1)-tipHz(k0))<1e-10);
maxShift = zeros(size(t));
tipBin = zeros(size(t));
for k = 1:numel(t)
    prior = isar_cone_processing_prior(rec,k,a,20e6,w);
    init = round(prior.loStartSec*p.loQuantizationHz)-38;
    prior.loStartSecPerPulse = (init+m*step(k))/p.loQuantizationHz;
    prior.tauTxSec = 0.50e-6;
    prior.tauRefSec = 95e-9+prior.tauTxSec;
    % 逐脉冲查询共享模型的绝对整数门，评估时不提供 G6 位移。
    one = prior;
    bins = zeros(w.Na,1);
    for j = 1:w.Na
        one.loStartSecPerPulse = prior.loStartSecPerPulse(j);
        gate = isarpath_prior_phase(w,one,t(k)+local(j),p,0,"MODEL_CA",1);
        bins(j) = round(gate.fixedGateOffsetHz/p.frequencyBinSpacingHz);
    end
    shifts = bins-bins(1);
    maxShift(k) = max(abs(shifts));
    ref = isarpath_prior_phase(w,prior,t(k)+local,p,shifts,"MODEL_CA");
    centre = floor(p.hrrfBins/2)+1+round(ref.fixedGateOffsetHz/p.frequencyBinSpacingHz);
    tipBin(k) = centre-35;
    iq = zeros(w.Na,p.hrrfBins);
    iq(:,centre) = 8*conj(ref.phaseCorrection);
    iq(:,tipBin(k)) = conj(ref.phaseCorrection).*exp(2i*pi*tipHz(k)*local);
    data.hrrpFrames(k) = struct('iq',iq,'epochSec',t(k),'cpi',k,'rangeM',rec.rangeM(k), ...
        'velocityMps',rec.velocityMps(k),'lo_offset_us',-0.095,'lo_init_ticks_10',[init,zeros(1,9)], ...
        'lo_step_ticks_10',[step(k),zeros(1,9)]);
end

% 两组使用同一批 HRRP 和相同的距离拟合，仅改变公共窗延时。
opts = struct('phaseCompensationMode',"MODEL_CA",'adcDelayUs',0, ...
    'tipGateSearchBoundsM',[-37.25,-32.75]*p.rangeBinSpacingM);
control = md_zt_eval_measured_session(data,opts);
rawJumpHz = abs(diff(control.perTarget.tracksHz(k0:k0+1)));
assert(rawJumpHz>50,'未补偿公共窗延时的阶跃仅为 %.4g Hz。',rawJumpHz);

opts.adcDelayUs = single(0.50);
result = md_zt_eval_measured_session(data,opts);
tr = result.perTarget;
meta = tr.frameMetadata;
assert(isa(result.sessionInfo.adcDelayUs,'double') && result.sessionInfo.adcDelayUs==0.50);
assert(all(meta.loSource=="manifest_step2x10" & meta.loTrackingMode=="MOVING_QUANTIZED_400MHZ" & ...
    meta.cropWindowMode=="FIXED_FIRST_PULSE" & ...
    abs(meta.tauRefSec-95e-9)<1e-20 & meta.rcmcShiftSource=="model_fixed_crop"));
assert(isequal(meta.rcmcMaxAbsShiftBins,maxShift) && all(meta.tipGateHit) && ...
    isequal(meta.tipRangeBin,tipBin) && isequal(meta.tipGateSearchBins,tipBin+[-2,2]));
jumpHz = abs(diff(tr.tracksHz(k0:k0+1)));
rmsHz = sqrt(mean((tr.tracksHz-tipHz).^2));
assert(jumpHz<0.05 && rmsHz<0.05 && tr.identification.model=="H1", ...
    '补偿后阶跃 %.4g Hz，锥尖 RMS %.4g Hz，模式 %s。',jumpHz,rmsHz,tr.identification.model);

% 无步进表的固定本振配随动截窗不加公共延时。若误加到回波，-18 MHz 会翻为正拍频。
f = struct('rangeM',9000,'velocityMps',0,'cpi',1,'epochSec',0,'iq',zeros(w.Na,p.hrrfBins));
f.iq(:,658) = 1;
opts.frequencyBiasHz = -18e6;
baseline = md_zt_eval_measured_session(struct('hrrpFrames',f),rmfield(opts,'adcDelayUs'));
legacy = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
assert(baseline.sessionInfo.adcDelayUs==0 && isequal(baseline.perTarget.tracksHz,legacy.perTarget.tracksHz));
assert(isequal(legacy.perTarget.frameMetadata.tipGateSearchBins,[656,660]) && ...
    legacy.perTarget.tipRangeBin==658 && abs(legacy.perTarget.tracksHz)<0.05);
fprintf('Mode A 0.50 us, step 10 -> 9: %.4g -> %.4g Hz, RMS %.4g Hz, mode %s\n', ...
    rawJumpHz,jumpHz,rmsHz,tr.identification.model);
end

function check_range_fit_guards(frame)
%CHECK_RANGE_FIT_GUARDS 检查短序列的离群检测、小噪声及病态时间轴回退。
% 功能说明：只用一幅 HRRP 关联多条 count 记录，比较默认拟合和显式 OLS。
% 输入参数：frame 为 1×1 struct，单目标实测帧。
% 输出参数：无，拟合值或门内频率不一致时断言失败。
data.hrrpFrames = frame;
opts = struct('useFittedVelocityPrior',true,'frequencyBiasHz',-18e6,'rcmcSearchRadiusBins',0);
olsOpts = opts;
olsOpts.rangeFitMethod = 'ols';
for stepSec = [0.05,2e-4]
    t = (0:15).'*stepSec;
    r = frame.rangeM-310*t+4*t.^2+0.02*randn(RandStream('mt19937ar','Seed',31),size(t));
    if stepSec<1e-3, r(8) = r(8)+3; end
    data.rvMeasurements = struct('epochSec',t,'rangeM',r,'velocityMps',-310+8*t);
    result = md_zt_eval_measured_session(data,opts);
    ols = md_zt_eval_measured_session(data,olsOpts);
    assert(result.perTarget.rangeFitInlierCount==numel(t) && ...
        isequaln(result.summaryTable,ols.summaryTable) && isequal(result.perTarget.tracksHz,ols.perTarget.tracksHz));
end
% 16 帧时首帧和中间帧的反向离群会抬高残差尺度，普通 3 倍尺度检测漏判。
t = (0:15).'*0.1;
r = frame.rangeM-310*t+4*t.^2;
r([1,9]) = r([1,9])+[5;-3];
data.rvMeasurements = struct('epochSec',t,'rangeM',r,'velocityMps',-310+8*t);
result = md_zt_eval_measured_session(data,opts);
assert(result.perTarget.rangeFitInlierCount==14 && abs(result.perTarget.aHat-8)<0.2);
opts.rangeFitMethod = "unknown";
try
    md_zt_eval_measured_session(data,opts);
catch ex
    assert(strcmp(ex.identifier,'MD_ZT:Mode') && contains(ex.message,'rangeFitMethod'));
    return
end
error('Test:MissingError','应拒绝未知的距离拟合方法。');
end

function check_cycle_boundaries()
%CHECK_CYCLE_BOUNDARIES 检查回卷判别、丢帧和重叠去重。
% 功能说明：用十目标双向速度和末帧静止的单目标覆盖中位数退化情形。
% 输入参数：无。
% 输出参数：无，失败时抛出断言。
o = struct('epochStepSec',0.2);
v = [-50:-10:-90,50:10:90];
for k = 1:11
    f(k) = struct('frameId',k-1,'cpi',100+k,'rangesM',2000*(1:10)+v*(k-1)*0.2, ...
        'velsMps',v,'loError',false,'hasCompleteCpi',true); %#ok<AGROW>
end
[u,c] = md_zt_unwrap_cyclic_frames(f,o);
assert(~c.detected && ~c.isCyclicShifted && c.numWraps==0 && u.firstIdx==1 && u.lastIdx==11);
assert(~any(u.wrapMismatched) && isequal(u.isarIndices,(1:11).'));
check_cycle_gaps(f,o);
overlap = f([8:11,1:9]);
overlap(5).rangesM(3) = [];
overlap(5).velsMps(3) = [];
overlap(7).rangesM(6) = NaN;
overlap(7).velsMps(6) = NaN;
[u,c] = md_zt_unwrap_cyclic_frames(overlap,o);
assert(c.cycleLength==11 && isequal(c.selectedFrameIds,(0:10).') && ...
    isequal(find(u.wrapMismatched),5) && numel(c.selectedCpis)==10);
% 两个内部周期各有一处缺损，第一段丢整帧，第二段只有 HRRP 不完整。
multi = f([10:11,1:4,6:11,1:11,1:2]);
multi(20).hasCompleteCpi = false;
[u,c] = md_zt_unwrap_cyclic_frames(multi,o);
assert(c.numCompleteCycles==2 && c.selectedCycleIndex==2 && c.cycleLength==11);
assert(numel(u.rvIndices)==11 && numel(u.isarIndices)==9 && ~ismember(20,u.isarIndices));
multi(19).loError = true;
[u,c] = md_zt_unwrap_cyclic_frames(multi,o);
assert(c.selectedCycleIndex==1 && max(abs(u.rvEpochsSec-[0:3,5:10].'*0.2))<1e-12);
o.strategy = 'merge_cycles';
[u,c] = md_zt_unwrap_cyclic_frames(multi,o);
assert(isempty(c.selectedCycleIndex) && isequal(c.selectedFrameIds,(0:10).') && ...
    numel(u.isarIndices)==10 && ~any(u.wrapMismatched(u.isarIndices)));
for k = 1:11
    t = 0.2*(k-1);
    f(k).rangesM = 8000+20*t-5*t^2;
    f(k).velsMps = 20-10*t;
end
[~,c] = md_zt_unwrap_cyclic_frames(f([8:11,1:7]),o);
assert(c.numWraps==1 && c.wrapAfterIndices==4 && c.firstFrameId==0 && c.lastFrameId==10);
% 两个目标的中位预测位移和实际位移在回卷处同号，但各目标都在反向跳变。
for k = 1:11
    t = (k-1)*o.epochStepSec;
    f(k).rangesM = [2000-50*t-t^2,4000+53*t];
    f(k).velsMps = [-50-2*t,53];
end
[u,c] = md_zt_unwrap_cyclic_frames(f([8:11,1:7]),o);
assert(c.numWraps==1 && c.wrapAfterIndices==4 && c.cycleLength==11 && ...
    isequal(c.selectedFrameIds,(0:10).') && isequal(find(u.wrapMismatched),5));

% 零宽门内只有静止参照物时，仍要用运动目标判别回卷。
o.associationGateM = 0;
for k = 1:4
    f(k).rangesM = [2000,4000+20*(k-1)];
    f(k).velsMps = [0,100];
end
[u,c] = md_zt_unwrap_cyclic_frames(f([3 4 1 2]),o);
assert(c.cycleLength==4 && isequal(c.wrapAfterIndices,2) && isequal(u.rvIndices,[3;4;1;2]));
% 单目标从 1 m/s 减至 -5 m/s，位移反向但梯形积分恰为一步。
f(1).rangesM = 4000; f(1).velsMps = 1;
f(2).rangesM = 3999.6; f(2).velsMps = -5;
[u,c] = md_zt_unwrap_cyclic_frames(f(1:2),o);
assert(~c.detected && isequal(u.rvEpochsSec,[0;0.2]));
end

function test_equal_count_dropouts(~)
%TEST_EQUAL_COUNT_DROPOUTS 验证 Batch 2 同为八目标、漏检槽不同的正向帧。
% 功能说明：代入 82698、82699 的实板距离，检查六帧循环的唯一回卷与相位。
% 输入参数：框架传入的标量 FunctionTestCase。
% 输出参数：无，失败时抛出断言。
f = dual_cluster_frames([9 10 5 6 7 8],82695);
f(4).rangesM = [12194 13718 18288 116313 117836 119360 120884 122408];
f(4).velsMps = f(4).velsMps([1 2 5:10]);
f(5).rangesM = [12531 14058 15586 18641 116670 118198 119726 122782];
f(5).velsMps = f(5).velsMps([1:3 5:8 10]);
o = struct('epochStepSec',0.1);
[u,c] = md_zt_unwrap_cyclic_frames(f,o);
assert(c.cycleLength==6 && isequal(c.wrapAfterIndices,2) && isequal(find(u.wrapMismatched),3));
assert(isequal(u.rvIndices,[3:6 1:2].') && isequal(u.rvEpochsSec,(0:5).'*0.1));

% 跳过 0.7 s 且两端漏检槽不同，必须保留一个空历元。
gap = f([4 6]);
gap(2).rangesM([4 9]) = [];
gap(2).velsMps([4 9]) = [];
[u,c] = md_zt_unwrap_cyclic_frames(gap,o);
assert(~c.detected && c.cycleLength==3 && isequal(u.rvEpochsSec,[0;0.2]));

% 只保留一条真实公共轨迹，其余观测分属不同簇，不能强行按位置补齐。
f(4).rangesM = f(4).rangesM(5:8);
f(4).velsMps = f(4).velsMps(5:8);
f(5).rangesM = f(5).rangesM([1:3 8]);
f(5).velsMps = f(5).velsMps([1:3 8]);
[u,c] = md_zt_unwrap_cyclic_frames(f(4:5),o);
assert(~c.detected && isequal(u.rvEpochsSec,[0;0.1]));
end

function test_dense_cluster_wraps(~)
%TEST_DENSE_CLUSTER_WRAPS 验证 Batch 4 的四帧双簇回卷和跨目标误配防护。
% 功能说明：默认 500 m 关联门下，每次 1.8 s 到 1.5 s 均为八对九目标。
% 输入参数：框架传入的标量 FunctionTestCase。
% 输出参数：无，失败时抛出断言。
ticks = repmat([17 18 15 16],1,3);
f = dual_cluster_frames(ticks,1);
for k = find(ticks==18 | ticks==15)
    missing = 5;
    if ticks(k)==18, missing = [5 6]; end
    f(k).rangesM(missing) = [];
    f(k).velsMps(missing) = [];
end
o = struct('epochStepSec',0.1);
[u,c] = md_zt_unwrap_cyclic_frames(f,o);
assert(c.cycleLength==4 && isequal(c.wrapAfterIndices,[2;6;10]));
assert(isequal(find(u.wrapMismatched),[3;7;11]) && isequal(u.rvIndices,(7:10).') && ...
    isequal(u.rvEpochsSec,(0:3).'*0.1) && isequal(u.isarIndices,(8:10).'));

% 将一个相邻目标移至预测点附近，孤立的门内命中不能掩盖其余目标的回卷。
f(3).rangesM(2) = f(2).rangesM(1)+f(2).velsMps(1)*o.epochStepSec;
[~,c] = md_zt_unwrap_cyclic_frames(f,o);
assert(c.cycleLength==4 && isequal(c.wrapAfterIndices,[2;6;10]));
end

function f = dual_cluster_frames(ticks,firstId)
%DUAL_CLUSTER_FRAMES 构造簇内间距 1500 m 的十目标匀加速观测。
% 功能说明：用实板场景的径向运动参数和约 90 m 的公共测距偏置生成基准帧。
% 输入参数：ticks 为 1×N double 历元编号（步长 0.1 s），firstId 为起始帧号。
% 输出参数：f 为 N×1 struct，含帧号、CPI、距离 (m) 和径向速度 (m/s)。
range0M = [10050:1500:16050 114050:1500:120050]+90;
vel0Mps = [3468 3505.78 3543.56 3581.33 3619.11 3656.89 3694.67 3732.44 3770.22 3808];
accelMps2 = [-150 -145 -140 -135 -130 -125 -120 -115 -110 -101];
f = repmat(struct('frameId',0,'cpi',0,'rangesM',[],'velsMps',[]),numel(ticks),1);
for k = 1:numel(ticks)
    t = ticks(k)*0.1;
    f(k).frameId = firstId+k-1;
    f(k).cpi = k;
    f(k).rangesM = range0M+vel0Mps*t+0.5*accelMps2*t^2;
    f(k).velsMps = vel0Mps+accelMps2*t;
end
end

function check_cycle_gaps(f,o)
%CHECK_CYCLE_GAPS 验证整帧丢失、回卷边界缺测和部分采集。
% 功能说明：帧号标记真实零基相位，逐项核对解卷后的慢时间和可成像掩码。
% 输入参数：f 为一个 11 帧的完整周期，o 为带 epochStepSec (s) 的选项。
% 输出参数：无，失败时抛出断言。
dt = o.epochStepSec;
[u,c] = md_zt_unwrap_cyclic_frames(f([1:4,6:11]),o);
assert(~c.detected && c.cycleLength==11 && c.numCompleteCycles==0 && ...
    isequal(u.rvEpochsSec,[0:3,5:10].'*dt) && isequal(u.isarEpochsSec,u.rvEpochsSec));
known = o;
known.expectedCycleLength = 11;
[u,c] = md_zt_unwrap_cyclic_frames(f(1:4),known);
assert(~c.isCyclicShifted && c.cycleLength==11 && c.numCompleteCycles==0 && ...
    isequal(u.rvEpochsSec,(0:3).'*dt));
for missing = [0,10]
    partial = setdiff(0:10,missing);
    multi = f([8:11,1:11,partial+1,1:3]);
    % 强制第二个内部周期胜出。两个跨度分别是 11 和 10，缺首和缺尾的相位不同。
    [multi(6:7).loError] = deal(true);
    for opts = {o,known}
        [u,c] = md_zt_unwrap_cyclic_frames(multi,opts{1});
        assert(c.cycleLength==11 && c.selectedCycleIndex==2 && ...
            isequal(c.selectedFrameIds,partial.') && isequal(u.rvEpochsSec,partial.'*dt) && ...
            isequal(u.isarEpochsSec,partial(2:end).'*dt));
    end
end
% 第一段末帧的测距偏差让跨界步数接近 -9，两段完整周期仍都应从 E0 开始。
noisy = f([8:11,1:11,1:11,1:3]);
noisy(15).rangesM = noisy(15).rangesM-0.9*dt*noisy(15).velsMps;
[u,c] = md_zt_unwrap_cyclic_frames(noisy,known);
assert(c.cycleLength==11 && c.selectedCycleIndex==2 && isequal(u.rvEpochsSec,(0:10).'*dt));
% 单次前向位移异常使第三个内部跨度虚增到 12，不能压过两个 11 的众数。
outlier = f([8:11,1:11,1:11,1:11,1:3]);
outlier(30).rangesM = outlier(30).rangesM+0.9*dt*outlier(30).velsMps;
[u,c] = md_zt_unwrap_cyclic_frames(outlier,o);
assert(c.cycleLength==11 && c.selectedCycleIndex==2 && isequal(u.rvEpochsSec,(0:10).'*dt));
% 首段缺末帧，靠后续完整周期校准。只让首段 E9 可成像，验证没有错放到 E10。
early = f([8:10,1:11,1:3]);
early(13).loError = true;
known.strategy = 'merge_cycles';
[u,c] = md_zt_unwrap_cyclic_frames(early,known);
assert(isequal(c.selectedFrameIds,(0:10).') && u.frameIndices(10)==3 && u.frameIndices(11)==14);
% 回卷落在 E10 与 E1 之间，E0 无 RV，两个可能错配的 CPI 均不可用于成像。
gap = f([8:11,1:7]);
gap(5).rangesM = [];
gap(5).velsMps = [];
[u,c] = md_zt_unwrap_cyclic_frames(gap,o);
assert(c.wrapAfterIndices==4 && c.cycleLength==11 && isequal(find(u.wrapMismatched),[5;6]) && ...
    isequal(u.rvEpochsSec,(1:10).'*dt) && isequal(u.isarEpochsSec,(2:10).'*dt));
end

function check_cyclic_fallbacks(tmp)
%CHECK_CYCLIC_FALLBACKS 检查无 count 的 BIN 和跨周期重复时间的内存输入。
% 功能说明：比较自动模式与默认模式，校验缺 BIN、LO 失败和 RV 独立计时。
% 输入参数：tmp 为临时根目录。
% 输出参数：无，失败时抛出断言。
folder = fullfile(tmp,'cyclic_bins');
mkdir(folder);
phase = [3;4;0;1;2];
iq = zeros(32,1024);
iq(:,513) = 1;
for k = 1:numel(phase)
    write_bin(fullfile(folder,sprintf('cpi_%d.bin',k)),k,32*[9000+10*phase(k),50],iq);
end
o = struct('cyclicMode','auto','cyclicEpochStepSec',0.2);
bare = md_zt_eval_measured_session(folder,o);
assert(bare.cyclicInfo.applied && bare.cyclicInfo.cycleLength==5 && ...
    isequal(bare.perTarget.cpi,[4;5;1;2]) && ~any(bare.perTarget.fitRecord.isCount));
frames = bare.sessionInfo.hrrpFrames(1:2);
mem = struct('hrrpFrames',frames);
logText = evalc('automatic = md_zt_eval_measured_session(mem,o);');
legacy = md_zt_eval_measured_session(mem);
assert(~automatic.cyclicInfo.applied && ~contains(logText,'RV 循环') && ~isfield(legacy,'cyclicInfo') && ...
    isequaln(automatic.summaryTable,legacy.summaryTable));
gap = rmfield(frames,'epochSec');
gap(2).rangeM = gap(1).rangeM+2*gap(1).velocityMps*o.cyclicEpochStepSec;
untimed = md_zt_eval_measured_session(struct('hrrpFrames',gap),o);
assert(~untimed.cyclicInfo.applied && untimed.cyclicInfo.cycleLength==3 && ...
    isequal(untimed.perTarget.tFrames,[0;0.4]));

% 唯一出现槽 7 的帧被判为回卷错配，不应要求保留不存在的航迹。
allFrames = repmat(frames(1),5,1);
for k = 1:5
    allFrames(k).cpi = k;
    allFrames(k).rangeM = 9000+10*phase(k);
end
allFrames(3).targetId = 7;
o.targetIds = 'auto';
kept = md_zt_eval_measured_session(struct('hrrpFrames',allFrames),o);
assert(isequal(kept.summaryTable.targetIndex,0) && isequal(kept.perTarget.cpi,[4;5;1;2]));
% 旧目标消失，远处新目标复用同一槽号。自动选择必须包含关联后新分配的编号。
mem.hrrpFrames(2).rangeM = 17000;
for choice = {'auto',[]}
    reused = md_zt_eval_measured_session(mem,struct('targetIds',choice{1}));
    assert(isequal(reused.summaryTable.targetIndex,[0;1]) && ...
        isequal([reused.perTarget.targetId],[0,0]) && isequal([reused.perTarget.cpi],[frames.cpi]));
end
for choice = {[0,0],2}
    rejected = false;
    try
        md_zt_eval_measured_session(mem,struct('targetIds',choice{1}));
    catch ex
        if ~strcmp(ex.identifier,'MD_ZT:TargetIds'), rethrow(ex); end
        rejected = true;
    end
    assert(rejected,'应拒绝重复或未关联的显式航迹号。');
end

% 两个完整周期。第二个周期缺一帧 BIN，故选第一个，即使它有一次 LO 失败。
t = repmat((0:4).'*0.2,2,1);
rv = struct('epochSec',t,'rangeM',9000+50*t+5*t.^2,'velocityMps',50+10*t,'frameId',(1:10).');
frames = repmat(struct('iq',iq,'cpi',0,'rangeM',0,'velocityMps',0,'loError',false),9,1);
for k = 1:numel(frames)
    frames(k).cpi = k;
    frames(k).rangeM = rv.rangeM(k);
    frames(k).velocityMps = rv.velocityMps(k);
end
frames(3).loError = true;
mem = struct('hrrpFrames',frames,'rvMeasurements',rv);
first = md_zt_eval_measured_session(mem,o);
assert(first.cyclicInfo.selectedCycleIndex==1 && isequal(first.perTarget.cpi,[1;2;4;5]));
assert(height(first.perTarget.fitRecord)==5 && all(first.perTarget.fitRecord.isCount) && ...
    abs(first.perTarget.aHat-10)<1e-8);
end

function check_cyclic_sessions(tmp,board)
%CHECK_CYCLIC_SESSIONS 检查循环播放时实测入口的历元、加速度和 H1 判决。
% 功能说明：分别写入单周期、带本振错误的 28 帧采集和三目标负速度采集。
% 输入参数：tmp 为临时根目录，board 为板端配置结构。
% 输出参数：无，失败时抛出断言。
for test = 1:3
    phase = [7:10,0:6];
    motion = [10050,85,6.25];
    bad = [];
    opts = struct('cyclicMode','force','cyclicEpochStepSec',0.2,'targetIds','auto', ...
        'frequencyBiasHz',20e6,'tipGateSearchBoundsM',[-0.3,0.3]);
    if test==2
        phase = mod(7:34,11);
        bad = 8;
        opts.cyclicMode = 'auto';
        opts.expectedCycleLength = 11;
    elseif test==3
        motion = [9100,-80,-6.25;13300,-115,12.5;17750,-190,-18.75];
        opts.targetIds = [];
        opts.cyclicEpochStepSec = [];
    end
    folder = fullfile(tmp,sprintf('cyclic_%d',test));
    mkdir(folder);
    wire = (301:300+numel(phase)).';
    opts.hrrpFrameIds = wire;
    delay = board.rv.Na*board.rv.Ta;
    if test==3
        schedule = struct('epochs',(0:10)*0.2,'first_frame_id',wire(1), ...
            'isar_delay_s',delay,'rv_ref_offset_s',0);
        writelines(string(jsonencode(schedule)),fullfile(folder,'epoch_schedule.json'));
    end
    [opts.rcmcShifts,tipHz] = write_cyclic_capture(folder,board,phase,wire,motion,bad);
    result = md_zt_eval_measured_session(folder,opts);
    c = result.cyclicInfo;
    assert(c.detected && c.isCyclicShifted && c.applied && c.strategy=="best_cycle" && c.cycleLength==11);
    if test==2
        expected = (16:26).';
        assert(c.numCompleteCycles==2 && c.selectedCycleIndex==2 && ...
            isequal(c.wrapAfterIndices,[4;15;26]) && isequal(c.excludedWrapFrameIds,wire([5;16;27])));
    else
        expected = [5:11,1:4].';
        assert(c.numWraps==1 && c.wrapAfterIndices==4 && c.excludedWrapFrameIds==wire(5));
    end
    assert(c.firstFrameId==wire(expected(1)) && c.lastFrameId==wire(expected(end)));
    assert(isequal(c.selectedFrameIds,wire(expected)) && isequal(c.selectedCpis,wire(expected(2:end))+500));
    assert(isequal(c.excludedWrapCpis,c.excludedWrapFrameIds+500) && ...
        isequal(result.sessionInfo.captureIndex.cpi,c.selectedCpis));
    t = (0:10).'*0.2;
    assert(max(abs(c.rvEpochsSec-t))<1e-12 && max(abs(c.isarEpochsSec-t(2:end)-delay))<1e-12);
    T = result.summaryTable;
    assert(isequal(T.targetIndex,(0:size(motion,1)-1).') && all(T.numFrames==10));
    assert(all(T.status=="OK" & T.selectedMode=="H1") && max(abs(T.fittedAccelMps2-motion(:,3)))<1e-8);
    for j = 1:height(T)
        tr = result.perTarget(j);
        assert(all(tr.fitRecord.isCount) && height(tr.fitRecord)==11 && max(abs(tr.fitRecord.epochSec-t))<1e-12);
        assert(isequal(tr.cpi,c.selectedCpis) && all(tr.frameMetadata.tipGateHit) && ...
            max(abs(tr.tracksHz-tipHz(2:end)))<0.1);
        assert(max(abs(tr.fitRecord.velocityMps-motion(j,2)-motion(j,3)*t))<1e-10);
    end
end
end

function [shifts,tipHz] = write_cyclic_capture(folder,board,phase,wire,motion,bad)
%WRITE_CYCLIC_CAPTURE 生成带独立 count 与本振错误标志的循环回放文件。
% 功能说明：共享相位模型调制门内谱线，回卷时只污染 HRRP，保留真实 RV。
% 输入参数：folder 为临时目录，board 为板端配置，phase、wire 为历元和帧号，
%   motion 每行给出初距 (m)、初速 (m/s)、加速度 (m/s²)，bad 为 LO 错误下标。
% 输出参数：shifts 为逐帧 RCMC 位移 cell (bin)，tipHz 为 11×1 锥尖谱线频率。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
delay = board.rv.Na*board.rv.Ta;
local = (0:w.Na-1).'*w.Ta;
cfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
tipHz = isar_tip_motion_doppler((0:10).'*0.2+delay,[1,8,0,1,0,0],cfg);
stream = RandStream('mt19937ar','Seed',29);
tones = tipHz+0.015*randn(stream,size(tipHz));
shifts = cell(numel(wire),1);
lines = strings(size(wire));
[fid,msg] = fopen(fullfile(folder,'rv_frames.csv'),'w','n','UTF-8');
assert(fid>=0,'%s',msg);
guard = onCleanup(@() fclose(fid));
fprintf(fid,'rx_unix_ns,frame_id,sequence,proc_latency_cycles,proc_latency_us,target_index,range_m,vel_mps,r_q5,v_q5\n');
for k = 1:numel(wire)
    time = phase(k)*0.2;
    a = motion(:,3);
    r = motion(:,1)+motion(:,2)*time+0.5*a*time^2;
    v = motion(:,2)+a*time;
    q = extrapolate([r,v],delay);
    iq = complex(zeros(w.Na,p.hrrfBins,numel(r)));
    shifts{k} = repmat(mod((0:w.Na-1).'+k,4),1,numel(r));
    for j = 1:numel(r)
        fprintf(fid,'%d,%d,%d,2400,12,%d,%.12g,%.12g,%d,%d\n', ...
            k*33000000,wire(k),k,j-1,r(j),v(j),round(32*r(j)),round(32*v(j)));
        rec = struct('t',time+delay,'rangeM',q(j,1)/32,'velocityMps',q(j,2)/32,'mode',"measured");
        prior = isar_cone_processing_prior(rec,1,a(j),20e6,w);
        ref = isarpath_prior_phase(w,prior,rec.t+local,p,shifts{k}(:,j),"MODEL_CA");
        centre = floor(p.hrrfBins/2)+1+round(ref.fixedGateOffsetHz/p.frequencyBinSpacingHz);
        iq(:,centre,j) = exp(2j*pi*tones(phase(k)+1)*local).*conj(ref.phaseCorrection);
    end
    if phase(k)==0 || ismember(k,bad)
        iq = randn(stream,size(iq))+1j*randn(stream,size(iq));
    end
    if phase(k)==0
        % 错配的描述符仍从 E10 匀速外推，只有 CSV 中的 E0 是真实首帧。
        previous = [motion(:,1)+2*motion(:,2)+2*a,motion(:,2)+2*a];
        q = extrapolate(previous,0.2+delay);
    end
    write_bin(fullfile(folder,sprintf('cpi_%04d.bin',k)),wire(k)+500,q,round(iq*2^20));
    entry = struct('rv_frame_id',wire(k)-1,'hrrp_frame_id',wire(k),'dt_sec',0.2+delay,'status',"sent");
    if ismember(k,bad), entry.status = "lo_error"; end
    lines(k) = jsonencode(entry);
end
writelines(lines,fullfile(folder,'frame_manifest.jsonl'),'Encoding','UTF-8');
end

function check_step2x10_tip_gate(tmp,board)
%CHECK_STEP2X10_TIP_GATE 验证模式 A 会话和两个独立对照。
% 功能说明：写入 16 帧换槽 HRRP 及倒序 relay 清单，检验补偿、距离门和盲识别。
% 输入参数：tmp 为临时根目录，board 为板端配置结构。
% 输出参数：无，失败时抛出断言。
folder = fullfile(tmp,'step2x10');
mkdir(folder);
% 合成板内已对齐的 HRRP。相位由共享模型正向调制，谱线、槽序、整数表独立指定。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
p.timeWindowMode = "MOVING_PULSE";
p.cropWindowMode = "FIXED_FIRST_PULSE";
clockHz = 400e6;
bias = [18e6;45e6];
t = (0:15).'/4;
m = (0:w.Na-1).';
local = m*w.Ta;
a = -24;
idCfg = isar_tip_motion_cfg(struct('lambdaM',2*w.propagationSpeed/(w.fL+w.fH), ...
    'dwellSec',w.Na*w.Ta,'prfHz',1/w.Ta));
theta = [1,8,0,1,0,0];
tipHz = isar_tip_motion_doppler(t,theta,idCfg);
tipM = isar_tip_motion_kinematics(t,1,8,0,1,0,0,idCfg);
toneHz = tipHz + 0.02*randn(RandStream('mt19937ar','Seed',29),size(t));
tipBin = zeros(size(t));
tailBin = zeros(size(t));
slot = zeros(size(t));
g2 = zeros(size(t));
expectSearch = zeros(numel(t),2);
expectedStarts = cell(size(t));
shifts = cell(size(t));
lines = strings(size(t));
wireIds = mod(2^32-3+(0:numel(t)-1).',2^32);
for k = 1:numel(t)
    order = slot_order(k);
    s = find(order==1);
    slot(k) = s-1;
    r = [9000.0625-240*t(k)+0.5*a*t(k)^2;17000+300*t(k)];
    v = [-240+a*t(k);300];
    r = r(order); v = v(order);
    scalar = 2*r/w.propagationSpeed - bias/w.kr;
    init = round(scalar*clockHz);
    step = round(2*v*w.Ta/w.propagationSpeed*clockHz);
    assert(step(s)<0 && step(3-s)>0);
    g2(k) = scalar(s);
    prior = struct('epochSec',t(k),'rangeM',r(s),'velocityMps',v(s),'accelerationMps2',a, ...
        'beatOffsetHz',bias(s),'loStartSec',g2(k));
    prior.loStartSecPerPulse = (init(s)+m*step(s))/clockHz;
    assert(any(round((g2(k)+2*v(s)*local/w.propagationSpeed)*clockHz) ~= init(s)+m*step(s)));
    expectedStarts{k} = prior.loStartSecPerPulse;
    shifts{k} = zeros(w.Na,2);
    shifts{k}(:,s) = round(w.kr/p.frequencyBinSpacingHz * ...
        (2*(v(s)*local+0.5*a*local.^2)/w.propagationSpeed-m*step(s)/clockHz));
    ref = isarpath_prior_phase(w,prior,t(k)+local,p,shifts{k}(:,s),"MODEL_CA");
    centre = floor(p.hrrfBins/2)+1+round(ref.fixedGateOffsetHz/p.frequencyBinSpacingHz);
    expectSearch(k,:) = centre+[-46 -28];
    tipBin(k) = centre+round(tipM(k)/p.rangeBinSpacingM);
    tailBin(k) = centre+2;
    tip = exp(2j*pi*toneHz(k)*local).*conj(ref.phaseCorrection);
    tail = exp(2j*pi*140*local).*conj(ref.phaseCorrection);
    iq = complex(zeros(w.Na,p.hrrfBins,2));
    iq(:,tipBin(k),s) = tip;
    iq(:,tailBin(k),s) = 8*tail;
    iq(:,expectSearch(k,2)+1,s) = 3*tail; % 门边紧邻的锥底泄漏
    iq(:,513,3-s) = 1;
    write_bin(fullfile(folder,sprintf('cpi_%04d.bin',k)),600+k,32*[r,v],round(iq*2^20));
    row = struct('rv_frame_id',mod(wireIds(k)-1,2^32),'hrrp_frame_id',wireIds(k), ...
        'dt_sec',0.25,'lo_init_ticks_10',[init(:);(360000:-40000:80000).'], ...
        'lo_step_ticks_10',[step(:);zeros(8,1)],'lo_active_targets',2,'lo_parked_slots',2:9);
    % 独立参考信号不含硬件偏置。前 12 帧的清单初值含 -38 tick，其余沿用旧格式。
    if k<=12
        row.lo_offset_us = -0.095;
        row.lo_init_ticks_10(1:2) = init(:)-38;
        expectedStarts{k} = (init(s)-38+m*step(s))/clockHz;
    end
    lines(k) = jsonencode(row);
end
% JSON 行倒序、CPI 与线缆号独立，且有效目的帧号跨 uint32 回卷。
writelines(flipud(lines),fullfile(folder,'frame_manifest.jsonl'),'Encoding','UTF-8');
opts = struct('targetIds',0,'hrrpFrameIds',wireIds,'frameEpochsSec',t, ...
    'frequencyBiasHz',bias,'rcmcShifts',{shifts},'gateHalfWidthBins',4, ...
    'tipGateSearchBoundsM',[-46.25 -27.75]*p.rangeBinSpacingM);
res = md_zt_eval_measured_session(folder,opts);
tr = res.perTarget;
meta = tr.frameMetadata;
assert(isequal(tr.targetId,slot) && isequal(meta.descriptorSlot,slot));
assert(all(meta.loSource=="manifest_step2x10" & meta.loTrackingMode=="MOVING_QUANTIZED_400MHZ" & ...
    meta.cropWindowMode=="FIXED_FIRST_PULSE") && isequal(meta.loStartSecPerPulse,expectedStarts));
assert(isequal(meta.loStartSec,g2) && all(abs(g2-cellfun(@(x)x(1),expectedStarts))>1e-10));
assert(all(abs(meta.tauRefSec(1:12)-95e-9)<1e-20) && all(meta.tauRefSec(13:end)==0));
for k = 1:numel(t)
    f = res.sessionInfo.hrrpFrames(k);
    assert(isequal(f.lo_parked_slots(:),(2:9).') && f.lo_active_targets==2 && ...
        isequal(f.slotMetadata.loStartSecPerPulse{slot(k)+1},expectedStarts{k}));
end
assert(all(meta.tipGateHit) && isequal(tr.tipRangeBin,tipBin) && isequal(meta.tipGateSearchBins,expectSearch));
assert(any(tipBin+4>expectSearch(:,2)) && ...
    isequal(meta.tipGateIntegrationBins,[max(tipBin-4,expectSearch(:,1)),min(tipBin+4,expectSearch(:,2))]));
assert(abs(tr.aHat-a)<1e-8 && tr.identification.model=="H1");
err = sqrt(mean((tr.tracksHz-tipHz).^2));
assert(err<0.1,'模式 A 的锥尖轨迹 RMS 误差 %.4g Hz。',err);
offsetErr = sqrt(mean((tr.tracksHz(1:12)-tipHz(1:12)).^2));
assert(offsetErr<0.1);
fprintf('step2x10 (-0.095 us): 12/12 gates hit, RMS %.4g Hz\n',offsetErr);

wide = md_zt_eval_measured_session(folder,rmfield(opts,'tipGateSearchBoundsM'));
assert(isequal(wide.perTarget.tipRangeBin,tailBin) && all(abs(wide.perTarget.tracksHz-140)<0.1) && ...
    sqrt(mean((wide.perTarget.tracksHz-tipHz).^2))>max(50,10*err));
% 保持同一搜索门、RCMC 和固定 G5，仅禁用逐脉冲本振。
opts.loTrackingMode = "FIXED_FIRST_PULSE";
fixed = md_zt_eval_measured_session(folder,opts);
assert(all(fixed.perTarget.frameMetadata.loSource=="scalar_fallback") && ...
    all(fixed.perTarget.frameMetadata.cropWindowMode=="FIXED_FIRST_PULSE") && ...
    isequal(fixed.perTarget.tipRangeBin,tipBin) && ...
    sqrt(mean((fixed.perTarget.tracksHz-tipHz).^2))>max(5,10*err));

% CPI 直接等于清单目的帧号。即使 RV 源行数相等也不能按行错配。
pairDir = fullfile(tmp,'step_pair'); mkdir(pairDir);
pairLines = strings(3,1);
for k = 1:3
    copyfile(fullfile(folder,sprintf('cpi_%04d.bin',k)),pairDir);
    entry = jsondecode(lines(k));
    entry.rv_frame_id = 599+k;
    entry.hrrp_frame_id = 600+k;
    if k==1, entry.lo_parked_slots = [0;entry.lo_parked_slots(:)]; end
    if k==3, entry.lo_error = 'write timeout'; end
    pairLines(k) = jsonencode(entry);
end
writelines(flipud(pairLines),fullfile(pairDir,'frame_manifest.jsonl'),'Encoding','UTF-8');
pairOpts = struct('targetIds',0,'frameEpochsSec',t(1:3),'frequencyBiasHz',bias);
pair = md_zt_eval_measured_session(pairDir,pairOpts);
meta = pair.perTarget.frameMetadata;
assert(~pair.sessionInfo.timing.pairedByIndex && ...
    isequal(meta.loSource,["scalar_fallback";"manifest_step2x10";"scalar_fallback"]) && ...
    isequal(meta.cropWindowMode,["MOVING_VELOCITY";"FIXED_FIRST_PULSE";"MOVING_VELOCITY"]) && ...
    isempty(meta.loStartSecPerPulse{1}) && isequal(meta.loStartSecPerPulse{2},expectedStarts{2}) && ...
    pair.sessionInfo.hrrpFrames(3).loError && isempty(meta.loStartSecPerPulse{3}));
pairOpts.cyclicMode = 'force';
pairOpts.cyclicEpochStepSec = 0.25;
filtered = md_zt_eval_measured_session(pairDir,pairOpts);
assert(isequal(filtered.perTarget.cpi,[601;602]));
% 仅含 burst 的清单同样应按目的帧号匹配，倒序写入排除偶然按行匹配。
burstDir = fullfile(tmp,'burst_pair'); mkdir(burstDir);
for k = 1:2
    copyfile(fullfile(folder,sprintf('cpi_%04d.bin',k)),burstDir);
    entry = struct('rv_frame_id',599+k,'hrrp_frame_id',600+k,'dt_sec',0.25,'lo_ticks_10',k+(1:10));
    pairLines(k) = jsonencode(entry);
end
writelines(pairLines(2:-1:1),fullfile(burstDir,'frame_manifest.jsonl'),'Encoding','UTF-8');
burst = md_zt_eval_measured_session(burstDir,struct('frameEpochsSec',t(1:2)));
assert(~burst.sessionInfo.timing.pairedByIndex && isequal(burst.sessionInfo.timing.hrrpFrameIds,[601;602]) && ...
    isequal(burst.sessionInfo.hrrpFrames(1).lo_ticks_10(:),(2:11).') && ...
    isequal(burst.sessionInfo.hrrpFrames(2).lo_ticks_10(:),(3:12).'));
end

function check_lo_fallbacks()
%CHECK_LO_FALLBACKS 验证内存输入的本振兼容性。
% 功能说明：检查停放与超限槽、零 tick、两种显式模式、burst 及非法输入。
% 输入参数：无。
% 输出参数：无，失败时抛出断言。
% 打乱内存描述符顺序；有效零 tick 槽、停放槽、超 active 槽和第 11 槽各自独立。
slots = [1;0;2;10];
f = struct('iq',ones(32,1024,4),'targetId',slots,'rangeM',50+100*slots, ...
    'velocityMps',zeros(4,1),'epochSec',0,'cpi',7,'lo_active_targets',2, ...
    'lo_parked_slots',1,'lo_init_ticks_10',uint32(zeros(1,10)), ...
    'lo_step_ticks_10',int32(zeros(10,1)));
o = struct('frequencyBiasHz',20e6,'loTrackingMode',"AUTO",'cropWindowMode',"", ...
    'loClockHz',320e6);
result = md_zt_eval_measured_session(struct('hrrpFrames',f),o);
meta = result.sessionInfo.hrrpFrames.slotMetadata;
assert(isequal(meta.loStartSecPerPulse{2},zeros(32,1)) && ...
    all(meta.loSource(slots~=0)=="scalar_fallback") && all(cellfun(@isempty,meta.loStartSecPerPulse(slots~=0))));
f = rmfield(f,{'lo_active_targets','lo_parked_slots'});
f.lo_init_ticks_10(2) = 38;
f.lo_step_ticks_10(2) = -1;
f.velocityMps = [300;-240;10;40];
o.loTrackingMode = "MOVING_CONTINUOUS";
o.cropWindowMode = "MOVING_VELOCITY";
result = md_zt_eval_measured_session(struct('hrrpFrames',f),o);
meta = result.sessionInfo.hrrpFrames.slotMetadata;
w = result.sessionInfo.waveform;
starts = 2*f.rangeM(1)/w.propagationSpeed - 20e6/w.kr + ...
    2*f.velocityMps(1)*(0:31).'*w.Ta/w.propagationSpeed;
assert(max(abs(meta.loStartSecPerPulse{1}-starts))<1e-18 && ...
    all(meta.loSource=="velocity_prior") && all(meta.loTrackingMode=="MOVING_CONTINUOUS") && ...
    all(meta.cropWindowMode=="MOVING_VELOCITY"));

% 清单有效但本振写入失败。内存帧的三种标记在默认模式和循环选帧中均应生效。
errors = repmat(f,4,1);
for k = 1:4
    errors(k).cpi = k;
    errors(k).epochSec = (k-1)*0.2;
end
errors(1).lo_error = "link down";
errors(2).status = 'lo_error';
errors(3).loError = true;
errors(4).lo_error = "";
failed = md_zt_eval_measured_session(struct('hrrpFrames',errors),struct('targetIds',1));
assert(isequal([failed.sessionInfo.hrrpFrames.loError],[true true true false]) && ...
    isequal(failed.perTarget.frameMetadata.loSource, ...
    ["scalar_fallback";"scalar_fallback";"scalar_fallback";"manifest_step2x10"]));
filtered = md_zt_eval_measured_session(struct('hrrpFrames',errors), ...
    struct('targetIds',1,'cyclicMode','force','cyclicEpochStepSec',0.2));
assert(isequal(filtered.perTarget.cpi,4));
f = rmfield(f,{'lo_init_ticks_10','lo_step_ticks_10'});
for mode = ["MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]
    o.loTrackingMode = mode;
    moving = md_zt_eval_measured_session(struct('hrrpFrames',f),o);
    meta = moving.sessionInfo.hrrpFrames.slotMetadata;
    expected = starts;
    if mode=="MOVING_QUANTIZED_400MHZ", expected = round(starts*o.loClockHz)/o.loClockHz; end
    assert(all(meta.loSource=="velocity_prior") && max(abs(meta.loStartSecPerPulse{1}-expected))<1e-18);
end
old = md_zt_eval_measured_session(struct('hrrpFrames',f));
f.lo_ticks_10 = 1:10;
burst = md_zt_eval_measured_session(struct('hrrpFrames',f));
meta = burst.sessionInfo.hrrpFrames.slotMetadata;
assert(all(meta.loManifestSource(slots<10)=="manifest_burst") && all(meta.loSource=="scalar_fallback") && ...
    all(meta.loTrackingMode=="FIXED_FIRST_PULSE" & meta.cropWindowMode=="MOVING_VELOCITY") && ...
    isequaln(burst.summaryTable,old.summaryTable) && isequal({burst.perTarget.tracksHz},{old.perTarget.tracksHz}));
f.lo_init_ticks_10 = zeros(1,9);
f.lo_step_ticks_10 = zeros(1,10);
bad = md_zt_eval_measured_session(struct('hrrpFrames',f));
assert(all(bad.sessionInfo.hrrpFrames.slotMetadata.loSource=="scalar_fallback"));
f.lo_init_ticks_10(10) = NaN;
bad = md_zt_eval_measured_session(struct('hrrpFrames',f));
assert(all(bad.sessionInfo.hrrpFrames.slotMetadata.loSource=="scalar_fallback"));
try
    md_zt_eval_measured_session(struct('hrrpFrames',f),struct('tipGateSearchBoundsM',[0.1 -0.1]));
catch ex
    assert(contains(ex.message,'tipGateSearchBoundsM'));
    return
end
error('Test:MissingError','应拒绝非递增距离门。');
end

function check_signed_gate(board)
%CHECK_SIGNED_GATE 验证两种 G5 截窗下负拍频的距离轴方向。
% 功能说明：独立计算含已知偏心与 RCMC 位移的门，验证边缘裁剪和门内无能量标志。
% 输入参数：board 为板端配置结构。
% 输出参数：无，失败时抛出断言。
% 静止点、整数 ns 本振，独立从 FFT 绝对频率和裁剪中心算一基 HRRP 坐标。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
bias = -18e6;
f = struct('rangeM',9000,'velocityMps',0,'cpi',1,'epochSec',0);
for mode = ["MOVING_VELOCITY","FIXED_FIRST_PULSE"]
    cropBin = round(abs(bias)/p.frequencyBinSpacingHz)+1-p.cropCenterOffsetBinsEffective;
    peak = abs(bias)/p.frequencyBinSpacingHz;
    if mode=="FIXED_FIRST_PULSE", peak = round(peak); end
    centre = floor(p.hrrfBins/2)+1 + peak-(cropBin-1+3);
    % 正偏心 +2 bin 后物理距离为 [-8.4,-5.6] bin，负拍频使它落在中心右方。
    limits = [ceil(centre+5.6),floor(centre+8.4)];
    f.iq = zeros(32,1024);
    f.iq(:,limits(2)) = 1;
    f.iq(:,limits(2)+1) = 8;
    opts = struct('cropWindowMode',mode,'frequencyBiasHz',bias,'rcmcShifts',3*ones(32,1), ...
        'tipGateRangeOffsetM',2*p.rangeBinSpacingM,'tipGateSearchBoundsM',[-10.4;-7.6]*p.rangeBinSpacingM);
    result = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
    meta = result.perTarget.frameMetadata;
    assert(meta.tipGateHit && meta.tipRangeBin==limits(2) && isequal(meta.tipGateSearchBins,limits) && ...
        isequal(meta.tipGateIntegrationBins,limits));
    f.iq(:,limits(2)) = 0;
    result = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
    assert(~result.perTarget.frameMetadata.tipGateHit && isnan(result.perTarget.tracksHz));
end
% 原始 tick 给出正拍频，抵消 -38 tick 后应为 -3 MHz，搜索门方向也必须翻转。
f.lo_init_ticks_10 = repmat(24020-38,10,1);
f.lo_step_ticks_10 = zeros(10,1);
f.iq = zeros(32,1024);
f.iq(:,630) = 1;
opts = struct('frequencyBiasHz',-3e6,'tipGateSearchBoundsM',[-8.4,-5.6]*p.rangeBinSpacingM);
for k = 1:3
    if k==1
        f.lo_offset_us = -0.095;
    elseif k==2
        f.lo_offset_us = 0.1;
        opts.loOffsetUs = -0.095;
    else
        opts.loOffsetUs = 0.1;
        opts.tauRefSec = 95e-9;
    end
    result = md_zt_eval_measured_session(struct('hrrpFrames',f),opts);
    meta = result.perTarget.frameMetadata;
    assert(abs(meta.tauRefSec-95e-9)<1e-20 && meta.tipGateHit && meta.tipRangeBin==630 && ...
        isequal(meta.tipGateSearchBins,[629 631]));
end
end

function check_empty_gate(board)
%CHECK_EMPTY_GATE 验证无交集距离门只跳过当前航迹的当前帧。
% 功能说明：用半格位移令一个极窄距离门落在两列之间，保留另一目标及后续帧。
% 输入参数：board 为板端配置结构。
% 输出参数：无，失败时抛出断言。
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
iq = zeros(32,1024,2);
iq(:,403,:) = 1;
f = struct('rangeM',[9000;12000],'velocityMps',[0;0],'cpi',1,'epochSec',0,'iq',iq);
frames = [f,f];
frames(2).cpi = 2;
frames(2).epochSec = 0.2;
opts = struct('cropWindowMode','FIXED_FIRST_PULSE','frequencyBiasHz',18e6, ...
    'tipGateSearchBoundsM',[-0.01,0.01]*p.rangeBinSpacingM,'rcmcShifts',zeros(32,2,2));
opts.rcmcShifts(:,1,1) = 0.5;
result = md_zt_eval_measured_session(struct('hrrpFrames',frames),opts);
[warningText,warningId] = lastwarn;
assert(strcmp(warningId,'MD_ZT:EmptyTipGate') && contains(warningText,'CPI 1'));
tr = result.perTarget(1);
meta = tr.frameMetadata;
assert(isequal(isnan(tr.tracksHz),[true;false]) && isequal(meta.tipGateHit,[false;true]) && ...
    all(isnan(meta.tipGateSearchBins(1,:))) && all(isnan(meta.tipGateIntegrationBins(1,:))) && ...
    isnan(tr.tipRangeBin(1)) && ~isempty(tr.isarImages{1}));
assert(all(isfinite(result.perTarget(2).tracksHz)) && all(result.perTarget(2).frameMetadata.tipGateHit) && ...
    isequal(result.summaryTable.numFrames,[1;2]));
end

function write_viewer_log(folder,frames,names,udpFrames,stamps)
[fid,msg] = fopen(fullfile(folder,'hrrp_frames.jsonl'),'w','n','UTF-8');
assert(fid>=0,'%s',msg);
guard = onCleanup(@() fclose(fid));
for k = numel(frames):-1:1
    f = frames{k};
    fprintf(fid,['{"cpi":%d,"frame":%d,"rx_unix_ns":%s,"targets":%d,', ...
        '"r_q5":%s,"v_q5":%s,"bin_file":"%s"}\n'], ...
        f.cpi,udpFrames(k),stamps(k),numel(f.targetId),jsonencode(32*f.rangeM), ...
        jsonencode(32*f.velocityMps),names(k));
end
end

function order = slot_order(k)
if mod(k,2)==1, order = [1 2]; else, order = [2 1]; end
end

function rv = count_record(t,a)
rv = round(32*[10050+10*t+0.5*a*t^2,10+a*t;17900-5*t,-5])/32;
end

function q = extrapolate(rv,dt)
q = [round(32*(rv(:,1)+rv(:,2)*dt)),round(32*rv(:,2))];
end

function hz = reference_peak(H,fd,half)
% 用全幅浮点 FFT 及升序相邻 bin 的解析顶点，独立于实测入口的门内实现。
[~,b] = max(sum(abs(H).^2,1));
image = abs(fftshift(fft(H,numel(fd),1),1)).^2;
power = sum(image(:,max(1,b-half):min(size(H,2),b+half)),2);
[~,j] = max(power);
hz = fd(j);
if j>1 && j<numel(fd)
    lp = log(max(power(j-1:j+1),realmin));
    hz = hz+0.5*(lp(1)-lp(3))/(lp(1)-2*lp(2)+lp(3))*(fd(2)-fd(1));
end
end

function write_bin(file,cpi,q,iq)
[fid,msg] = fopen(file,'wb','ieee-le');
assert(fid>=0,'%s',msg);
guard = onCleanup(@() fclose(fid));
n = size(q,1);
header = 8*ceil((16+12*n)/8);
fwrite(fid,uint8('HRRP'),'uint8');
fwrite(fid,[1 n],'uint8');
fwrite(fid,header,'uint16');
fwrite(fid,[cpi,32*1024*8*n],'uint32');
for j = 1:n
    fwrite(fid,[j-1,q(j,1)],'uint32');
    fwrite(fid,q(j,2),'int32');
end
fwrite(fid,zeros(header-ftell(fid),1),'uint8');
% 协议顺序为目标、脉冲、距离、I/Q；逐脉冲写，避免和读取器共用 reshape。
for j = 1:n
    for pulse = 1:32
        z = iq(pulse,:,j);
        assert(fwrite(fid,[real(z);imag(z)],'int32')==2048);
    end
end
assert(ftell(fid)==header+32*1024*8*n);
end

function write_logs(folder,t,ids,a,delay,bias)
[c,msg] = fopen(fullfile(folder,'rv_frames.csv'),'wb','n','UTF-8');
assert(c>=0,'%s',msg);
gc = onCleanup(@() fclose(c));
[m,msg] = fopen(fullfile(folder,'frame_manifest.jsonl'),'wb','n','UTF-8');
assert(m>=0,'%s',msg);
gm = onCleanup(@() fclose(m));
fprintf(c,'rx_unix_ns,frame_id,sequence,proc_latency_cycles,proc_latency_us,target_index,range_m,vel_mps,r_q5,v_q5\n');
for k = 1:numel(t)
    raw = count_record(t(k),a);
    raw = raw(slot_order(k+1),:);  % relay 的 --order input 决定下一帧槽序
    % 故意模拟主机压缩播放的接收时钟，与物理 0.2 s 步长不同。
    stamp = int64(1700000000)*int64(1000000000)+int64(33200000*(k-1));
    seq = 700+k;
    for j = 1:size(raw,1)
        fprintf(c,'%d,%d,%d,2400,12.0,%d,%.12g,%.12g,%d,%d\n', ...
            stamp,ids(k),seq,j-1,raw(j,1),raw(j,2),round(raw(j,1)*32),round(raw(j,2)*32));
    end
    entry = struct('rx_unix_ns',stamp,'rv_frame_id',ids(k),'rv_sequence',seq, ...
        'hrrp_frame_id',mod(ids(k)+1,2^32),'sequence',seq,'dt_sec',NaN, ...
        'hrrp_sent',false,'lo_sent',false,'status',"no_next_epoch");
    if k<numel(t)
        entry.dt_sec = t(k+1)-t(k)+delay;
        q = extrapolate(raw,entry.dt_sec);
        entry.targets_q5 = q;
        entry.lo_delays_us = (2*q(:,1)/32/3e8-bias(:)/6e13)*1e6;
        if k==1
            entry.lo_ticks_10 = [round(400*entry.lo_delays_us);(360000:-40000:80000).'];
            entry.lo_active_targets = 2;
            entry.lo_parked_slots = 2:9;
            entry.lo_sent = true;
        end
        entry.hrrp_board = 1;
        entry.hrrp_sent = true;
        entry.status = "sent";
    end
    fprintf(m,'%s\n',jsonencode(entry,'ConvertInfAndNaN',true));
end
end

function schedule = export_pair(sessionDir,pairEpochsSec,firstFrameId,rvRoot) %#ok<INUSD>
batchMode = "pair_first_and_n"; %#ok<NASGU>
scheduleOnly = true; %#ok<NASGU>
hilCfg = struct('awg',struct('markerMode',"ch3",'useMock',true)); %#ok<NASGU>
run(fullfile(rvRoot,'code','hil_run_multiframe_batch_tx.m'));
schedule = jsondecode(fileread(multiframeTxResult.schedulePath));
end

function check_batch_limits(tmp,rvRoot,allFrameEpochsSec)
batchIndex = "all"; %#ok<NASGU>
batchMode = "multi_batch"; %#ok<NASGU>
framesPerBatch = 2; %#ok<NASGU>
scheduleOnly = true; %#ok<NASGU>
firstFrameId = 2^32-1;
rvRefOffsetSec = 0.0001;
for marker = ["ch3","ch3_ch4"]
    hilCfg = struct('awg',struct('markerMode',marker,'useMock',true), ...
        'tx',struct('rvIsarGapSec',3e-6,'interFrameGapSec',5e-6));
    sessionDir = fullfile(tmp,marker); %#ok<NASGU>
    run(fullfile(rvRoot,'code','hil_run_multiframe_batch_tx.m'));
    b = multiframeTxResult.batchTable;
    s = jsondecode(fileread(multiframeTxResult.schedulePath));
    assert(max(abs(s.epochs(:)-allFrameEpochsSec(:)))<1e-14 && s.rv_ref_offset_s==rvRefOffsetSec);
    assert(s.rv_isar_gap_sec==hilCfg.tx.rvIsarGapSec && s.inter_frame_gap_sec==hilCfg.tx.interFrameGapSec);
    assert(abs(s.isar_delay_s-s.rv_duration_sec-s.rv_isar_gap_sec)<1e-15);
    assert(all([s.batches.first_frame_id].'==mod(firstFrameId+b.firstFrame-1,2^32)));
    assert(sum(b.numFrames)==11 && b.lastFrame(end)==11);
    if marker=="ch3"
        assert(isequal(b.numFrames,[2;2;2;2;2;1]) && all(b.samplesAwg<=8e9));
    else
        assert(all(b.numFrames==1) && height(b)==11 && all(b.samplesAwg<=4e9));
    end
end
end
