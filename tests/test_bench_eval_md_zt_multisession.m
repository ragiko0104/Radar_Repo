classdef test_bench_eval_md_zt_multisession < matlab.unittest.TestCase
    %TEST_BENCH_EVAL_MD_ZT_MULTISESSION 验证独立采集批次与单会话的微动评估。
    % 功能说明：在临时目录合成 HRRP、viewer 日志、LO 清单和 RV 测量。
    % 输入参数：无，由 runtests 调度。
    % 输出参数：无，断言结果保存在 matlab.unittest.TestResult 中。

    properties
        folder
    end

    properties (TestParameter)
        framesPerBatch = {3,4}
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
        function test_cyclic_batches_end_to_end(tc,framesPerBatch)
            %TEST_CYCLIC_BATCHES_END_TO_END 验证重叠循环采集到微动识别的全流程。
            % 功能说明：用阶段 2A 离线计划和实测格式文件验证双时基及尾批择优。
            % 输入参数：tc 为测试实例，framesPerBatch 为每批上限 3 或 4 帧。
            % 输出参数：无，核对评估结果、溯源 JSON、轨迹表和图像。
            times = (0:10).'*0.2;
            model = "zxt4";
            lengths = [3 3 3 3 3];
            n = 10;
            if framesPerBatch==4
                model = "rcs10";
                lengths = [4 4 4 3];
                n = 12;
            end
            dirs = fullfile(tc.folder,"cycle_"+(1:numel(lengths)));
            badIndex = 3+(floor((n-1)/framesPerBatch)-1)*framesPerBatch;
            for b = 1:numel(dirs)
                mkdir(dirs(b));
                plan = bench_awg_tx(struct('waveform',"multiframe",'targetModel',model, ...
                    'useMock',true,'scheduleOnly',true,'sessionDir',dirs(b),'targetIndices',1, ...
                    'cyclicSequence',true,'playbackMode',"sequence",'framesPerBatch',framesPerBatch,'overlapFrames',1, ...
                    'frameEpochsSec',times.','batchIndex',b,'maxBatchSamplesAwg',8589934592));
                bad = [];
                if b==1, bad = badIndex; end
                write_cyclic_batch(dirs(b),plan.batchEpochsSec,n,bad,b==2);
            end
            out = bench_eval_md_zt(struct('sessionDirs',dirs,'batchFrameSelection','cyclic', ...
                'cyclicMode','force','noPlots',framesPerBatch==4,'evalFcn',@check_cyclic_evaluation));
            tc.verifyEqual(out.batchFrameSelection,"cyclic");
            tc.verifyEqual(out.mergedFrameCount,10);
            tc.verifyEqual(out.summary.numFrames,10);
            tc.verifyEqual(string(out.summary.status),"OK");
            tc.verifyGreaterThan(strlength(string(out.summary.selectedMode)),0);
            tc.verifyEqual(out.summary.fittedAccelMps2,0,'AbsTol',1e-6);
            tc.verifyTrue(isfile(out.csvPath) && isfile(out.tipCsvPath));
            if framesPerBatch==3
                tc.verifyNumElements(out.pngPaths,2);
                tc.verifyTrue(all(isfile(out.pngPaths)));
            end
            tips = readtable(out.tipCsvPath);
            tc.verifyEqual(tips.cpi,(0:9).');
            tc.verifyEqual(tips.epochSec,times(2:end)+0.0012,'AbsTol',1e-12);
            tc.verifyEqual(tips.tipPeakHz,26*sin(2*pi*0.8*tips.epochSec),'AbsTol',0.1);
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(saved.mergedEpochsSec,times(2:end),'AbsTol',1e-12);
            tc.verifyEqual(saved.mergedIsarEpochsSec,tips.epochSec,'AbsTol',1e-12);
            tc.verifyEqual(saved.mergedRvEpochsSec,times,'AbsTol',1e-12);
            info = saved.batchCyclicInfo;
            tc.verifyEqual([info.cycleLength],lengths);
            tc.verifyEqual(info(1).loErrorCpis,2+8*(badIndex-1));
            for b = 1:numel(info)
                item = info(b);
                tc.verifyTrue(item.detected && item.applied && strcmp(item.strategy,'best_cycle'));
                tc.verifyEqual(string(item.targetModel),model);
                tc.verifyEqual(item.rawCpis,2+8*(0:n-1).');
                tc.verifyEqual(saved.sourceBatches(b).rvFrameIds,(71:70+n).');
                tc.verifyEqual(item.relayRvFrameIds,(70:69+n).');
                tc.verifyEqual(item.selectedEpochsSec,item.batchEpochsSec(2:end),'AbsTol',1e-12);
                tc.verifyEqual(item.rvEpochsSec,item.batchEpochsSec,'AbsTol',1e-12);
                tc.verifyNotEmpty(item.excludedWrapCpis);
                tc.verifyTrue(all(ismember([item.excludedWrapCpis(:);item.loErrorCpis(:)],item.excludedCpis)));
                tc.verifyEqual(item.excludedCpis,setdiff(item.rawCpis,item.selectedCpis));
            end
            tc.verifyEqual(vertcat(info.mergedCpis),(0:9).');
            if framesPerBatch==3
                tc.verifyEmpty(saved.deduplicatedEpochsSec);
                tc.verifyEqual(saved.deduplicatedRvEpochsSec,[0.4;0.8;1.2;1.6],'AbsTol',1e-12);
            else
                tc.verifyEqual(info(end).batchEpochsSec,[1.6;1.8;2],'AbsTol',1e-12);
                tc.verifyEqual(saved.deduplicatedEpochsSec,1.8,'AbsTol',1e-12);
                tc.verifyEqual(saved.deduplicatedRvEpochsSec,[0.6;1.2;1.6;1.8],'AbsTol',1e-12);
            end
        end

        function test_cyclic_wire_offset_and_fifo_lag(tc)
            %TEST_CYCLIC_WIRE_OFFSET_AND_FIFO_LAG 验证两批外层帧号归零后的自动合并。
            % 功能说明：第一批读 viewer，第二批仅有标准文件名。两批均有重复
            %   描述符和逆序清单，CPI 与外层帧号独立。第二批舍弃前五帧后超限。
            % 输入参数：tc 为 1×1 测试实例。
            % 输出参数：无，核对告警及评估继续生成的 JSON 溯源信息。
            dirs = fullfile(tc.folder,"reset_"+(1:2));
            delaysMs = {[34 34 34 34 34 70 70 70 70 70], ...
                [52 52 52 52 52 67 68 69 85 86 87 88]};
            for b = 1:2
                mkdir(dirs(b));
                write_cyclic_batch(dirs(b),(0:2)*0.2+(b-1)*0.4,numel(delaysMs{b}), ...
                    [],b==2,b,delaysMs{b}*1e6);
            end
            cfg = struct('sessionDirs',dirs,'sessionDir',fullfile(tc.folder,'merged'), ...
                'batchFrameSelection','cyclic','expectedCycleLength',3,'cyclicEpochStepSec',0.2, ...
                'targetIds',0,'noPlots',true,'dopplerCarrierHz',12e9);
            tc.verifyWarning(@() bench_eval_md_zt(cfg),'bench:FifoLag');
            files = dir(fullfile(cfg.sessionDir,'eval_md','eval_md_*.json'));
            tc.assertNumElements(files,1);
            saved = jsondecode(fileread(fullfile(files.folder,files.name),'Encoding','UTF-8'));
            tc.verifyFalse(isfield(saved.options,'hrrpFrameIds'));
            tc.verifyEqual(saved.mergedEpochsSec,(1:4).'*0.2,'AbsTol',1e-12);
            tc.verifyEqual(saved.mergedRvEpochsSec,(0:4).'*0.2,'AbsTol',1e-12);
            tc.verifyEqual(saved.sessionMeta.dopplerCarrierHz,12e9,'RelTol',1e-12);
            batches = saved.sourceBatches;
            tc.verifyEqual([batches.steadyTxToBinMs],[52 85]);
            tc.verifyEqual([batches.fifoLagWarning],[false true]);
            for b = 1:2
                n = numel(delaysMs{b});
                ids = 143408+(0:n-1).';
                tc.verifyEqual(batches(b).wireIdAlignmentSource,'manifest_q5_offset');
                tc.verifyEqual(batches(b).wireIdOffset,143408);
                tc.verifyEqual(batches(b).sourceCpis,2+8*(0:n-1).');
                tc.verifyEqual(batches(b).hrrpFrameIds,ids);
                tc.verifyEqual(batches(b).rvFrameIds,ids);
                tc.verifyEqual(saved.batchCyclicInfo(b).relayRvFrameIds,ids-1);
            end
        end

        function test_manifest_offset_candidates(tc)
            %TEST_MANIFEST_OFFSET_CANDIDATES 验证单帧全槽匹配、因果边界和显式优先。
            % 功能说明：伪候选分别错一个 Q5、晚发 1 ns 或早发 500 ms。
            %   制造平票后不得猜测偏移，显式传帧号时仍计算稳态时延。
            % 输入参数：tc 为 1×1 测试实例。
            % 输出参数：无，核对来源、偏移、时延和告警标志。
            batchDir = fullfile(tc.folder,'candidates');
            mkdir(batchDir);
            write_cyclic_batch(batchDir,(0:2)*0.2,1,[],true,2,70e6);
            path = fullfile(batchDir,'frame_manifest.jsonl');
            row = jsondecode(fileread(path));
            stamp = textscan(row.hrrp_tx_unix_ns,'%d64',1);
            rxNs = stamp{1}+70000000;
            rows = repmat(row,4,1);
            for j = 2:4
                rows(j).hrrp_frame_id = row.hrrp_frame_id+j;
                rows(j).rv_frame_id = row.rv_frame_id+j;
            end
            rows(2).targets_q5(2,2) = rows(2).targets_q5(2,2)+1;
            rows(3).hrrp_tx_unix_ns = sprintf('%d',rxNs+1);
            rows(4).hrrp_tx_unix_ns = sprintf('%d',rxNs-500000000);
            writelines(arrayfun(@(r) string(jsonencode(r)),rows),path);
            cfg = struct('sessionDirs',batchDir,'batchFrameSelection','all','epochStepSec',0.2, ...
                'targetIds',0,'noPlots',true);
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sourceBatches.wireIdOffset,143408);
            tc.verifyEqual(out.sourceBatches.steadyTxToBinMs,70);
            tc.verifyFalse(out.sourceBatches.fifoLagWarning);
            rows(3).hrrp_tx_unix_ns = sprintf('%d',rxNs);
            writelines(arrayfun(@(r) string(jsonencode(r)),rows),path);
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sourceBatches.wireIdAlignmentSource,"direct");
            tc.verifyEqual(out.sourceBatches.wireIdOffset,0);
            tc.verifyTrue(isnan(out.sourceBatches.steadyTxToBinMs));
            cfg.hrrpFrameIds = row.hrrp_frame_id;
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sourceBatches.wireIdAlignmentSource,"explicit");
            tc.verifyEqual(out.sourceBatches.steadyTxToBinMs,70);
            tc.verifyFalse(out.sourceBatches.fifoLagWarning);
            % viewer 已有目的帧号时直接命中，短文件名只提供接收时间。
            cfg = rmfield(cfg,'hrrpFrameIds');
            file = dir(fullfile(batchDir,'cpi_*.bin'));
            movefile(fullfile(batchDir,file.name),fullfile(batchDir,sprintf('cpi_2_%d.bin',rxNs)));
            viewer = struct('cpi',2,'frame',row.hrrp_frame_id);
            writelines(string(jsonencode(viewer)),fullfile(batchDir,'hrrp_frames.jsonl'));
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sourceBatches.wireIdAlignmentSource,"direct");
            tc.verifyEqual(out.sourceBatches.hrrpFrameIds,row.hrrp_frame_id);
            tc.verifyEqual(out.sourceBatches.steadyTxToBinMs,70);
        end

        function test_cyclic_without_plan(tc)
            %TEST_CYCLIC_WITHOUT_PLAN 验证无 AWG 记录时的步长与重叠回退。
            % 功能说明：分别验证等步长默认推算和显式全局计划恢复短尾批。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查缺参报错和合并后的逐帧时刻。
            dirs = fullfile(tc.folder,"fallback_"+(1:2));
            for b = 1:2
                mkdir(dirs(b));
                write_cyclic_batch(dirs(b),(0:2)*0.2+(b-1)*0.4,10,[],false);
            end
            cfg = struct('sessionDirs',dirs,'batchFrameSelection','cyclic','noPlots',true, ...
                'cyclicStrategy','merge_cycles','expectedCycleLength',3);
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:CyclicPlan');
            cfg.cyclicEpochStepSec = 0.2;
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.mergedEpochsSec,(1:4).'*0.2,'AbsTol',1e-12);
            tc.verifyEqual(out.mergedRvEpochsSec,(0:4).'*0.2,'AbsTol',1e-12);
            tc.verifyEmpty(out.batchCyclicInfo(1).selectedCycleIndex);
            cfg = rmfield(cfg,'cyclicEpochStepSec');
            cfg.epochStepSec = 0.2;
            cfg.overlapFrames = 1;
            cfg.expectedCycleLength = 4;
            cfg.frameEpochsSec = 0:0.2:0.8;
            cfg.sessionDirs(1) = fullfile(tc.folder,"four");
            mkdir(cfg.sessionDirs(1));
            write_cyclic_batch(cfg.sessionDirs(1),(0:3)*0.2,12,[],false);
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual([out.batchCyclicInfo.cycleLength],[4 3]);
            tc.verifyEqual(out.mergedEpochsSec,(1:4).'*0.2,'AbsTol',1e-12);
            tc.verifyEqual(out.deduplicatedEpochsSec,0.6,'AbsTol',1e-12);
        end

        function test_cyclic_overlap_quality(tc)
            %TEST_CYCLIC_OVERLAP_QUALITY 验证微秒容差以及双流独立择优。
            % 功能说明：第二次采集多一个目标，第二相位每圈均有本振错误。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查两路实际入选的源帧及其精确时刻。
            dirs = fullfile(tc.folder,"quality_"+(1:2));
            delta = 0.5e-6;
            for b = 1:2
                mkdir(dirs(b));
                times = (0:2)*0.2+(b-1)*delta;
                plan = struct('targetModel','zxt4','epochStepSec',0.2,'cycleLength',3, ...
                    'batchEpochsSec',times,'isarDelaySec',0.0012);
                writelines(string(jsonencode(plan)),fullfile(dirs(b),'awg_cyclic_batch.json'));
                bad = [];
                if b==2, bad = 3:3:9; end
                write_cyclic_batch(dirs(b),times,10,bad,false,b);
            end
            out = bench_eval_md_zt(struct('sessionDirs',dirs,'batchFrameSelection','cyclic', ...
                'noPlots',true,'targetIds',0));
            tc.verifyEqual(out.mergedEpochsSec,[0.2;0.4+delta],'AbsTol',1e-12);
            tc.verifyEqual(out.mergedRvEpochsSec,[delta;0.2;0.4+delta],'AbsTol',1e-12);
            tc.verifyEqual(out.batchCyclicInfo(1).mergedCpis,0);
            tc.verifyEqual(out.batchCyclicInfo(2).mergedCpis,1);
            tc.verifyEqual(numel(out.batchCyclicInfo(2).retainedRvFrameIds),2);
        end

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

function write_cyclic_batch(folder,times,n,bad,startAtFirst,numTargets,delayNs)
%WRITE_CYCLIC_BATCH 合成循环回放会话，独立编号并逆序写入目的帧清单。
% 功能说明：首相位锁存上一周期末尾的错误外推，RV 始终对应当前相位。
%   LO 报错帧破坏回波。首相位起采的批次省略 viewer，使用标准 UDP 文件名。
% 输入参数：folder 为已有目录，times 为批内 RV 历元向量 (s)，n 为采集帧数，
%   bad 为 LO 报错的一基下标向量或 []，startAtFirst 为是否从首相位开始的
%   逻辑量，numTargets 为目标数（默认 1）。可选 delayNs 为逐帧时延向量
%   (ns，默认 [])，非空时模拟 .2 从 0 开始计数且 .3 偏移 +143408。
% 输出参数：无，在临时目录生成 BIN、CSV 与 JSONL。
if nargin<6 || isempty(numTargets), numTargets = 1; end
if nargin<7, delayNs = []; end
k = numel(times);
viewer = strings(n,1);
manifest = strings(n,1);
csv = strings(numTargets,n);
offsetsM = (0:numTargets-1)*2000;
for j = 1:n
    phase = mod(j-2+startAtFirst,k)+1;
    t = times(phase);
    cpi = 2+8*(j-1);
    wire = 70+j;
    outer = wire;
    rxNs = j;
    if ~isempty(delayNs)
        outer = j-1;
        wire = outer+143408;
        txNs = int64(1700000000000000000)+int64(33200000*j+123);
        rxNs = txNs+int64(delayNs(j));
    end
    csv(:,j) = compose("%d,%d,%.5f,-375",wire*ones(numTargets,1), ...
        (0:numTargets-1).',round((12000+offsetsM.'-375*t)*32)/32);
    if phase==1, t = times(end)+0.2; end
    t = t+0.0012;
    rangeM = round((12000-375*t)*32)/32;
    [iq,lo] = synthetic_frame(t,rangeM,-375,true);
    lo.hrrp_frame_id = wire;
    lo.rv_frame_id = wire-1;
    lo.dt_sec = 0.2012;
    lo.status = 'sent';
    if ~isempty(delayNs)
        lo.targets_q5 = [round((rangeM+offsetsM.')*32),-375*32*ones(numTargets,1)];
        lo.hrrp_tx_unix_ns = txNs;
        if startAtFirst, lo.hrrp_tx_unix_ns = sprintf('%d',txNs); end
    end
    if ismember(j,bad)
        lo.status = 'lo_error';
        lo.lo_error = 'timeout';
        iq(:) = 0;
    end
    write_bin(folder,cpi,rangeM+offsetsM,-375*ones(1,numTargets),repmat(iq,1,1,numTargets));
    if startAtFirst || ~isempty(delayNs)
        movefile(fullfile(folder,"cpi_"+cpi+".bin"), ...
            fullfile(folder,sprintf('cpi_%08x_frame_%08x_%d.bin',cpi,outer,rxNs)));
    end
    viewer(j) = jsonencode(struct('cpi',cpi,'frame_id',outer));
    manifest(j) = jsonencode(lo);
end
if ~startAtFirst, writelines(viewer,fullfile(folder,'hrrp_frames.jsonl')); end
writelines(flipud(manifest),fullfile(folder,'frame_manifest.jsonl'));
writelines(["frame_id,target_index,range_m,vel_mps";csv(:)],fullfile(folder,'rv_frames.csv'));
end

function evaluation = check_cyclic_evaluation(session,opts)
%CHECK_CYCLIC_EVALUATION 在真实 MD_ZT 入口前后检查独立时基。
% 功能说明：核对当前帧 RV、错配剔除和 LO 传递，复查实际加速度拟合记录。
% 输入参数：session 为内存会话，opts 为评估选项标量结构。
% 输出参数：evaluation 为 MD_ZT 原始评估结果结构。
assert(opts.cyclicMode=="off" && ~isfield(opts,'frameEpochsSec'));
rv = session.rvMeasurements;
times = (0:10)*0.2;
assert(max(abs([rv.epochSec]-times))<1e-12 && isequal([rv.rangeM],12000-375*times));
for j = 1:10
    f = session.hrrpFrames{j};
    t = times(j+1)+0.0012;
    assert(f.cpi==j-1 && abs(f.epochSec-t)<1e-12 && f.rangeM==round((12000-375*t)*32)/32);
    assert(strcmp(f.status,'sent') && f.lo_step_ticks_10(1)==-1);
end
evaluation = md_zt_eval_measured_session(session,opts);
record = evaluation.perTarget.fitRecord;
assert(all(record.isCount) && max(abs(record.epochSec-times.'))<1e-12);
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
%WRITE_BIN 将多槽距离像编码为接收器的 HRRP v1 格式。
% 功能说明：写入对齐的小端头、Q5 描述符及逐脉冲交织的 int32 I/Q。
% 输入参数：folder 为目录，cpi 为帧号，rangeM、velocityMps 为 1×N 距速 (m、m/s)，
%   iq 为复数矩阵，完整载荷尺寸为 32×1024×N。
% 输出参数：无，写入临时文件。
[fid,msg] = fopen(fullfile(folder,"cpi_"+cpi+".bin"),'wb','ieee-le');
assert(fid>=0,'%s',msg);
guard = onCleanup(@() fclose(fid));
fwrite(fid,'HRRP','char');
n = numel(rangeM);
header = 8*ceil((16+12*n)/8);
fwrite(fid,[1 n],'uint8');
fwrite(fid,header,'uint16');
fwrite(fid,[cpi 32*1024*8*n],'uint32');
fwrite(fid,[0:n-1;round(rangeM*32);round(velocityMps*32)],'int32');
fwrite(fid,zeros(1,header-16-12*n),'uint8');
words = reshape(permute(iq,[2 1 3]),1,[]);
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
