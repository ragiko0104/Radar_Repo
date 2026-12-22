classdef test_bench_matlab_wrappers < matlab.unittest.TestCase
    %TEST_BENCH_MATLAB_WRAPPERS 三机箱封装的离线回归测试。
    % 功能说明：仅使用模拟客户端、仪器驱动 mock、合成距离像和模拟评估函数。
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
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root,'bench','matlab')));
            fpgaRoot = getenv('FPGA_ROOT');
            if isempty(fpgaRoot), fpgaRoot = 'D:\FPGAProj\47DR_ISAR_HRRP_UDP'; end
            scripts = fullfile(fpgaRoot,'repo','script');
            if isfile(fullfile(scripts,'read_hrrp.m'))
                tc.applyFixture(matlab.unittest.fixtures.PathFixture(scripts));
            end
        end
    end

    methods (TestMethodSetup)
        function create_session(tc)
            fixture = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            tc.folder = fixture.Folder;
        end
    end

    methods (Test)
        function test_target_truth_config(tc)
            sim = rv_isar_default_config();
            defaults = fullfile(fileparts(which('bench_apply_targets_config')),'..','profiles','targets_default10.json');
            [standard,summary] = bench_apply_targets_config(sim,struct('targetsJson',defaults));
            tc.verifyEqual(summary.targetCount,10);
            tc.verifyEqual(standard.targets.R0,sim.targets.R0);
            tc.verifyEqual(standard.targets.v_Mach,sim.targets.v_Mach,'AbsTol',1e-13);
            tc.verifyEqual(standard.targets.a_g,sim.targets.a_g,'AbsTol',1e-13);
            subset = bench_apply_targets_config(sim,struct('targetIndices',[5 1 3]));
            selected = rv_isar_build_scene(subset);
            tc.verifyEqual(selected.truth.R0,sim.targets.R0([5 1 3]));
            rows = struct('R0_m',{10500,20500,40500},'v_radial_mps',{-135,245.25,330}, ...
                'a_radial_mps2',{10,-7.25,0},'v_Mach',0,'a_g',1);
            custom = bench_apply_targets_config(subset,struct('customTargets',rows));
            tc.verifyEmpty(custom.targets.targetIndices);
            scene = rv_isar_build_scene(custom);
            tc.verifyEqual(scene.truth.R0,[10500;20500;40500]);
            tc.verifyEqual(scene.truth.v_radial0,[-135;245.25;330],'AbsTol',1e-11);
            tc.verifyEqual(scene.truth.a_radial,[10;-7.25;0],'AbsTol',1e-12);
            file = fullfile(tc.folder,'motion.json');
            relative = struct('R0_m',{7040,30500,62050},'v_Mach',{1.5,-0.2,0},'a_g',{-3,1.5,0.2});
            write_text(file,jsonencode(relative));
            custom = bench_apply_targets_config(sim,struct('targetsJson',file));
            scene = rv_isar_build_scene(custom);
            tc.verifyEqual(scene.truth.R0,[7040;30500;62050]);
            tc.verifyEqual(scene.truth.v_radial0,[1.5;-0.2;0]*sim.constants.Mach*cosd(45),'AbsTol',1e-11);
            tc.verifyEqual(scene.truth.a_radial,[-3;1.5;0.2]*sim.constants.g*cosd(45),'AbsTol',1e-12);
            write_text(file,'{"targets":[{"R0_m":0,"v_Mach":1},{"R0_m":15000,"v_radial_mps":-1,"a_g":2}]}');
            custom = bench_apply_targets_config(sim,struct('targetsJson',file));
            tc.verifyEqual(custom.targets.a_g,[0;2]);
            tc.verifySize(custom.targets.v_Mach,[2 1]);
        end

        function test_invalid_targets(tc)
            sim = rv_isar_default_config();
            row = struct('R0_m',10000,'v_Mach',1);
            for n = [0 11]
                cfg = struct('customTargets',repmat(row,n,1));
                tc.verifyError(@() bench_apply_targets_config(sim,cfg),'bench:TargetCount');
            end
            file = fullfile(tc.folder,'empty.json');
            write_text(file,'{"targets":[]}');
            tc.verifyError(@() bench_apply_targets_config(sim,struct('targetsJson',file)),'bench:TargetCount');
            tc.verifyError(@() bench_apply_targets_config(sim,struct('targetIndices',[2 2])),'bench:TargetIndices');
            tc.verifyError(@() bench_apply_targets_config(sim,struct('targetsJson',file, ...
                'targetIndices',2)),'bench:TargetSource');
            tc.verifyError(@() bench_apply_targets_config(sim,struct('customTargets', ...
                rmfield(row,'v_Mach'))),'bench:TargetField');
            row.R0_m = -1;
            tc.verifyError(@() bench_apply_targets_config(sim,struct('customTargets',row)),'bench:TargetRange');
        end

        function test_targets_json_utf8_bom(tc)
            file = fullfile(tc.folder,'targets_bom.json');
            write_text(file,[char(65279) '{"targets":[{"R0_m":1234,"v_Mach":0.25}]}']);
            custom = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',file));
            tc.verifyEqual(custom.targets.R0,1234);
            tc.verifyEqual(custom.targets.v_Mach,0.25);
        end

        function test_awg_custom_mock(tc)
            file = fullfile(tc.folder,'targets_truth.json');
            rows = struct('R0_m',{10000,20000},'v_radial_mps',{500,-100},'a_radial_mps2',{-5,4});
            write_text(file,jsonencode(struct('targets',rows)));
            out = bench_awg_tx(struct('useMock',true,'targetsJson',file));
            tc.verifyEqual(out.targetCount,2);
            tc.verifyEqual([out.targets.v_radial_mps],[500 -100],'AbsTol',1e-11);
            tc.verifyTrue(out.awg.useMock);
            tc.verifyGreaterThan(out.upload.totalBytesSent,0);
        end

        function test_awg_single_mock(tc)
            cfg = struct('waveform','zxt4','useMock',true,'targetIndices',1, ...
                'resultJsonPath',fullfile(tc.folder,'upload.json'));
            file = fullfile(tc.folder,'input.json');
            write_text(file,jsonencode(cfg));
            out = bench_awg_tx(file);
            tc.verifyEqual(out.epochSec,0);
            tc.verifyEqual(out.targetCount,1);
            tc.verifyEqual(out.awg.ipAddress,"192.168.1.3");
            tc.verifyEqual(out.awg.amplitudeVpp,[0.5 0.8 1]);
            tc.verifyEqual(out.awg.offsetV,[0 0.4 0.5]);
            tc.verifyEqual([out.awg.ch3MarkerType,out.awg.ch4MarkerType],["frame_sync","frame_sync"]);
            tc.verifyTrue(out.awg.useMock);
            saved = jsondecode(fileread(cfg.resultJsonPath));
            tc.verifyEqual(saved.epochSec,0);
            tc.verifyGreaterThan(saved.upload.totalSamples,0);
            tc.verifyEqual(saved.upload.totalBytesSent,2*out.upload.totalSamples);
            tc.verifyEqual(string(saved.upload.markerMode),"ch3_ch4");
            cfg.amplitudeVpp = [0.5 2 3];
            tc.verifyError(@() bench_awg_tx(cfg),'bench:AwgConfig');
            cfg = rmfield(cfg,'amplitudeVpp');
            cfg.awg.offsetV = [0 0.8 1.5];
            tc.verifyError(@() bench_awg_tx(cfg),'bench:AwgConfig');
        end

        function test_awg_epoch_mock(tc)
            %TEST_AWG_EPOCH_MOCK 验证指定历元的单帧模拟上传。
            % 功能说明：核对波形计划、结果 JSON 中的 RV 起始历元和上传完成标记。
            % 输入参数：tc - 1×1 test_bench_matlab_wrappers 测试实例。
            % 输出参数：无，由测试框架记录断言结果。
            cfg = struct('waveform','zxt4','useMock',true,'targetIndices',1, ...
                'epochSec',0.2,'resultJsonPath',fullfile(tc.folder,'epoch_upload.json'));
            logText = evalc('out = bench_awg_tx(cfg);');
            tc.verifyTrue(contains(logText,'AWG_TX_DONE'));
            tc.verifyTrue(out.awg.useMock);
            tc.verifyGreaterThan(out.upload.totalBytesSent,0);
            tc.verifyEqual(out.epochSec,0.2);
            saved = jsondecode(fileread(cfg.resultJsonPath));
            tc.verifyEqual(saved.epochSec,0.2);
        end

        function test_awg_invalid_epoch(tc)
            %TEST_AWG_INVALID_EPOCH 验证单帧历元的取值范围和维度。
            % 功能说明：检查模拟上传前对非法历元的拒绝行为。
            % 输入参数：tc - 1×1 test_bench_matlab_wrappers 测试实例。
            % 输出参数：无，由测试框架记录断言结果。
            cfg = struct('waveform','zxt4','useMock',true,'epochSec',-0.1);
            tc.verifyError(@() bench_awg_tx(cfg),'MATLAB:expectedNonnegative');
            cfg.epochSec = NaN;
            tc.verifyError(@() bench_awg_tx(cfg),'MATLAB:expectedFinite');
            cfg.epochSec = 1i;
            tc.verifyError(@() bench_awg_tx(cfg),'MATLAB:expectedReal');
            cfg.epochSec = [0 0.2];
            tc.verifyError(@() bench_awg_tx(cfg),'MATLAB:expectedScalar');
        end

        function test_awg_rv_rf_mock(tc)
            cfg = struct('waveform','rv_rf','useMock',true, ...
                'resultJsonPath',fullfile(tc.folder,'rv_upload.json'));
            out = bench_awg_tx(cfg);
            tc.verifyEqual(out.waveform,"rv_rf");
            tc.verifyEqual(out.epochSec,0);
            tc.verifyEqual(out.targetModel,"zxt4");
            tc.verifyEqual(out.targetCount,10);
            tc.verifyFalse(out.applyMicroMotion);
            tc.verifyEqual(out.upload.totalSamples,76800000);
            tc.verifyEqual(out.upload.totalBytesSent,153600000);
            tc.verifyEqual(out.awg.markerMode,"ch3_ch4");
            tc.verifyEqual([out.awg.ch3MarkerType,out.awg.ch4MarkerType],["frame_sync","frame_sync"]);
            tc.verifyEqual(out.awg.amplitudeVpp,[0.5 0.8 1.0]);
            tc.verifyEqual(out.awg.offsetV,[0 0.4 0.5]);

            cfg.targetsJson = fullfile(tc.folder,'targets_truth.json');
            write_text(cfg.targetsJson,'[{"id":8,"R0_m":10050,"v_radial_mps":555}]');
            cfg.applyMicroMotion = true;
            bench_awg_tx(cfg);
            saved = jsondecode(fileread(cfg.resultJsonPath));
            tc.verifyTrue(saved.applyMicroMotion);
            tc.verifyEqual(saved.targetCount,1);
            tc.verifyEqual(saved.targets.id,8);
            tc.verifyEqual(saved.upload.totalSamples,out.upload.totalSamples);
            cfg.offsetV = [0 0 0];
            tc.verifyError(@() bench_awg_tx(cfg),'bench:AwgConfig');
        end

        function test_awg_multiframe_mock(tc)
            cfg = struct('sessionDir',tc.folder,'waveform','multiframe','targetIndices',1, ...
                'useMock',true,'frameEpochsSec',[0 0.2 0.4],'scheduleOnly',true, ...
                'firstFrameId',2^32-1,'resultJsonPath',fullfile(tc.folder,'plan.json'));
            logText = evalc('out = bench_awg_tx(cfg);');
            tc.verifyTrue(contains(logText,'AWG_SCHEDULE_DONE'));
            tc.verifyFalse(isfield(out,'epochSec'));
            tc.verifyEqual(out.numBatches,3);
            tc.verifyEmpty(out.upload);
            path = fullfile(tc.folder,'epoch_schedule.json');
            original = fileread(path);
            plan = jsondecode(original);
            tc.verifyEqual(plan.epochs,[0;0.2;0.4]);
            tc.verifyEqual([plan.batches.first_frame_id],[2^32-1 0 1]);
            changed = cfg;
            changed.frameEpochsSec(end) = 0.6;
            tc.verifyError(@() bench_awg_tx(changed),'hil:ExistingSchedule');
            cfg.scheduleOnly = false;
            cfg.batchIndex = 1;
            cfg.resultJsonPath = fullfile(tc.folder,'batch.json');
            upload = bench_awg_tx(cfg);
            tc.verifyEqual(upload.upload.totalSamples,plan.batches(1).samples_awg);
            tc.verifyEqual(fileread(path),original);
        end

        function test_awg_full_plan_offline(tc)
            % 仅规划，绝不进入仪器连接分支。完整帧点数超过十进制 2e9。
            cfg = struct('waveform','multiframe','sessionDir',tc.folder,'scheduleOnly',true);
            tc.verifyError(@() bench_awg_tx(cfg),'hil:BatchCapacity');
            cfg.maxBatchSamplesAwg = 2124800000;
            out = bench_awg_tx(cfg);
            tc.verifyEqual(out.targetCount,10);
            tc.verifyEqual(out.numBatches,11);
            tc.verifyEqual(out.batches(1).samplesAwg,2124800000);
        end

        function test_md_summary(tc)
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md,'noPlots',true, ...
                'rcmcSearchRadiusBins',123,'tipGateSearchBoundsM',[-0.7 -0.2], ...
                'tipGateRangeOffsetM',0.03,'targetIds',[0 3],'hrrpFrameIds',41:49, ...
                'frameEpochsSec',0:0.2:1.6);
            first = bench_eval_md_zt(cfg);
            original = fileread(first.jsonPath);
            tc.verifyEqual([first.summary.meetsMinEpochs],[true false]);
            tc.verifyEqual([first.summary.numFrames],[9 8]);
            tc.verifyEqual([first.summary.fittedAccelMps2],[-12 3]);
            rows = readtable(first.csvPath);
            tc.verifyEqual(rows.rangeFitRmsM,[0.02;0.04]);
            saved = jsondecode(original);
            tc.verifyEqual(saved.summary(1).selectedMode,'H2');
            second = bench_eval_md_zt(struct('sessionDir',tc.folder,'evalFcn',@mock_md));
            tc.verifyEqual(second.options.loOffsetUs,[]);
            tc.verifyNotEqual(first.jsonPath,second.jsonPath);
            tc.verifyNotEqual(first.csvPath,second.csvPath);
            tc.verifyEqual(fileread(first.jsonPath),original);
            tc.verifyEqual(numel(dir(fullfile(tc.folder,'eval_md','eval_md_*.csv'))),2);
            cfg.hrrpFrameIds = 41:48;
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:FrameCount');
        end

        function test_md_full_search_and_lo_offset(tc)
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md, ...
                'tipGateSearchBoundsM',[],'LoOffsetUs',-0.095);
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.tipGateSearchBoundsM,[]);
            tc.verifyEqual(out.options.loOffsetUs,-0.095);
            cfg = rmfield(cfg,'LoOffsetUs');
            cfg.loOffsetUs = 0;
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.loOffsetUs,0);
            cfg.loOffsetUs = NaN;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
        end

        function test_md_cyclic_auto(tc)
            file = fullfile(tc.folder,'targets_truth.json');
            write_text(file,'[{"R0_m":1000,"v_radial_mps":10},{"R0_m":2000,"v_Mach":2}]');
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md,'targetIds','auto', ...
                'cyclicMode','force','cyclicEpochStepSec',0.125,'expectedCycleLength',11, ...
                'cyclicStrategy','best_cycle','targetsJson',file);
            logText = evalc('out = bench_eval_md_zt(cfg);');
            tc.verifyTrue(contains(logText,'Cyclic unwrap: applied=1 firstFrame=41 lastFrame=62 K=11 selectedCycle=2'));
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(saved.cyclicInfo.numCompleteCycles,2);
            tc.verifyEqual(saved.cyclicInfo.excludedWrapCpis,[51;62]);
            tc.verifyEmpty(saved.options.targetIds);
            tc.verifyEqual(saved.options.cyclicMode,'force');
            tc.verifyEqual([saved.targets.R0_m],[1000 2000]);
            cfg.targetIds = [0 10];
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:TargetIds');
        end

        function test_dds_cycles(tc)
            for mode = ["A","B"]
                [prepare,history] = mock_board(mode,"");
                cfg = struct('mode',mode,'modelFile','unity','prepareFcn',prepare, ...
                    'resultJsonPath',fullfile(tc.folder,"result_" + mode + ".json"));
                result = bench_config_dds(cfg);
                method = "setMotionCycle";
                if mode == "B", method = "setBurstCycle"; end
                tc.verifyEqual(history(),["prepare","status","stop","clearQueue",method, ...
                    "arm","status","burstStatus","delete"]);
                tc.verifyEqual(result.burstStatus.motion,mode == "A");
                tc.verifyEqual(result.cycleMethod,method);
                saved = jsondecode(fileread(cfg.resultJsonPath));
                tc.verifyEqual(saved.burstStatus.silenceMs,1.2);
                tc.verifyEqual(saved.burstStatus.subframes,32);
            end
        end

        function test_dds_busy_recovery(tc)
            [prepare,history,client] = mock_board("A","busy");
            cfg = struct('modelFile','unity','prepareFcn',prepare,'clientFcn',client);
            result = bench_config_dds(cfg);
            tc.verifyEqual(history(),["prepare","client","preStop","preStatus","preStatus", ...
                "preClearQueue","preDelete","prepare","status","stop","clearQueue", ...
                "setMotionCycle","arm","status","burstStatus","delete"]);
            tc.verifyTrue(result.status.armed);
        end

        function test_dds_busy_timeout(tc)
            [prepare,history,client] = mock_board("A","stuck");
            cfg = struct('modelFile','unity','prepareFcn',prepare,'clientFcn',client);
            tc.verifyError(@() bench_config_dds(cfg),'bench:DdsBusy');
            calls = history();
            tc.verifyEqual(calls(1:3),["prepare","client","preStop"]);
            tc.verifyGreaterThan(nnz(calls == "preStatus"),1);
            tc.verifyTrue(all(calls(4:end-1) == "preStatus"));
            tc.verifyEqual(calls(end),"preDelete");
        end

        function test_dds_prepare_retry_limit(tc)
            [prepare,history,client] = mock_board("A","busyAgain");
            cfg = struct('modelFile','unity','prepareFcn',prepare,'clientFcn',client);
            tc.verifyError(@() bench_config_dds(cfg),'MultiLFM:Busy');
            tc.verifyEqual(history(),["prepare","client","preStop","preStatus","preStatus", ...
                "preClearQueue","preDelete","prepare"]);
            [cfg.prepareFcn,history,cfg.clientFcn] = mock_board("A","prepare");
            tc.verifyError(@() bench_config_dds(cfg),'mock:Prepare');
            tc.verifyEqual(history(),"prepare");
        end

        function test_dds_cycle_override(tc)
            for cycleMode = ["single","burst","motion"]
                mode = "A";
                if cycleMode == "motion", mode = "B"; end
                [prepare,history] = mock_board(cycleMode,"");
                cfg = struct('mode',mode,'cycleMode',cycleMode,'modelFile','unity','prepareFcn',prepare);
                if cycleMode == "single", cfg.silenceMs = 0; end
                result = bench_config_dds(cfg);
                tc.verifyEqual(result.cycleMode,cycleMode);
                tc.verifyEqual(result.burstStatus.motion,cycleMode == "motion");
                tc.verifyEqual(result.burstStatus.cyclic,cycleMode ~= "single");
                if cycleMode == "single"
                    tc.verifyEqual(result.burstStatus.silenceMs,0);
                    tc.verifyEqual(result.cycleMethod,"setBurstMode");
                end
                calls = history();
                tc.verifyEqual(calls(5),result.cycleMethod);
                tc.verifyEqual(calls(end),"delete");
            end
            cfg.cycleMethod = 'setBurstCycle';
            tc.verifyError(@() bench_config_dds(cfg),'bench:Cycle');
            [cfg.prepareFcn,history] = mock_board("single","cycle");
            cfg.cycleMode = "single";
            cfg.cycleMethod = "setBurstMode";
            tc.verifyError(@() bench_config_dds(cfg),'bench:DdsCycle');
            calls = history();
            tc.verifyEqual(calls(end),"delete");
        end

        function test_dds_failure_cleanup(tc)
            for fault = ["rf","cycle","arm"]
                [prepare,history] = mock_board("A",fault);
                cfg = struct('modelFile','unity','prepareFcn',prepare);
                ids = struct('rf','bench:DdsRF','cycle','bench:DdsCycle','arm','mock:Arm');
                tc.verifyError(@() bench_config_dds(cfg),ids.(fault));
                calls = history();
                tc.verifyEqual(calls(end),"delete");
                tc.verifyEqual(nnz(calls == "delete"),1);
                if fault == "rf", tc.verifyFalse(any(calls == "stop")); end
            end
        end

        function test_uxr_json_and_no_overwrite(tc)
            % 用 1 MSa/s 模拟波形头压缩测试数据量，仍按 200 MSa/s 配置仪器。
            t = (0:999)'/1e6;
            pulse = 0.1*sin(2*pi*55e3*t);
            values = [zeros(1200,1);repmat(pulse,32,1)];
            wave = struct('voltageV',values,'xinc',1e-6);
            rv = struct('voltageV',[pulse;zeros(200,1)],'xinc',1e-6);
            cfg = struct('sessionDir',tc.folder,'doAssess',true, ...
                'mockWaveforms',struct('CH1',wave,'CH2',rv));
            jsonPath = fullfile(tc.folder,'cfg.json');
            write_text(jsonPath,jsonencode(cfg));
            first = bench_uxr_capture(jsonPath);
            tc.verifyEqual(first.processMode,"none");
            tc.verifyEmpty(fieldnames(first.processing));
            tc.verifyEqual([first.channels.channel],["CH1","CH2"]);
            tc.verifyTrue(endsWith(first.channels(1).matPath,"_ch1.mat"));
            tc.verifyTrue(endsWith(first.channels(2).matPath,"_ch2.mat"));
            tc.verifyEqual(first.channels(2).assessment.expected,1);
            tc.verifyEqual(first.channels(1).assessment.complete,32);
            tc.verifyGreaterThan(first.channels(1).assessment.minSnrDb,25);
            tc.verifyEqual([first.channels.durationSec],[0.0332 0.0012],'AbsTol',1e-12);
            data = load(first.channels(1).matPath,'capture');
            tc.verifyTrue(any(data.capture.scpiLog == ":TIMebase:RANGe 0.0333"));
            tc.verifyTrue(any(data.capture.scpiLog == ":ACQuire:POINts:ANALog 6660000"));
            rvData = load(first.channels(2).matPath,'capture');
            tc.verifyTrue(any(rvData.capture.scpiLog == ":TIMebase:RANGe 0.0013"));
            tc.verifyTrue(any(rvData.capture.scpiLog == ":ACQuire:POINts:ANALog 260000"));
            tc.verifyEqual(rvData.capture.channel,2);
            tc.verifyEqual(string(data.capture.triggerSource),"AUX");
            tc.verifyTrue(any(contains(data.capture.scpiLog,'SLOPe NEG')));
            tc.verifyTrue(any(contains(data.capture.scpiLog,'LEVel AUX,0.4')));
            cfg.mockWaveforms.CH1.voltageV(1201:2200) = 0;
            cfg.triggerSource = "CHAN2";
            cfg.triggerSlope = "POS";
            cfg.triggerLevelV = 0.25;
            second = bench_uxr_capture(cfg);
            other = load(second.channels(1).matPath,'capture');
            tc.verifyTrue(all(ismember([":TRIGger:EDGE:SOURce CHAN2",":TRIGger:EDGE:SLOPe POS", ...
                ":TRIGger:LEVel CHAN2,0.25"],other.capture.scpiLog)));
            tc.verifyEqual(second.channels(1).assessment.complete,31);
            tc.verifyNotEqual(first.jsonPath,second.jsonPath);
            tc.verifyEqual(numel(dir(fullfile(tc.folder,'uxr','*.mat'))),4);
            summary = jsondecode(fileread(first.jsonPath));
            tc.verifyEqual(summary.channels(1).assessment.complete,32);
            tc.verifyTrue(all(isfile([first.channels.matPath])));
        end

        function test_uxr_process_rv(tc)
            scene = rv_isar_build_scene(rv_isar_default_config());
            wf = rvpath_derive_waveform(scene.cfgRV);
            [~,bb] = rvpath_generate_echo(scene.targets,scene.radarState,wf,scene.constants.c);
            volts = real(bb(:));
            mock.CH2 = struct('voltageV',volts,'yinc',max(abs(volts))/30000);
            cfg = struct('sessionDir',tc.folder,'channels','CH2','processMode','rv', ...
                'waveform','rv_rf','mockWaveforms',mock);
            out = bench_uxr_capture(cfg);
            rv = out.processing.rv;
            tc.verifyFalse(isfield(out.processing,'isar'));
            tc.verifyEqual([rv.expectedCount rv.detectedCount rv.matchedCount],[10 10 10]);
            tc.verifyEqual([rv.matchRate rv.paddedSamples],[1 0]);
            tc.verifyTrue(all(isfinite([rv.rangeMeanErrM rv.velocityMeanErrMps])));
            tc.verifyGreaterThanOrEqual(rv.rangeRmsErrM,abs(rv.rangeMeanErrM));
            tc.verifyGreaterThanOrEqual(rv.velocityRmsErrMps,abs(rv.velocityMeanErrMps));
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(saved.processing.rv.rangeRmsErrM,rv.rangeRmsErrM,'AbsTol',1e-12);
            cfg.processMode = "isar";
            other = bench_uxr_capture(cfg);
            tc.verifyEmpty(fieldnames(other.processing));
        end

        function test_uxr_process_isar_and_both(tc)
            file = fullfile(tc.folder,'targets_truth.json');
            rows = struct('id',{4,8},'R0_m',{10050,30050},'v_radial_mps',{17,25});
            write_text(file,jsonencode(struct('targets',rows)));
            % 用两个已知拍频填满 32 个 PRI，帧首保留完整 1.2 ms 静默窗。
            t = (0:199999)'/200e6;
            beat = single(0.2*sin(2*pi*20e6*t) + 0.1*sin(2*pi*45e6*t));
            mock.CH1 = [zeros(240000,1,'single');repmat(beat,32,1)];
            mock.CH2 = zeros(240000,1,'single');
            cfg = struct('sessionDir',tc.folder,'channels','CH1','processMode','isar', ...
                'targetsJson',file,'mockWaveforms',mock,'noPlots',true);
            out = bench_uxr_capture(cfg);
            s = out.processing.isar;
            tc.verifyEqual(s.segmentOffsetSec,1.2e-3,'AbsTol',1e-15);
            tc.verifyEqual([s.targetCount s.validCount s.paddedSamples],[2 2 0]);
            tc.verifyEqual([s.metrics.targetId],[4 8]);
            tc.verifyTrue(all(isfinite([s.metrics.normalizedEntropy])));
            tc.verifyEqual(s.loTrackingMode,"MOVING_QUANTIZED_400MHZ");
            tc.verifyEqual(s.rcmcRadius,250);
            tc.verifyEmpty(s.pngPaths);
            tc.verifyFalse(isfield(out.processing,'rv'));
            cfg.mode = 'B';
            cfg.processMode = 'both';
            cfg.channels = ["CH2","CH1"];
            cfg.noPlots = false;
            both = bench_uxr_capture(cfg);
            saved = jsondecode(fileread(both.jsonPath));
            tc.verifyEqual(saved.processing.isar.cropWindowMode,'MOVING_VELOCITY');
            tc.verifyEqual(saved.processing.isar.rcmcRadius,80);
            tc.verifyEqual([saved.processing.isar.metrics.targetId],[4 8]);
            tc.verifyTrue(isfile(both.processing.isar.pngPaths));
            tc.verifyEqual(saved.processing.rv.expectedCount,2);
            tc.verifyEqual(saved.processing.rv.matchRate,0);
            tc.verifyTrue(isnan(both.processing.rv.rangeRmsErrM));
        end

        function test_uxr_process_isar_no_signal(tc)
            cfg = struct('sessionDir',tc.folder,'channels','CH1','processMode','isar', ...
                'mockWaveforms',struct('CH1',zeros(6640000,1,'single')),'noPlots',true);
            out = bench_uxr_capture(cfg);
            s = out.processing.isar;
            tc.verifyEqual([s.targetCount s.validCount],[10 0]);
            tc.verifyFalse(any([s.metrics.valid]));
            tc.verifyEqual([s.metrics.targetId],0:9);
        end

        function test_uxr_trigger_jitter(tc)
            % 按旧记录长度模拟 200 MSa/s 单点偏移，保证首尾夹紧逻辑都被执行。
            tone = single([0;0.1;0;-0.1]);
            ch1 = [zeros(240000,1,'single');repmat(tone,32*50000,1)];
            ch2 = repmat(tone,60000,1);
            for originSec = [-5e-9 5e-9]
                mock.CH1 = struct('voltageV',ch1,'xinc',5e-9,'xorg',originSec);
                mock.CH2 = struct('voltageV',ch2,'xinc',5e-9,'xorg',originSec);
                out = bench_uxr_capture(struct('sessionDir',tc.folder,'doAssess',true,'mockWaveforms',mock));
                a = [out.channels.assessment];
                tc.verifyEqual([a.expected],[32 1]);
                tc.verifyEqual([a.complete],[32 1]);
                tc.verifyTrue(all([a.passed]));
                tc.verifyEqual(a(2).peakHz,60000*200e6/239999,'AbsTol',1e-6);
            end
        end

        function test_uxr_coverage_limits(tc)
            % 1 MSa/s 时 99% 为约束，10 MSa/s 时 64 点为约束。
            for fs = [1e6 10e6]
                width = round(fs*1.2e-3);
                limit = min(64,width/100);
                tone = repmat([0;0.1;0;-0.1],width/4,1);
                for missing = [limit limit+1]
                    mock.CH2 = struct('voltageV',tone(1:end-missing),'xinc',1/fs);
                    out = bench_uxr_capture(struct('sessionDir',tc.folder,'channels','CH2', ...
                        'doAssess',true,'mockWaveforms',mock));
                    a = out.channels.assessment;
                    tc.verifyEqual(a.passed,missing == limit);
                    tc.verifyEqual(isnan(a.snrDb),missing > limit);
                end
            end
        end

        function test_uxr_missing_mock(tc)
            cfg = struct('sessionDir',tc.folder,'channels','CH1', ...
                'mockWaveforms',struct('CH1',[]));
            tc.verifyError(@() bench_uxr_capture(cfg),'bench:Mock');
            for channels = ["CH3","CH4","CH2,ch2"]
                cfg.channels = channels;
                tc.verifyError(@() bench_uxr_capture(cfg),'bench:Channels');
            end
        end

        function test_single_custom_targets(tc)
            [iq,image] = sample_data();
            file = fullfile(tc.folder,'targets_truth.json');
            rows = struct('id',{4,7,8},'R0_m',{12100,23000,33000},'v_radial_mps',{250,400,-80});
            write_text(file,jsonencode(struct('targets',rows)));
            cfg = struct('sessionDir',tc.folder,'noPlots',true,'targetsJson',file, ...
                'measuredIq',repmat(iq,1,1,3),'referenceImages',repmat(image,1,1,3), ...
                'measuredMeta',struct('rangeQ27_5',32*[32990 12090 22990]));
            out = bench_eval_single_frame(cfg);
            tc.verifyEqual(out.targetCount,3);
            tc.verifyEqual([out.targets.id],[8 4 7]);
            tc.verifyEqual([out.metrics.targetId],0:2);
            tc.verifyEqual([out.metrics.truthId],[8 4 7]);
            tc.verifyEqual([out.metrics.ncc],ones(1,3),'AbsTol',1e-11);
            cfg.measuredIq = iq;
            cfg.referenceImages = image;
            cfg.measuredMeta.rangeQ27_5 = 32*23005;
            out = bench_eval_single_frame(cfg);
            tc.verifyEqual(out.targets.id,7);
            cfg.measuredIq = repmat(iq,1,1,4);
            tc.verifyError(@() bench_eval_single_frame(cfg),'bench:TargetCount');
        end

        function test_ncc_and_outputs(tc)
            [iq,image] = sample_data();
            cfg = struct('sessionDir',tc.folder,'measuredIq',cat(3,iq,iq), ...
                'measuredMeta',struct('cpi',41),'noPlots',true);
            % 实测图相对第二幅参考图的注入位移为距离 +71、方位 -13。
            cfg.referenceImages = cat(3,image,circshift(image,[13,-71]));
            result = bench_eval_single_frame(cfg);
            tc.verifyEqual([result.metrics.ncc],[1 1],'AbsTol',1e-11);
            tc.verifyEqual([result.metrics.shiftRgBins],[0 71]);
            tc.verifyEqual([result.metrics.shiftAzBins],[0 -13]);
            tc.verifyEqual([result.metrics.alignAzBins],[0 13]);
            tc.verifyEqual([result.metrics.alignRgBins],[0 953]);
            tc.verifyEmpty(result.pngPaths);
            tc.verifyEqual(result.loTrackingMode,"MOVING_QUANTIZED_400MHZ");
            rows = readtable(result.csvPath);
            tc.verifyEqual(rows.shiftRgBins,[0;71]);
            data = jsondecode(fileread(result.jsonPath));
            tc.verifyEqual(data.measuredMeta.cpi,41);
            tc.verifyEqual([data.metrics.shiftAzBins],[0 -13]);
            tc.verifyEqual(data.rcmcRadius,250);
            cfg.mode = 'B';
            second = bench_eval_single_frame(cfg);
            tc.verifyEqual(second.cropWindowMode,"MOVING_VELOCITY");
            tc.verifyEqual(second.rcmcRadius,80);
            tc.verifyNotEqual(result.csvPath,second.csvPath);
        end

        function test_complete_bin_selection(tc)
            % 仅当本机有配套 FPGA 仓库时，追加真实解码器集成检查。
            if isempty(which('read_hrrp')), return; end
            [iq,image] = sample_data();
            file = fullfile(tc.folder,'cpi_001.bin');
            write_bin(file,iq);
            write_text(fullfile(tc.folder,'cpi_002.bin'),'HRRP');
            cfg = struct('sessionDir',tc.folder,'referenceImages',image,'noPlots',true);
            scriptDir = fileparts(which('read_hrrp'));
            cfg.fpgaRoot = fullfile(scriptDir,'..','..');
            result = bench_eval_single_frame(cfg);
            tc.verifyEqual(result.binFile,file);
            tc.verifyEqual(result.metrics.ncc,1,'AbsTol',1e-11);
            cfg.binIndex = 1;
            result = bench_eval_single_frame(cfg);
            tc.verifyEqual(result.measuredMeta.cpi,23);
            cfg.binIndex = 2;
            tc.verifyError(@() bench_eval_single_frame(cfg),'bench:NoFrame');
            cfg.binFile = file;
            result = bench_eval_single_frame(cfg);
            tc.verifyEqual(result.metrics.shiftRgBins,0);
            cfg.fpgaRoot = tc.folder;
            tc.verifyError(@() bench_eval_single_frame(cfg),'bench:Reader');
        end
    end
