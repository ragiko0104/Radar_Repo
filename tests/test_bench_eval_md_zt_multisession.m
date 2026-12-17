classdef test_bench_eval_md_zt_multisession < matlab.unittest.TestCase
    %TEST_BENCH_EVAL_MD_ZT_MULTISESSION 验证独立采集批次与单会话的微动评估。
    % 功能说明：在临时目录合成 HRRP、viewer 日志、LO 清单和 RV 测量。
    % 输入参数：无，由 runtests 调度。
    % 输出参数：无，断言结果保存在 matlab.unittest.TestResult 中。

    properties
        folder
    end

    methods (TestClassSetup)
        function load_paths(tc)
            root = fileparts(fileparts(mfilename('fullpath')));
            tc.addTeardown(@path,path);
            run(fullfile(root,'startup_project.m'));
            mdRoot = getenv('MD_ZT_ROOT');
            if isempty(mdRoot), mdRoot = fullfile(fileparts(root),'MD_ZT'); end
            run(fullfile(mdRoot,'startup_project.m'));
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'bench','matlab')));
        end
    end

    methods (TestMethodSetup)
        function create_folder(tc)
            fixture = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            tc.folder = string(fixture.Folder);
        end
    end

    methods (Test)
        function test_multisession_last_frame_merge_end_to_end(tc)
            times = (0:10)*0.2;
            dirs = fullfile(tc.folder,"batch_"+(1:11));
            for b = 1:numel(dirs)
                write_batch(dirs(b),times(b));
            end
            before = findall(groot,'Type','figure','Visible','off');
            out = bench_eval_md_zt(struct('sessionDirs',dirs,'batchFrameSelection','last', ...
                'epochStepSec',0.2,'noPlots',false));
            tc.verifyEqual(findall(groot,'Type','figure','Visible','off'),before);
            tc.verifyEqual(out.mergedFrameCount,11);
            tc.verifyEqual(out.summary.numFrames,11);
            tc.verifyTrue(out.summary.meetsMinEpochs);
            tc.verifyEqual(out.mergedSessions,dirs(:));
            tc.verifyFalse(isfield(out.options,'associationGateM'));
            tc.verifyNumElements(out.pngPaths,2);
            tc.verifyTrue(contains(out.jsonPath,fullfile(tc.folder,'eval_md_merged_')));
            for file = [out.jsonPath,out.csvPath,out.tipCsvPath,out.pngPaths(:).']
                tc.assertTrue(isfile(file));
                info = dir(file);
                tc.verifyGreaterThan(info.bytes,0);
            end
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(string(saved.tipCsvPath),out.tipCsvPath);
            tc.verifyEqual(string(saved.pngPaths),out.pngPaths);
            tc.verifyEqual([saved.sourceBatches.sourceCpis],2*ones(1,11));
            tips = readtable(out.tipCsvPath,'TextType','string');
            tc.verifyEqual(tips.Properties.VariableNames,{'targetIndex','cpi','epochSec', ...
                'rangeM','velocityMps','tipPeakHz','tipRangeBin','fittedAccelMps2','status'});
            tc.verifyEqual(tips.cpi,(0:10).');
            tc.verifyEqual(tips.epochSec,times.','AbsTol',1e-12);
            tc.verifyEqual(tips.rangeM,12000-375*times.','AbsTol',1e-9);
            tc.verifyEqual(tips.velocityMps,-375*ones(11,1));
            tc.verifyEqual(tips.tipPeakHz,26*sin(2*pi*0.8*times.'),'AbsTol',0.1);
            tc.verifyTrue(all(isfinite(tips.tipRangeBin) & tips.status=="OK"));
            tc.verifyFalse(any(isfolder(fullfile(dirs,'eval_md'))));
        end

        function test_multisession_all_frames_merge(tc)
            times = 1+(0:11)*0.2;
            dirs = fullfile(tc.folder,"part_"+(1:3));
            for b = 1:numel(dirs)
                write_batch(dirs(b),times((b-1)*4+(1:4)));
            end
            cfg = struct('sessionDirs',{cellstr(dirs)},'batchFrameSelection','all', ...
                'frameEpochsSec',times,'outputDir',fullfile(tc.folder,'joint'),'noPlots',true);
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.mergedFrameCount,12);
            tc.verifyEqual(out.summary.numFrames,12);
            tc.verifyEqual(out.batchFrameSelection,"all");
            tc.verifyEqual(vertcat(out.sourceBatches.sourceCpis),repmat([2 10 18 26],3,1));
            tc.verifyEqual(vertcat(out.sourceBatches.rvFrameIds),repmat(70:73,3,1));
            tc.verifyEqual(vertcat(out.sourceBatches.rvMeasurementCount),ones(3,4));
            tc.verifyFalse(isfield(out.options,'frameEpochsSec'));
            tc.verifyEmpty(out.pngPaths);
            tc.verifyEqual(fileparts(out.tipCsvPath),fullfile(cfg.outputDir,'eval_md'));
            tips = readtable(out.tipCsvPath);
            tc.verifyEqual(tips.cpi,(0:11).');
            tc.verifyEqual(tips.epochSec,times.','AbsTol',1e-12);
            tc.verifyEqual(tips.tipPeakHz,26*sin(2*pi*0.8*times.'),'AbsTol',0.1);
        end

        function test_single_session_repeated_static_epoch(tc)
            % 同一 t=0 场景重播，首脉冲锁存距速和 I/Q 不随文件编号改变。
            iq = synthetic_frame(0,12000,3468,false);
            for cpi = 0:10
                write_bin(tc.folder,cpi,12000,3468,iq);
            end
            cfg = struct('sessionDir',tc.folder,'frameEpochsSec',(0:10)*0.0332,'noPlots',true);
            first = bench_eval_md_zt(cfg);
            cfg.frameEpochsSec = (0:10)*0.2;
            cfg.associationGateM = 1000;
            wide = bench_eval_md_zt(cfg);
            tc.verifyEqual(wide.options.associationGateM,1000);
            tc.verifyNotEqual(first.tipCsvPath,wide.tipCsvPath);
            for out = [first,wide]
                tc.verifyEqual(out.summary.numFrames,11);
                tc.verifyEqual(out.summary.fittedAccelMps2,0,'AbsTol',1e-6);
                tc.verifyEmpty(out.pngPaths);
                tips = readtable(out.tipCsvPath);
                tc.verifyEqual(tips.epochSec,out.options.frameEpochsSec.','AbsTol',1e-12);
                tc.verifyEqual(tips.targetIndex,zeros(11,1));
                tc.verifyEqual(tips.velocityMps,3468*ones(11,1));
            end
        end

        function test_last_complete_and_fallback_plot(tc)
            batchDir = fullfile(tc.folder,'input');
            write_batch(batchDir,[0 0.2]);
            % CPI 10 的文件名字典序早于 CPI 2，另有只写了一部分的更大 CPI。
            write_bin(batchDir,99,11000,-375,zeros(32,10));
            cfg = struct('sessionDirs',batchDir,'sessionDir',fullfile(tc.folder,'merged'), ...
                'cyclicEpochStepSec',0.2,'evalFcn',@inspect_session);
            before = findall(groot,'Type','figure','Visible','off');
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sourceBatches.sourceCpis,10);
            tc.verifyEqual(out.sourceBatches.hrrpFrameIds,72);
            tc.verifyEqual(out.sourceBatches.rvFrameIds,71);
            tc.verifyFalse(out.sourceBatches.loFallback || out.sourceBatches.rvFallback);
            tc.verifyTrue(endsWith(out.pngPaths,"_tip_tracks.png") && isfile(out.pngPaths));
            tc.verifyEqual(findall(groot,'Type','figure','Visible','off'),before);
            tc.verifyEqual(height(readtable(out.tipCsvPath)),1);
        end

        function test_last_unmatched_frame_logs(tc)
            batchDir = fullfile(tc.folder,'input');
            write_batch(batchDir,[0 0.2]);
            % 末帧尚未写入 viewer 日志。清单末行标为错误，CSV 按末帧回退。
            writelines(string(jsonencode(struct('cpi',2,'frame',71))),fullfile(batchDir,'hrrp_frames.jsonl'));
            path = fullfile(batchDir,'frame_manifest.jsonl');
            rows = readlines(path);
            good = rmfield(jsondecode(rows(1)),'rv_frame_id');
            bad = jsondecode(rows(2));
            bad.lo_error = 'timeout';
            writelines([string(jsonencode(good));string(jsonencode(bad))],path);
            out = bench_eval_md_zt(struct('sessionDirs',batchDir,'epochStepSec',0.2, ...
                'noPlots',true,'evalFcn',@inspect_session));
            tc.verifyEqual(out.sourceBatches.hrrpFrameIds,72);
            tc.verifyEqual(out.sourceBatches.rvFrameIds,71);
            tc.verifyTrue(out.sourceBatches.loFallback && out.sourceBatches.rvFallback);
        end

        function test_no_logs_uses_latched_descriptor(tc)
            batchDir = fullfile(tc.folder,'input');
            mkdir(batchDir);
            write_bin(batchDir,7,12000,3468,synthetic_frame(0,12000,3468,false));
            cfg = struct('sessionDirs',{{char(batchDir)}},'frameEpochsSec',0,'noPlots',true);
            path = fullfile(tc.folder,'job.json');
            writelines(string(jsonencode(cfg)),path);
            out = bench_eval_md_zt(path);
            tc.verifyEqual(out.summary.numFrames,1);
            tc.verifyEqual(out.sourceBatches.rvMeasurementCount,0);
            tc.verifyFalse(out.summary.meetsMinEpochs);
            tips = readtable(out.tipCsvPath,'TextType','string');
            tc.verifyEqual(tips.status,"INSUFFICIENT_FRAMES");
            tc.verifyEqual(tips.rangeM,12000);
        end

        function test_invalid_merge_inputs(tc)
            batchDir = fullfile(tc.folder,'input');
            write_batch(batchDir,0);
            cfg = struct('sessionDirs',batchDir);
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:Epochs');
            cfg.frameEpochsSec = [0 0.2];
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:FrameCount');
            cfg.sessionDirs = [batchDir,fullfile(tc.folder,'absent')];
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:Session');
            cfg = struct('sessionDir',batchDir,'associationGateM',Inf);
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
        end
    end
end

function write_batch(folder,times)
%WRITE_BATCH 创建一次独立采集的模式 A 会话。
% 功能说明：每批重新计数，CPI 与线缆帧号独立，清单逆序以检验按号匹配。
% 输入参数：folder 为新目录，times 为 1×K ISAR 首脉冲历元 (s)。
% 输出参数：无，在临时目录写入 BIN、JSONL 与 CSV。
mkdir(folder);
viewer = strings(numel(times),1);
manifest = strings(numel(times),1);
rv = strings(numel(times),1);
for j = 1:numel(times)
    cpi = 2+8*(j-1);
    wire = 70+j;
    rangeM = 12000-375*times(j);
    [iq,lo] = synthetic_frame(times(j),rangeM,-375,true);
    write_bin(folder,cpi,rangeM,-375,iq);
    if mod(j,2)==1
        viewer(j) = jsonencode(struct('cpi',cpi,'frame_id',wire));
    else
        viewer(j) = jsonencode(struct('cpi',cpi,'frame',wire));
    end
    lo.hrrp_frame_id = wire;
    lo.rv_frame_id = wire-1;
    manifest(j) = jsonencode(lo);
    rv(j) = sprintf('%d,0,%.5f,-375',wire-1,round((rangeM+375*0.0012)*32)/32);
end
writelines(viewer,fullfile(folder,'hrrp_frames.jsonl'));
writelines(flipud(manifest),fullfile(folder,'frame_manifest.jsonl'));
writelines(["frame_id,target_index,range_m,vel_mps";rv],fullfile(folder,'rv_frames.csv'));
end

function [iq,lo] = synthetic_frame(t,rangeM,velocityMps,movingLo)
%SYNTHETIC_FRAME 用共享相位模型构造单目标锥尖谱线。
% 功能说明：在默认距离门内放置已知频率的回波，按配置施加本振相位。
% 输入参数：t、rangeM、velocityMps 为实标量 (s、m、m/s)，movingLo 为逻辑量。
% 输出参数：iq 为 32×1024 复数码值，lo 为当帧清单结构。
board = rv_isar_default_config();
w = board.isar;
w.kr = (w.fH-w.fL)/w.Tr;
w.propagationSpeed = 3e8;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
pulse = (0:w.Na-1).';
rec = struct('t',t,'rangeM',rangeM,'velocityMps',velocityMps,'mode',"measured");
prior = isar_cone_processing_prior(rec,1,0,20e6,w);
lo = struct();
if movingLo
    p.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
    p.cropWindowMode = "FIXED_FIRST_PULSE";
    init = round(prior.loStartSec*400e6);
    step = round(2*velocityMps*w.Ta/w.propagationSpeed*400e6);
    prior.loStartSecPerPulse = (init+pulse*step)/400e6;
    lo = struct('lo_mode','step2x10','lo_init_ticks_10',[init-38 zeros(1,9)], ...
        'lo_step_ticks_10',[step zeros(1,9)],'lo_offset_us',-0.095,'lo_active_targets',1, ...
        'lo_parked_slots',1:9,'lo_pri_sec',w.Ta);
end
ref = isarpath_prior_phase(w,prior,t+pulse*w.Ta,p,zeros(w.Na,1),"MODEL_CA");
bin = 513+round(ref.fixedGateOffsetHz/p.frequencyBinSpacingHz-0.6/p.rangeBinSpacingM);
iq = complex(zeros(w.Na,p.hrrfBins));
hz = 26*sin(2*pi*0.8*t);
iq(:,bin) = round(2^20*exp(2i*pi*hz*pulse*w.Ta).*conj(ref.phaseCorrection));
end

function write_bin(folder,cpi,rangeM,velocityMps,iq)
%WRITE_BIN 将单槽距离像编码为接收器的 HRRP v1 格式。
% 功能说明：写入 32 字节小端头、Q5 描述符及逐脉冲交织的 int32 I/Q。
% 输入参数：folder 为目录，cpi 为帧号，rangeM、velocityMps 为距速 (m、m/s)，
%   iq 为复数矩阵，完整载荷尺寸为 32×1024。
% 输出参数：无，写入临时文件。
[fid,msg] = fopen(fullfile(folder,"cpi_"+cpi+".bin"),'wb','ieee-le');
assert(fid>=0,'%s',msg);
guard = onCleanup(@() fclose(fid));
fwrite(fid,'HRRP','char');
fwrite(fid,[1 1],'uint8');
fwrite(fid,32,'uint16');
fwrite(fid,[cpi 32*1024*8],'uint32');
fwrite(fid,[0 round(rangeM*32) round(velocityMps*32) 0],'int32');
words = reshape(iq.',1,[]);
fwrite(fid,[real(words);imag(words)],'int32');
end

function evaluation = inspect_session(session,opts)
%INSPECT_SESSION 检查重编号前后的元数据并模拟无图窗的评估器。
% 功能说明：直接核对原始 LO、RV 时延及单帧选取结果。
% 输入参数：session、opts 为内存会话与选项标量结构。
% 输出参数：evaluation 为含单条轨迹的评估结果结构。
assert(isscalar(session.hrrpFrames) && ~isfield(opts,'frameEpochsSec'));
f = session.hrrpFrames{1};
assert(f.cpi==0 && f.epochSec==0 && f.rangeM==11925 && f.velocityMps==-375);
assert(f.lo_step_ticks_10(1)==-1 && f.lo_offset_us==-0.095 && f.lo_pri_sec==0.001);
rv = session.rvMeasurements;
assert(isscalar(rv) && abs(rv.epochSec+0.0012)<1e-12 && rv.rangeM==11925.4375 && rv.velocityMps==-375);
evaluation.summaryTable = table(0,1,0,NaN,"",'VariableNames', ...
    {'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'});
evaluation.perTarget = struct('targetIndex',0,'cpi',0,'tFrames',0,'rangeM',f.rangeM, ...
    'velocityMps',f.velocityMps,'tracksHz',1,'tipRangeBin',410,'aHat',0,'status',"INSUFFICIENT_FRAMES");
end
