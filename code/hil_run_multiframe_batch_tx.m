%% M8195A 单段多帧实验。工作区可预置下列输入，结果保存在 multiframeTxResult。
% batchIndex="all" 顺序换段；autoContinue=false 时每批采集完成后回车换批。
% sessionDir 与 relay --output 指向同一目录。scheduleOnly=true 可先导出计划以启动接收。
% firstFrameId 是完整计划第一个 RV 历元的线缆帧号，跨批采集保持板上计数连续。
% 若从中间某批独立启动，firstFrameId = mod(该批首个线缆帧号-(firstFrame-1),2^32)。
% pair_first_and_n 示例：pairEpochsSec=[0 1.9]；两帧播放位置连续，场景历元相差 1.9 s。
% maxBatchSamplesAwg 为每批 AWG 点数上限。双标记沿用 4e9 兼容预算，台架示例显式传 8e9。
if ~exist('hilCfg','var'), hilCfg = struct(); end
if ~exist('batchMode','var'), batchMode = "multi_batch"; end
if ~exist('allFrameEpochsSec','var'), allFrameEpochsSec = 0:0.2:2.0; end
if ~exist('framesPerBatch','var'), framesPerBatch = 2; end
if ~exist('maxBatchSamplesAwg','var'), maxBatchSamplesAwg = []; end
if ~exist('batchIndex','var'), batchIndex = 1; end
if ~exist('targetEpochSec','var'), targetEpochSec = 1.9; end
if ~exist('pairEpochsSec','var'), pairEpochsSec = []; end  % 空时取 [0,targetEpochSec]
if ~exist('firstFrameId','var'), firstFrameId = 0; end
if ~exist('rvRefOffsetSec','var'), rvRefOffsetSec = 0; end
if ~exist('autoContinue','var'), autoContinue = []; end  % Mock 默认自动继续
if ~exist('scheduleOnly','var'), scheduleOnly = false; end
if ~exist('sessionDir','var')
    sessionDir = fullfile(fileparts(fileparts(mfilename('fullpath'))),'results','measured_session');
end
multiframeTxResult = run_batches(hilCfg,batchMode,allFrameEpochsSec,framesPerBatch, ...
    batchIndex,pairEpochsSec,targetEpochSec,firstFrameId,rvRefOffsetSec,autoContinue,scheduleOnly, ...
    sessionDir,fileparts(fileparts(mfilename('fullpath'))),maxBatchSamplesAwg);

function result = run_batches(cfg,mode,epochs,perBatch,selection,pair,targetEpoch,firstId,refOffset, ...
    autoNext,planOnly,folder,root,limit)
if isempty(which('hil_default_config')) || isempty(which('hil_stream_composite_rf'))
    run(fullfile(root,'startup_project.m'));
