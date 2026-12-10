function test_md_zt_measured_session()
%TEST_MD_ZT_MEASURED_SESSION 核验实测 HRRP、count 日志和双帧历元计划的闭环。
%
% 功能说明：
%   11 个物理历元用 ca_chain 四点锥体合成浮点总场，另放一条负速度校准轨。
%   交替交换两个目标的板内槽号，按小端协议写盘。独立浮点图谱作为峰位参考。
%   同时检查双帧短会话、两个接收器的归档格式及 AWG 计划的 Python 字段。
%   全程使用临时目录。
% 输入参数：
%   无。无需 FPGA、仪器或已有采集文件。
% 输出参数：
%   无。通过时打印 PASS，失败时抛出断言。

root = fileparts(fileparts(mfilename('fullpath')));
savedPath = path;
restorePath = onCleanup(@() path(savedPath));
run(fullfile(root,'startup_project.m'));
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
schedule = export_pair(pairDir,t(1:2),firstId,rv_isar_path_root);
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
assert(isempty(primary.identification) && primary.accelerationSource=="velocity_slope" && ...
    abs(primary.aHat-aTrue)<1e-10 && isnan(short.summaryTable.rangeFitRmsM(1)));
assert(max(abs(primary.tracksHz-referenceHz(1:2)))<1e-4);
assert(all(cellfun(@(im) max(im(:))==1,primary.isarImages)) && numel(primary.varianceIsarImages)==2);

% 只传 BIN 和显式首脉冲时刻，以及内存结构数组 / 逐历元 count，均应可用。
bareDir = fullfile(tmp,'bins'); mkdir(bareDir);
copyfile(fullfile(pairDir,'cpi_*.bin'),bareDir);
pairOpts.frameEpochsSec = t(1:2)+delay;
pairOpts.rcmcSearchRadiusBins = 0;
bare = md_zt_eval_measured_session(bareDir,pairOpts);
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
check_batch_limits(tmp,rv_isar_path_root,t);
fprintf(['PASS test_md_zt_measured_session: legacy 11-frame a=%.12g, absErr=%.3g m/s^2, ', ...
    'velocitySlope=%.12g m/s^2, rangeRMS=%.3g m, peakMaxErr=%.3g Hz, mode=%s; ', ...
    'pair a=%.12g m/s^2, status=%s; receiver timestamps %s, %s ns\n'], ...
    tr.aHat,abs(tr.aHat-aTrue),T.velSlopeAccelMps2,T.rangeFitRmsM, ...
    max(abs(tr.tracksHz-referenceHz)),T.selectedMode,primary.aHat,primary.status,stamps(1),stamps(2));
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