end

function output = mock_md(folder,opts)
assert(isfolder(folder) && strcmp(opts.figureVisible,'off'));
if opts.cyclicMode == "force"
    assert(isempty(opts.targetIds) && opts.cyclicEpochStepSec == 0.125);
    assert(opts.expectedCycleLength == 11 && opts.cyclicStrategy == "best_cycle" && isfile(opts.targetsJson));
    output.cyclicInfo = struct('applied',true,'firstFrameId',41,'lastFrameId',62,'cycleLength',11, ...
        'numCompleteCycles',2,'selectedCycleIndex',2,'excludedWrapCpis',[51 62]);
elseif isempty(opts.tipGateSearchBoundsM)
    assert(isscalar(opts.loOffsetUs) && ismember(opts.loOffsetUs,[-0.095 0]));
elseif opts.enablePlot
    assert(opts.cyclicMode == "off" && opts.cyclicStrategy == "best_cycle");
    assert(isempty(opts.targetIds) && isequal(opts.tipGateSearchBoundsM,[-0.85 -0.36]));
    assert(opts.tipGateRangeOffsetM==0 && ~isfield(opts,'hrrpFrameIds') && ~isfield(opts,'frameEpochsSec'));
else
    assert(isequal(opts.targetIds,[0 3]) && isequal(opts.tipGateSearchBoundsM,[-0.7 -0.2]));
    assert(opts.rcmcSearchRadiusBins==123 && opts.tipGateRangeOffsetM==0.03);
    assert(isequal(opts.hrrpFrameIds,41:49) && isequal(opts.frameEpochsSec,0:0.2:1.6));