end
benchAwg = struct('ipAddress',"192.168.1.102",'markerMode',"ch3_ch4", ...
    'ch3MarkerType',"frame_sync",'ch4MarkerType',"frame_sync", ...
    'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5]);
if ~isfield(cfg,'awg'), cfg.awg = struct(); end
names = fieldnames(benchAwg);
for k = 1:numel(names)
    name = names{k};
    if ~isfield(cfg.awg,name), cfg.awg.(name) = benchAwg.(name); end
end
cfg.tx.waveformType = "composite_rf";
cfg = hil_default_config(cfg);
if isempty(autoNext), autoNext = cfg.awg.useMock; end
validateattributes(autoNext,{'logical','numeric'},{'scalar','binary'});
validateattributes(planOnly,{'logical','numeric'},{'scalar','binary'});
validateattributes(perBatch,{'numeric'},{'scalar','positive','integer','finite'});
validateattributes(firstId,{'numeric'},{'scalar','integer','>=',0,'<',2^32});
validateattributes(refOffset,{'numeric'},{'scalar','real','finite'});
mode = string(mode);
mustBeMember(mode,["multi_batch","pair_first_and_n"]);
if mode=="pair_first_and_n"
    if isempty(pair), pair = [0,targetEpoch]; end
    epochs = pair;
    validateattributes(epochs,{'numeric'},{'vector','numel',2,'real','finite'});
    perBatch = 2;
end
validateattributes(epochs,{'numeric'},{'vector','real','finite'});
epochs = double(epochs(:));
assert(numel(epochs)>=2 && all(diff(epochs)>0),'hil:EpochSchedule','relay 要求至少两个严格递增的历元。');
scene = rv_isar_build_scene(cfg.simCfg);
cfg.tx.frameEpochsSec = epochs(1);
one = hil_plan_waveforms(scene,cfg);
delay = one.rvDurationSec+cfg.tx.rvIsarGapSec;
assert(all(diff(epochs)+delay-refOffset>=0),'hil:EpochSchedule','RV 到下一次 ISAR 的间隔为负。');
% MARK 的两个同步位共用一个 int16。4 GSa 是既有双标记会话的默认规划预算。
if isempty(limit)
    limit = 8e9;
    if strcmp(cfg.awg.markerMode,'ch3_ch4'), limit = 4e9; end
end
validateattributes(limit,{'numeric'},{'real','scalar','integer','positive','finite','<=',flintmax}, ...
    mfilename,'maxBatchSamplesAwg');
limit = double(limit);
assert(one.totalSamplesAwg<=limit,'hil:BatchCapacity','单帧需 %.6g GSa，超过 %.6g GSa。', ...
    one.totalSamplesAwg/1e9,limit/1e9);
gap = cfg.tx.interFrameGapSec;
frameCounts = 1:min(double(perBatch),numel(epochs));
rawSamples = round((frameCounts*one.durationSec+(frameCounts-1)*gap)*one.fsAwgHz);
count = find(rawSamples<=floor(limit/256)*256,1,'last');
if mode=="pair_first_and_n"
    assert(count==2,'hil:PairCapacity','双帧需装入同一段，当前每批上限为 %.6g GSa。',limit/1e9);
end
starts = (1:count:numel(epochs)).';
stops = min(numel(epochs),starts+count-1);
batchTable = table((1:numel(starts)).',starts,stops,stops-starts+1,zeros(size(starts)), ...
    'VariableNames',{'batchIndex','firstFrame','lastFrame','numFrames','samplesAwg'});
batches = cell(numel(starts),1);
for b = 1:numel(starts)
    ix = starts(b):stops(b);
    cfg.tx.frameEpochsSec = epochs(ix);
    plan = hil_plan_waveforms(scene,cfg);
    assert(plan.totalSamplesAwg<=limit,'hil:BatchCapacity','第 %d 批的对齐后点数超过每批上限。',b);
    batchTable.samplesAwg(b) = plan.totalSamplesAwg;
    item = struct('batch_index',b,'first_frame_index',ix(1),'last_frame_index',ix(end), ...
        'first_frame_id',mod(double(firstId)+ix(1)-1,2^32),'samples_awg',plan.totalSamplesAwg);
    item.epochs_sec = num2cell(epochs(ix));  % 单帧尾批也编码为 JSON 数组
    batches{b} = item;
end
if ischar(selection) || isstring(selection)
    assert(isscalar(string(selection)) && string(selection)=="all",'hil:BatchIndex','batchIndex 须为批号或 "all"。');
    selected = 1:height(batchTable);
else
    validateattributes(selection,{'numeric'},{'scalar','integer','>=',1,'<=',height(batchTable)});
    selected = selection;
end
% Python EpochSchedule 使用前三个字段；*_sec 为实验记录别名，数值来自同一规划。
schedule = struct('epochs',epochs,'isar_delay_s',delay,'rv_ref_offset_s',refOffset, ...
    'first_frame_id',uint32(firstId),'epochs_sec',epochs,'rv_duration_sec',one.rvDurationSec, ...
    'rv_ref_offset_sec',refOffset,'isar_delay_sec',delay,'rv_isar_gap_sec',cfg.tx.rvIsarGapSec, ...
    'inter_frame_gap_sec',gap,'batch_mode',mode,'batches',{batches});
if ~isfolder(folder), mkdir(folder); end
schedulePath = fullfile(folder,'epoch_schedule.json');
write_schedule(schedulePath,schedule);
disp(batchTable);
fprintf('relay 历元计划 %s\n',schedulePath);
result = struct('batchTable',batchTable,'schedulePath',string(schedulePath), ...
    'schedule',schedule,'selectedBatches',selected,'uploads',{cell(height(batchTable),1)});
if planOnly, return; end
for b = selected
    cfg.tx.frameEpochsSec = epochs(starts(b):stops(b));
    fprintf('上传第 %d/%d 批，物理历元 %.9g 至 %.9g s，%.6g GSa。\n', ...
        b,height(batchTable),cfg.tx.frameEpochsSec(1),cfg.tx.frameEpochsSec(end),batchTable.samplesAwg(b)/1e9);
    result.uploads{b} = transmit(scene,cfg);
    if b~=selected(end) && ~autoNext
        input('本批采集完成后按回车上传下一批。','s');
    end
end
end

function write_schedule(file,schedule)
data = [jsonencode(schedule,'PrettyPrint',true),newline];
% 后续单批运行复用整场计划。避免用新参数覆盖已采集会话的时间基准。
if isfile(file)
    assert(isequaln(jsondecode(fileread(file)),jsondecode(data)),'hil:ExistingSchedule', ...
        '当前目录已有不同的历元计划，请为新的实验选择独立 sessionDir。');
    return
end
tmp = tempname(fileparts(file));
cleanup = onCleanup(@() remove_temp(tmp));
write_utf8(tmp,data);
[ok,msg] = movefile(tmp,file);
assert(ok,'hil:ScheduleWrite','%s',msg);
end

function write_utf8(file,data)
[fid,msg] = fopen(file,'wb');
assert(fid>=0,'hil:ScheduleWrite','%s',msg);
guard = onCleanup(@() fclose(fid));
bytes = unicode2native(data,'UTF-8');
assert(fwrite(fid,bytes,'uint8')==numel(bytes),'hil:ScheduleWrite','历元计划写入不完整。');
end

function remove_temp(file)
if isfile(file), delete(file); end
end

function info = transmit(scene,cfg)
stream = hil_stream_composite_rf(scene,cfg);
conn = hil_awg_connect(cfg);
guard = onCleanup(conn.close);
% 上传器在选段后才执行 INIT。此时第 1 段已经存在，才能设置它的循环次数。
% M8195A User's Guide，第 3.8.1、6.8 和 6.21 节，扩展内存 Arbitrary 模式。
writeLine = conn.writeLine;
conn.writeLine = @configure_single_play;
info = hil_awg_stream_upload(conn,stream,cfg);
writeLine(':TRIG:BEG');
assert(str2double(conn.query('*OPC?'))==1,'hil:Trigger','软件触发未完成。');
reply = string(conn.query(':SYST:ERR?'));
assert(~isempty(regexp(char(reply),'^\s*[+]?0\s*,','once')),'hil:Trigger','%s',reply);
if cfg.awg.useMock
    info.mockSnapshot = conn.snapshot();
else
    pause(stream.plan.totalSamplesAwg/stream.plan.fsAwgHz);
end
info.scpiLog = conn.getLog();

    function configure_single_play(cmd)
        if strcmp(cmd,':INIT:IMM')
            for setting = [":FUNC1:MODE ARB",":INIT:CONT:ENAB SELF",":INIT:CONT OFF", ...
                    ":INIT:GATE OFF",":TRIG:BEG:HWD ON",":TRAC1:ADV AUTO",":TRAC1:COUN 1"]
                writeLine(char(setting));
            end
        end
        writeLine(cmd);
    end
end