end
output.summaryTable = table([0;3],[9;8],[-12;3],[0.02;0.04],["H2";""], ...
    'VariableNames',{'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'});
end

function [prepare,history,client] = mock_board(mode,fault)
calls = strings(1,0);
prepare = @create;
history = @read_history;
client = @connect;
pollCount = 0;
silence = 0;
count = 0;
    function actions = read_history()
        actions = calls;
    end
    function note(action)
        calls(end+1) = action;
        if action == "arm" && fault == "arm", error('mock:Arm','mock'); end
    end
    function board = create(model,local,remote)
        assert(strcmp(model,'unity') && strcmp(local,'192.168.10.100') && strcmp(remote,'192.168.10.1'));
        note("prepare");
        if fault == "prepare", error('mock:Prepare','mock'); end
        if fault == "busyAgain" || (ismember(fault,["busy","stuck"]) && numel(calls) == 1)
            error('MultiLFM:Busy','mock');
        end
        board = struct('status',@state,'stop',@() note("stop"),'clearQueue',@() note("clearQueue"), ...
            'setMotionCycle',@(a,b) cycle("setMotionCycle",a,b), ...
            'setBurstCycle',@(a,b) cycle("setBurstCycle",a,b), ...
            'setBurstMode',@single_burst, ...
            'arm',@() note("arm"),'burstStatus',@burst,'delete',@() note("delete"));
    end
    function board = connect(local,remote)
        assert(strcmp(local,'192.168.10.100') && strcmp(remote,'192.168.10.1'));
        note("client");
        board = struct('stop',@() note("preStop"),'status',@pre_status, ...
            'clearQueue',@() note("preClearQueue"),'delete',@() note("preDelete"));
    end
    function st = pre_status()
        note("preStatus");
        pollCount = pollCount + 1;
        st = struct('busy',fault == "stuck" || pollCount == 1);
    end
    function st = state()
        note("status");
        st = struct('digitalDac',true,'rfReady',true,'rfFault',fault == "rf", ...
            'configured',true,'armed',true);
    end
    function cycle(name,a,b)
        note(name);
        silence = a;
        count = b;
    end
    function single_burst(enabled)
        assert(isequal(enabled,true));
        cycle("setBurstMode",0,32);
    end
    function bst = burst()
        note("burstStatus");
        bst = struct('enabled',true,'cyclic',mode ~= "single",'silenceMs',silence, ...
            'subframes',count,'motion',xor(ismember(mode,["A","motion"]),fault == "cycle"));
    end
end

function [iq,image] = sample_data()
stream = RandStream('mt19937ar','Seed',457);
iq = complex(randi(stream,101,32,1024)-51,randi(stream,101,32,1024)-51);
iq(:,100) = 500;
sim = rv_isar_default_config();
p = sim.isar.postprocess;
image = isarpath_azimuth_fft(isarpath_phase_compensate(iq,p),p);
end

function write_bin(file,iq)
fid = fopen(file,'w','ieee-le');
closeFile = onCleanup(@() fclose(fid));
fwrite(fid,'HRRP','char');
fwrite(fid,[1 1],'uint8');
fwrite(fid,32,'uint16');
fwrite(fid,[23 262144 0 0 0 0],'uint32');
words = reshape(iq.',1,[]);
fwrite(fid,[real(words);imag(words)],'int32');
end

function write_text(file,text)
fid = fopen(file,'w','n','UTF-8');
closeFile = onCleanup(@() fclose(fid));
fprintf(fid,'%s',text);
end
