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
            tc.verifyEqual(standard.isar,sim.isar);
            tc.verifyEqual(fieldnames(summary),{'targetCount';'targets'});
            tc.verifyEqual(fieldnames(summary.targets), ...
                {'id';'R0_m';'v_radial_mps';'a_radial_mps2';'v_Mach';'a_g'});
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

        function test_multimode10_profile(tc)
            profiles = fullfile(fileparts(which('bench_apply_targets_config')),'..','profiles');
            file = fullfile(profiles,'targets_multimode10_110km.json');
            [sim,summary] = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',file));
            doc = jsondecode(fileread(file,'Encoding','UTF-8'));
            tc.verifyEqual(summary.targetCount,10);
            tc.verifyEqual([summary.targets.id],0:9);
            tc.verifyEqual(sim.targets.R0,[10050;11550;13050;14550;16050;114050;115550;117050;118550;120050]);
            tc.verifyEqual(max(sim.targets.R0)-min(sim.targets.R0),110000);
            speeds = [3468 3505.78 3543.56 3581.33 3619.11 3656.89 3694.67 3732.44 3770.22 3808];
            accels = [-150 -145 -140 -135 -130 -125 -120 -115 -110 -101];
            tc.verifyEqual([summary.targets.v_radial_mps],speeds,'AbsTol',1e-12);
            tc.verifyEqual([summary.targets.a_radial_mps2],accels,'AbsTol',1e-12);
            tc.verifyEqual([doc.targets.v_Mach],speeds/(340*cosd(45)),'AbsTol',1e-13);
            tc.verifyEqual([doc.targets.a_g],accels/(10*cosd(45)),'AbsTol',1e-13);
            modes = ["spin" "coneSpin" "coneSpin" "swingSpin" "swingSpin" repmat("coneSwingSpin",1,5)];
            spin = [10 10 12 10 12 10 10 10 10 10];
            precession = [0 1 1.8 0 0 1 1.3 0.9 1.6 1.1];
            halfAngle = [0 7 5.5 0 0 7.5 6.5 6 5.5 7];
            swing = [0 0 0 1.5 2.2 1.8 2.5 2 2.8 2.3];
            amplitude = [0 0 0 11.5 11.5 4 4.5 5 4 4.5];
            tc.verifySize(sim.isar.perTargetMicroMotion,[10 1]);
            for k = 1:10
                expected = struct('bodyRotationMode',char(modes(k)),'spinFrequencyHz',spin(k));
                if precession(k)>0
                    expected.precessionFrequencyHz = precession(k);
                    expected.precessionHalfAngleDeg = halfAngle(k);
                end
                if swing(k)>0
                    expected.swingFrequencyHz = swing(k);
                    expected.swingAngleMinDeg = -amplitude(k);
                    expected.swingAngleMaxDeg = amplitude(k);
                end
                tc.verifyEqual(sim.isar.perTargetMicroMotion{k},expected);
                tc.verifyEqual(summary.targets(k).microMotion,expected);
            end
        end

        function test_per_target_cli_preview(tc)
            % 仅预演，核对启动脚本最终交给 bench_awg_cache_build 的参数。
            tc.assumeTrue(ispc,'台架 CLI 需要 Windows PowerShell。');
            bench = fileparts(fileparts(which('bench_apply_targets_config')));
            profile = fullfile(bench,'profiles','targets_multimode10_110km.json');
            library = fullfile(tc.folder,'cache preview');
            cmd = sprintf(['powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%s" ' ...
                'awg-cache start -DryRun -LibraryDir "%s" -TargetsJson "%s" ' ...
                '-MicroMotionMode perTarget -CompactZeroRuns -Epochs "0:0.1:1.7"'], ...
                fullfile(bench,'exp.ps1'),library,profile);
            [status,output] = system(cmd);
            tc.assertEqual(status,0,output);
            token = regexp(output,'MATLAB JSON ([^\r\n]+)','tokens','once');
            tc.assertNotEmpty(token,output);
            job = jsondecode(token{1});
            tc.verifyEqual(job.bodyRotationMode,'perTarget');
            tc.verifyTrue(job.compactZeroRuns);
            tc.verifyNumElements(job.frameEpochsSec,18);
            tc.verifyFalse(isfolder(library));
        end

        function test_partial_target_micro_motion(tc)
            file = fullfile(tc.folder,'mixed.json');
            write_text(file,['[{"R0_m":10050,"v_Mach":1},{"R0_m":11550,"v_radial_mps":2,' ...
                '"microMotion":{"bodyRotationMode":"constantBodyRate","omegaBody_B":[0,1,2]}}]']);
            [sim,summary] = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',file));
            tc.verifyEqual(sim.isar.perTargetMicroMotion,{struct(); ...
                struct('bodyRotationMode','constantBodyRate','omegaBody_B',[0 1 2])});
            tc.verifyEqual({summary.targets.microMotion}.',sim.isar.perTargetMicroMotion);
            decoded = jsondecode(jsonencode(summary));
            tc.verifyClass(decoded.targets,'struct');
            tc.verifyEqual(decoded.targets(1).microMotion,struct());
            rows = summary.targets;
            rows(2).microMotion = struct();
            [reset,legacy] = bench_apply_targets_config(sim,struct('customTargets',rows));
            tc.verifyFalse(isfield(reset.isar,'perTargetMicroMotion') || isfield(legacy.targets,'microMotion'));
        end

        function test_invalid_target_micro_motion(tc)
            sim = rv_isar_default_config();
            cfg.customTargets = struct('R0_m',10050,'v_Mach',1);
            invalid = {42,struct('badKey',1),repmat(struct(),2,1),struct('bodyRotationMode',"perTarget"), ...
                struct('bodyRotationMode',["spin","coneSpin"]),struct('spinFrequencyHz',-1), ...
                struct('spinFrequencyHz',NaN),struct('swingFrequencyHz',"1"), ...
                struct('precessionFrequencyHz',[1 2]),struct('precessionHalfAngleDeg',90), ...
                struct('swingAngleMinDeg',-90),struct('swingAngleMaxDeg',90), ...
                struct('swingAngleMinDeg',6),struct('swingAngleMinDeg',2,'swingAngleMaxDeg',1), ...
                struct('omegaBody_B',[0 Inf 0]),struct('omegaBody_B',[1 2])};
            for k = 1:numel(invalid)
                cfg.customTargets.microMotion = invalid{k};
                tc.verifyError(@() bench_apply_targets_config(sim,cfg),'bench:TargetMicroMotion');
            end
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
            tc.verifyFalse(any(isfield(second.options, ...
                {'phaseCompensationMode','tipGateReference','useFittedVelocityPrior','idCfg','rangeFitMethod','adcDelayUs','dopplerCarrierHz'})));
            tc.verifyTrue(isnan(second.sessionMeta.tipLeverM));
            tc.verifyEqual(second.sessionMeta.adcDelayUs,0);
            tc.verifyEqual(second.sessionMeta.phaseCompensationMode,"MODEL_CA");
            tc.verifyEqual(second.sessionMeta.tipGateReference,"prior");
            tc.verifyFalse(second.sessionMeta.useFittedVelocityPrior);
            tc.verifyEqual([second.identificationDetails.targetIndex],[0 3]);
            tc.verifyTrue(isfile(second.diagnosticsCsvPath) && isfile(second.workspaceMatPath));
            tc.verifyEmpty(second.isarGalleryPngPaths);
            tc.verifyNotEqual(first.jsonPath,second.jsonPath);
            tc.verifyNotEqual(first.csvPath,second.csvPath);
            tc.verifyEqual(fileread(first.jsonPath),original);
            tc.verifyEqual(numel(dir(fullfile(tc.folder,'eval_md','eval_md_*.csv'))),2);
            cfg.hrrpFrameIds = 41:48;
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:FrameCount');
        end

        function test_md_adc_delay(tc)
            %TEST_MD_ADC_DELAY 检查公共硬件时延的校验和归档回退。
            % 功能说明：评估器未返回时延时，留空取默认值，非空取显式值。
            % 输入参数：tc 为测试实例，adcDelayUs 单位为 µs。
            % 输出参数：无，检查评估选项、会话元数据和非法输入的错误标识。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md,'adcDelayUs',[]);
            out = bench_eval_md_zt(cfg);
            tc.verifyFalse(isfield(out.options,'adcDelayUs'));
            tc.verifyEqual(out.sessionMeta.adcDelayUs,0);
            for delayUs = [0 -0.25 0.50]
                cfg.adcDelayUs = single(delayUs);
                out = bench_eval_md_zt(cfg);
                tc.verifyEqual(out.options.adcDelayUs,delayUs);
                tc.verifyEqual(out.sessionMeta.adcDelayUs,delayUs);
            end
            for delayUs = [NaN Inf -Inf]
                cfg.adcDelayUs = delayUs;
                tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
            end
            cfg.adcDelayUs = 1i;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedReal');
            cfg.adcDelayUs = [0 1];
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedScalar');
            cfg.adcDelayUs = '0.50';
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:invalidType');
        end

        function test_md_frequency_bias(tc)
            %TEST_MD_FREQUENCY_BIAS 验证显式偏置优先级及数值校验。
            % 功能说明：直接传入 Hz 行向量，覆盖会话记录并归档为 double 列向量。
            % 输入参数：tc 为测试实例，frequencyBiasHz 单位为 Hz。
            % 输出参数：无，检查输出、JSON 及非法输入的错误标识。
            mkdir(fullfile(tc.folder,'logs'));
            write_text(fullfile(tc.folder,'logs','capture_meta.json'),'{"bias_khz":"50000"}');
            hz = [18 30 42 54 66]*1e6;
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md,'frequencyBiasHz',single(hz));
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.frequencyBiasHz,hz.');
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(saved.options.frequencyBiasHz,hz.');
            cfg.frequencyBiasHz = [1 0];
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedPositive');
            cfg.frequencyBiasHz = [1 Inf];
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
            cfg.frequencyBiasHz = 1i;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedReal');
            cfg.frequencyBiasHz = ones(2);
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedVector');
            cfg.frequencyBiasHz = '18000000';
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:invalidType');
        end

        function test_md_capture_bias(tc)
            %TEST_MD_CAPTURE_BIAS 验证单会话采集偏置的继承与缺省行为。
            % 功能说明：从 kHz 字符串还原循环表，拒绝损坏的采集记录。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查评估选项、工作区和错误标识。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md);
            mkdir(fullfile(tc.folder,'logs'));
            path = fullfile(tc.folder,'logs','capture_meta.json');
            write_text(path,'{"max_cpi_frames":15}');
            out = bench_eval_md_zt(cfg);
            tc.verifyFalse(isfield(out.options,'frequencyBiasHz'));
            write_text(path,'{"bias_khz":"18000,30000,42000,54000,66000"}');
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.frequencyBiasHz,[18;30;42;54;66]*1e6);
            saved = load(out.workspaceMatPath,'options');
            tc.verifyEqual(saved.options.frequencyBiasHz,out.options.frequencyBiasHz);
            for bad = {'0','100001','1.5','1,,2','1,',strjoin(string(1:17),',')}
                write_text(path,jsonencode(struct('bias_khz',bad{1})));
                tc.verifyError(@() bench_eval_md_zt(cfg),'bench:BiasKhz');
            end
        end

        function test_md_batch_bias(tc)
            %TEST_MD_BATCH_BIAS 验证合并时各输入会话的偏置一致性。
            % 功能说明：合成两批单帧数据，检查缺省、部分缺失、数值一致及槽序冲突。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查评估器实参、合并结果及错误标识。
            dirs = fullfile(tc.folder,["a","b"]);
            for batchDir = dirs
                mkdir(fullfile(batchDir,'logs'));
                write_bin(fullfile(batchDir,'cpi_23.bin'),zeros(32,1024));
            end
            cfg = struct('sessionDir',tc.folder,'sessionDirs',dirs,'epochStepSec',0.2, ...
                'evalFcn',@(~,opts) mock_md(tc.folder,opts));
            paths = fullfile(dirs,'logs','capture_meta.json');
            write_text(paths(1),'{}');
            out = bench_eval_md_zt(cfg);
            tc.verifyFalse(isfield(out.options,'frequencyBiasHz'));
            write_text(paths(2),'{"bias_khz":"18000,30000"}');
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:BiasMismatch');
            write_text(paths(1),'{"bias_khz":"018000, 30000"}');
            cfg.evalFcn = @check_bias;
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.frequencyBiasHz,[18e6;30e6]);
            write_text(paths(2),'{"bias_khz":"30000,18000"}');
            tc.verifyError(@() bench_eval_md_zt(cfg),'bench:BiasMismatch');
            cfg.frequencyBiasHz = [18e6;30e6];
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.mergedFrameCount,2);

            function output = check_bias(source,opts)
                %CHECK_BIAS 检查合并后传给评估器的频率偏置。
                % 功能说明：验证两帧共用同一偏置表，再返回模拟摘要。
                % 输入参数：source 为内存会话，opts 为评估选项，频率单位为 Hz。
                % 输出参数：output 为含摘要表的标量结构。
                tc.verifyNumElements(source.hrrpFrames,2);
                tc.verifyEqual(opts.frequencyBiasHz,[18e6;30e6]);
                output = mock_md(tc.folder,opts);
            end
        end

        function test_md_doppler_carrier(tc)
            %TEST_MD_DOPPLER_CARRIER 验证可选等效多普勒载频。
            % 功能说明：留空时保留上游默认值，非空时须为有限正实标量。
            % 输入参数：tc 为测试实例，dopplerCarrierHz 单位为 Hz。
            % 输出参数：无，检查透传字段和非法输入的错误标识。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md,'dopplerCarrierHz',[]);
            out = bench_eval_md_zt(cfg);
            tc.verifyFalse(isfield(out.options,'dopplerCarrierHz'));
            tc.verifyFalse(any(isfield(out.sessionMeta,{'dopplerCarrierHz','dopplerLambdaM'})));
            for hz = [0 -1]
                cfg.dopplerCarrierHz = hz;
                tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedPositive');
            end
            for hz = [NaN Inf -Inf]
                cfg.dopplerCarrierHz = hz;
                tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
            end
            cfg.dopplerCarrierHz = 1i;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedReal');
            cfg.dopplerCarrierHz = [12 13]*1e9;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedScalar');
            cfg.dopplerCarrierHz = '12e9';
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:invalidType');
        end

        function test_md_model_ca(tc)
            %TEST_MD_MODEL_CA 检查模型补偿参数与逐帧 RCMC 归档。
            % 功能说明：覆盖跨目标缺列、帧序不同及部分 CPI 缺失的情况。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查临时会话中的 JSON、CSV 和 MAT。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md_model_ca,'noPlots',true, ...
                'phaseCompensationMode','model_ca','useFittedVelocityPrior',true, ...
                'tipLeverM',0.874,'rangeFitMethod',"robust",'adcDelayUs',single(0.50), ...
                'dopplerCarrierHz',single(12e9));
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.sessionMeta.adcDelayUs,0.45);
            tc.verifyEqual(out.options.idCfg.tipLeverM,0.874);
            tc.verifyEqual(out.sessionMeta.tipLeverM,0.874);
            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(saved.options.adcDelayUs,0.50);
            tc.verifyEqual(saved.sessionMeta.adcDelayUs,0.45);
            tc.verifyEqual(saved.options.dopplerCarrierHz,12e9);
            tc.verifyEqual(saved.sessionMeta.dopplerCarrierHz,12e9);
            tc.verifyEqual(saved.sessionMeta.dopplerLambdaM,0.025);
            tc.verifyEqual(saved.sessionMeta.tipLeverM,0.874);
            tc.verifyEqual(saved.options.rangeFitMethod,'robust');
            d = readtable(out.diagnosticsCsvPath,'TextType','string');
            tc.verifyEqual([d.targetIndex,d.cpi],[0 31;0 33;3 31;3 33]);
            tc.verifyEqual(fillmissing(d.rcmcShiftSource(1:3),'constant',""),strings(3,1));
            tc.verifyEqual(d.rcmcShiftSource(4),"model_fixed_crop");
            tc.verifyEqual(d.rcmcMaxAbsShiftBins,[0;7;NaN;321]);
            ws = load(out.workspaceMatPath);
            tc.verifyEqual(ws.options.adcDelayUs,0.50);
            tc.verifyEqual(ws.sessionMeta.adcDelayUs,0.45);
            tc.verifyEqual(ws.sessionMeta.dopplerCarrierHz,12e9);
            tc.verifyEqual(ws.sessionMeta.dopplerLambdaM,0.025);
            tc.verifyEqual(ws.sessionMeta.tipLeverM,0.874);
            tc.verifyEqual(ws.options.idCfg.tipLeverM,0.874);
            meta = ws.perTargetArchive(2).frameMetadata;
            tc.verifyEqual(meta.rcmcShiftSource,"model_fixed_crop");
            tc.verifyEqual(meta.rcmcMaxAbsShiftBins,321);

            cfg.rangeFitMethod = 'ols';
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(out.options.rangeFitMethod,"ols");
            cfg.rangeFitMethod = 'invalid';
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:validators:mustBeMember');
            cfg.rangeFitMethod = [];
            cfg.tipLeverM = 0;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedPositive');
            cfg.tipLeverM = Inf;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedFinite');
            cfg.tipLeverM = 1i;
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedReal');
            cfg.tipLeverM = [1 2];
            tc.verifyError(@() bench_eval_md_zt(cfg),'MATLAB:expectedScalar');
        end

        function test_md_measured_archive(tc)
            %TEST_MD_MEASURED_ARCHIVE 检查实板评估选项及可复现产物。
            % 功能说明：比对模型参数、诊断列、图像和边界裁剪，验证禁图仍保存工作区。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，产物仅写入临时会话。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md_measured, ...
                'phaseCompensationMode','DOMINANT','tipGateReference','peak', ...
                'useFittedVelocityPrior',true,'tipGateSearchBoundsM',[0.27 0.85]);
            before = findall(groot,'Type','figure','Visible','off');
            out = bench_eval_md_zt(cfg);
            tc.verifyEqual(findall(groot,'Type','figure','Visible','off'),before);
            [evalDir,stem] = fileparts(out.jsonPath);
            stamp = extractAfter(stem,"eval_md_");
            tc.verifyEqual(evalDir,fullfile(string(tc.folder),"eval_md"));
            tc.verifyEqual(out.diagnosticsCsvPath,fullfile(evalDir,"frame_diagnostics_"+stamp+".csv"));
            tc.verifyEqual(out.workspaceMatPath,fullfile(evalDir,stem+"_workspace.mat"));
            tc.verifyEqual(out.isarGalleryPngPaths,fullfile(evalDir,stem+"_isar_gallery_t4.png"));
            tc.assertTrue(all(isfile([out.csvPath,out.tipCsvPath,out.pngPaths,out.diagnosticsCsvPath, ...
                out.isarGalleryPngPaths,out.workspaceMatPath])));
            png = imfinfo(out.isarGalleryPngPaths);
            tc.verifyEqual(png.Format,'png');
            tc.verifyGreaterThan(png.Width,png.Height);

            saved = jsondecode(fileread(out.jsonPath));
            tc.verifyEqual(string(saved.diagnosticsCsvPath),out.diagnosticsCsvPath);
            tc.verifyEqual(string(saved.isarGalleryPngPaths),out.isarGalleryPngPaths);
            tc.verifyEqual(string(saved.workspaceMatPath),out.workspaceMatPath);
            tc.verifyEqual(saved.sessionMeta.wireIdOffset,-2);
            tc.verifyEqual(saved.sessionMeta.wireIdAlignmentSource,'manifest');
            tc.verifyEqual(saved.sessionMeta.phaseCompensationMode,'DOMINANT');
            tc.verifyEqual(saved.sessionMeta.tipGateReference,'peak');
            tc.verifyTrue(saved.sessionMeta.useFittedVelocityPrior);
            detail = saved.identificationDetails;
            tc.verifyEqual(detail.targetIndex,4);
            tc.verifyEqual(detail.selectedMode,'H3');
            tc.verifyEqual(detail.ladder.Fjoint,42);
            tc.verifyEqual(detail.ladder.Fprecession,10);
            tc.verifyFalse(detail.ladder.unresolvedSwing);
            tc.assertNumElements(detail.candidateFits,4);
            for k = 1:4
                fit = detail.candidateFits(k);
                tc.verifyEqual(string(fit.model),"H"+(k-1));
                tc.verifyEqual([fit.rss,fit.rmsHz,fit.bic],[10-k,5-k,20-k]);
                tc.verifyEqual(fit.theta(:).',k+(1:8));
                tc.verifyFalse(isfield(fit,'residual'));
            end

            d = readtable(out.diagnosticsCsvPath,'TextType','string');
            tc.verifyEqual(d.Properties.VariableNames,{'targetIndex','cpi','epochSec','rangeM', ...
                'velocityMps','basePeakBin','hrrpSnrDb','tipGateStartBin','tipGateEndBin', ...
                'tipRangeBin','tipPeakHz','tipRelDb','fittedAccelMps2','status'});
            expected = mock_md_measured(tc.folder,out.options);
            t = expected.perTarget;
            m = t.frameMetadata;
            tc.verifyEqual(d{:,1:13},[4*ones(9,1),t.cpi,t.tFrames,t.rangeM,t.velocityMps, ...
                m.basePeakBin,m.hrrpSnrDb,m.tipGateSearchBins,t.tipRangeBin,t.tracksHz, ...
                m.tipRelDb,-12*ones(9,1)],'AbsTol',1e-10);
            tc.verifyTrue(all(d.status=="OK"));

            ws = load(out.workspaceMatPath);
            tc.verifyEqual(ws.options,out.options);
            tc.verifyEqual(ws.summary,out.summary);
            tc.verifyEqual(ws.sessionMeta,out.sessionMeta);
            tc.verifyEqual(ws.identificationDetails,out.identificationDetails);
            tc.verifyEmpty(ws.cyclicInfo);
            a = ws.perTargetArchive;
            tc.verifyFalse(any(isfield(a,{'isarImages','varianceIsarImages'})));
            for name = ["targetIndex","tFrames","cpi","rangeM","velocityMps","tracksHz", ...
                    "tipRangeBin","frameMetadata","fitRecord","identification"]
                tc.verifyEqual(a.(name),t.(name));
            end
            tc.verifyEqual(a.dopplerHz,expected.sessionInfo.dopplerHz);
            tc.verifyEqual([a.basePeakBin,a.hrrpSnrDb,a.tipRelDb],[m.basePeakBin,m.hrrpSnrDb,m.tipRelDb]);
            tc.verifyEqual(a.cropBinRanges([1 2 end],:),[1 122;30 270;190 320]);
            for k = 1:9
                bins = a.cropBinRanges(k,1):a.cropBinRanges(k,2);
                tc.verifyEqual(a.isarCrops{k},single(t.isarImages{k}(:,bins)));
            end
            cfg.noPlots = true;
            silent = bench_eval_md_zt(cfg);
            tc.verifyEmpty(silent.pngPaths);
            tc.verifyEmpty(silent.isarGalleryPngPaths);
            tc.verifyNumElements(dir(fullfile(evalDir,'eval_md_*_isar_gallery_t*.png')),1);
            tc.verifyNotEqual(silent.workspaceMatPath,out.workspaceMatPath);
            copy = load(silent.workspaceMatPath,'perTargetArchive');
            tc.verifyEqual(copy.perTargetArchive.isarCrops,a.isarCrops);
        end

        function test_md_partial_diagnostics(tc)
            %TEST_MD_PARTIAL_DIAGNOSTICS 检查旧版评估器缺失字段的兼容性。
            % 功能说明：在两个目标间复用 CPI，验证缺失的元数据行不引起错位。
            % 输入参数：tc 为测试实例。
            % 输出参数：无，检查逐帧表和工作区。
            cfg = struct('sessionDir',tc.folder,'evalFcn',@mock_md_partial,'noPlots',true, ...
                'phaseCompensationMode',"",'tipGateReference',[],'useFittedVelocityPrior',false, ...
                'tipLeverM',[],'rangeFitMethod',"");
            out = bench_eval_md_zt(cfg);
            tc.verifyFalse(any(isfield(out.options,{'idCfg','rangeFitMethod'})));
            tc.verifyTrue(isnan(out.sessionMeta.tipLeverM));
            d = readtable(out.diagnosticsCsvPath);
            tc.verifyEqual(d.cpi,[31;33;31;33]);
            tc.verifyEqual(d.targetIndex,[0;0;3;3]);
            tc.verifyTrue(all(ismissing(d(1:3,{'basePeakBin','tipRelDb','hrrpSnrDb', ...
                'tipGateStartBin','tipGateEndBin'})),'all'));
            tc.verifyEqual([d.basePeakBin(4),d.tipGateStartBin(4),d.tipGateEndBin(4)],[80 82 90]);
            tc.verifyEqual(out.identificationDetails(1).ladder.Fjoint,12);
            tc.verifyEmpty(out.identificationDetails(1).candidateFits);
            ws = load(out.workspaceMatPath);
            tc.verifyTrue(all(cellfun(@isempty,ws.perTargetArchive(1).isarCrops)));
            tc.verifyTrue(all(isnan(ws.perTargetArchive(1).cropBinRanges),'all'));
            tc.verifyEqual(ws.perTargetArchive(2).tipRangeBin,[NaN;85]);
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
            ws = load(out.workspaceMatPath,'cyclicInfo');
            tc.verifyEqual(ws.cyclicInfo,out.cyclicInfo);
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
            tc.verifyFalse(isfield(first,'cycleEcho'));
            tc.verifyEmpty(fieldnames(first.processing));
            tc.verifyEqual([first.channels.channel],["CH1","CH2"]);
            tc.verifyTrue(endsWith(first.channels(1).matPath,"_ch1.mat"));
            tc.verifyTrue(endsWith(first.channels(2).matPath,"_ch2.mat"));
            tc.verifyEqual(first.channels(2).assessment.expected,1);
            tc.verifyEqual(first.channels(1).assessment.complete,32);
            tc.verifyGreaterThan(first.channels(1).assessment.minSnrDb,25);
            tc.verifyEqual([first.channels.durationSec],[0.0332 0.0012],'AbsTol',1e-12);
            data = load(first.channels(1).matPath,'capture');
            tc.verifyClass(data.capture.voltageV,'single');
            tc.verifyFalse(isfield(data.capture,'rawWord'));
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

        function test_uxr_cycle_archive(tc)
            %TEST_UXR_CYCLE_ARCHIVE 验证 CH1 连续长记录和 CH2 三次 RTIM 单发归档。
            % 功能说明：按实测点数跨块读取，核对触发、定标、原码与 JSON 清单。
            % 输入参数：tc 为 1×1 测试实例，使用临时会话目录。
            % 输出参数：无，通过测试断言检查两路 MAT 文件。
            rv = struct('voltageV',repmat([-0.25 0.125 0.5],260000,1), ...
                'yinc',1/1024,'yorg',0.125,'yref',-10);
            rv.voltageV(end,:) = [0.5 -0.25 0];
            % 只在块边界和末点写标记，避免构造整条 double 参考波形。
            markers = [1;4000000;4000001;33200000];
            isar = struct('voltageV',zeros(33200000,1,'single'),'yinc',1/256);
            isar.voltageV(markers) = [-1;0.5;0.25;-0.125];
            cfg = struct('sessionDir',tc.folder,'cycleEcho',true,'cycleFrames',3, ...
                'cycleIsarDurationSec',0.664,'mockWaveforms',struct('CH1',isar,'CH2',rv));
            out = bench_uxr_capture(cfg);
            tc.verifyTrue(out.cycleEcho && out.rawOutput);
            tc.verifyEqual(out.cycleFrames,3);
            tc.verifyEqual(out.processMode,"none");
            tc.verifyEmpty(fieldnames(out.processing));
            ch = out.channels;
            tc.verifyTrue(endsWith(ch(1).matPath,"_ch1_isar_cycle.mat"));
            tc.verifyTrue(endsWith(ch(2).matPath,"_ch2_rv_cycle.mat"));
            tc.verifyEqual([ch.sampleRateHz],[50e6 200e6],'AbsTol',1e-5);
            tc.verifyEqual([ch.samples],[33200000 780000]);
            tc.verifyEqual([ch.segmentCount],[1 3]);
            tc.verifyEqual([ch.segmentDurationSec],[0.664 0.0013],'AbsTol',1e-12);
            tc.verifyEqual([ch.durationSec],[0.664 0.0039],'AbsTol',1e-12);
            tc.verifyEmpty(ch(1).segmentTimestampsSec);
            times = ch(2).segmentTimestampsSec;
            tc.verifySize(times,[3 1]);
            tc.verifyEqual(times(1),0);
            tc.verifyTrue(isreal(times) && all(isfinite(times)) && all(diff(times) >= 0));
            summary = jsondecode(fileread(out.jsonPath));
            tc.verifyTrue(summary.cycleEcho && summary.rawOutput);
            tc.verifyEqual(summary.cycleFrames,3);
            tc.verifyEmpty(summary.channels(1).segmentTimestampsSec);
            tc.verifyEqual(summary.channels(2).segmentTimestampsSec,times,'AbsTol',1e-12);
            for k = 1:2
                item = summary.channels(k);
                tc.verifyTrue(item.cycleEcho && item.rawOutput);
                tc.verifyEqual(item.cycleFrames,3);
                tc.verifyEqual(string(item.matPath),ch(k).matPath);
                file = dir(item.matPath);
                tc.verifyEqual(item.bytes,file.bytes);
                tc.verifyGreaterThanOrEqual(item.bytes,2*item.samples);
                tc.verifyEqual(item.segmentCount,ch(k).segmentCount);
                tc.verifyEqual(item.samples,ch(k).samples);
                tc.verifyEqual(item.samplesPerSegment,ch(k).samplesPerSegment);
                tc.verifyEqual(item.sampleRateHz,ch(k).sampleRateHz,'AbsTol',1e-5);
                tc.verifyEqual(item.segmentDurationSec,ch(k).segmentDurationSec,'AbsTol',1e-12);
                tc.verifyEqual(item.durationSec,ch(k).durationSec,'AbsTol',1e-12);
            end

            c = load(ch(1).matPath,'capture').capture;
            tc.verifyFalse(isfield(c,'voltageV'));
            tc.verifyClass(c.rawWord,'int16');
            tc.verifySize(c.rawWord,[33200000 1]);
            tc.verifyEqual((double(c.rawWord(markers))-c.yref)*c.yinc+c.yorg, ...
                double(isar.voltageV(markers)));
            tc.verifyEqual(c.scpiLog(startsWith(c.scpiLog,":CHANnel")), ...
                [":CHANnel2:DISPlay OFF";":CHANnel1:DISPlay ON"]);
            tc.verifyTrue(all(ismember([":ACQuire:MODE RTIM",":ACQuire:SRATe:ANALog 50000000", ...
                ":TIMebase:RANGe 0.664",":TIMebase:POSition 0",":ACQuire:POINts:ANALog 33200000"],c.scpiLog)));
            tc.verifyEqual(c.segmentCount,1);
            tc.verifyEmpty(c.segmentTimestampsSec);
            tc.verifyEqual(nnz(c.scpiLog == ":SINGle"),1);
            tc.verifyFalse(any(contains(upper(c.scpiLog),["SEGM","TTAG"])));
            c = load(ch(2).matPath,'capture').capture;
            tc.verifyFalse(isfield(c,'voltageV'));
            tc.verifyClass(c.rawWord,'int16');
            tc.verifySize(c.rawWord,[260000 3]);
            tc.verifyEqual([c.yinc c.yorg c.yref],[rv.yinc rv.yorg rv.yref]);
            tc.verifyEqual((double(c.rawWord)-c.yref)*c.yinc+c.yorg,rv.voltageV);
            tc.verifyEqual(c.multiFrameMode,"rtim_loop");
            tc.verifyEqual(c.segmentCount,3);
            tc.verifyEqual(c.segmentTimestampsSec,times);
            tc.verifyFalse(any(contains(upper(c.scpiLog),["SEGM","TTAG"])));
            frame = [":SINGle";"*OPC?";":ADER?";":PDER?"; ...
                ":WAVeform:PREamble?";":WAVeform:DATA? 1,260000"];
            seq = [":CHANnel1:DISPlay OFF";":CHANnel2:DISPlay ON"; ...
                ":ACQuire:POINts:ANALog:AUTO ON";":ACQuire:MODE RTIM"; ...
                ":ACQuire:SRATe:ANALog 200000000";":TIMebase:RANGe 0.0013"; ...
                ":TIMebase:REFerence LEFT";":TIMebase:POSition 0"; ...
                ":ACQuire:POINts:ANALog:AUTO OFF";":ACQuire:POINts:ANALog 260000"; ...
                ":TRIGger:MODE EDGE";":TRIGger:SWEep TRIGgered";":TRIGger:EDGE:SOURce AUX"; ...
                ":WAVeform:SOURce CHANnel2";":WAVeform:FORMat WORD"; ...
                ":WAVeform:BYTeorder LSBFirst";":WAVeform:STReaming OFF";repmat(frame,3,1)];
            tc.verifyEqual(c.scpiLog(ismember(c.scpiLog,seq)),seq);
            tc.verifyFalse(any(c.scpiLog == ":TRIGger:FORCe"));
        end

        function test_uxr_cycle_settings(tc)
            %TEST_UXR_CYCLE_SETTINGS 验证自动时长、采样率切换和采集前拦截。
            % 功能说明：使用短波形检查实际发出的时基与点数指令。
            % 输入参数：tc 为 1×1 测试实例，使用临时会话目录。
            % 输出参数：无，核对命令及错误标识。
            cfg = struct('sessionDir',tc.folder,'channels','CH1','cycleEcho',1, ...
                'mockWaveforms',struct('CH1',[0 0.1]));
            out = bench_uxr_capture(cfg);
            tc.verifyEqual(out.cycleFrames,20);
            c = load(out.channels.matPath,'capture').capture;
            tc.verifyTrue(any(c.scpiLog == ":TIMebase:RANGe 0.698"));
            tc.verifyEqual(c.sampleRateHz,50e6,'AbsTol',1e-5);
            tc.verifyTrue(any(c.scpiLog == ":ACQuire:POINts:ANALog 34900000"));
            cfg.cycleFrames = 19;
            out = bench_uxr_capture(cfg);
            c = load(out.channels.matPath,'capture').capture;
            tc.verifyTrue(any(c.scpiLog == ":TIMebase:RANGe 0.664"));
            tc.verifyEqual(c.sampleRateHz,50e6,'AbsTol',1e-5);
            durationsSec = [0.25 0.250001 0.50 0.500001 1];
            ratesHz = [200e6 100e6 100e6 50e6 50e6];
            for j = 1:numel(durationsSec)
                cfg.cycleIsarDurationSec = durationsSec(j);
                out = bench_uxr_capture(cfg);
                c = load(out.channels.matPath,'capture').capture;
                tc.verifyEqual(c.sampleRateHz,ratesHz(j),'AbsTol',1e-5);
                points = ceil(durationsSec(j)*ratesHz(j));
                tc.verifyTrue(any(c.scpiLog == compose(":ACQuire:POINts:ANALog %d",points)));
            end
            cfg.channels = ["CH2","CH1"];
            cfg.cycleIsarDurationSec = 1+eps(1);
            tc.verifyError(@() bench_uxr_capture(cfg),'bench:DsoMemory');
            cfg.cycleIsarDurationSec = [];
            cfg.cycleFrames = 30;
            tc.verifyError(@() bench_uxr_capture(cfg),'bench:DsoMemory');
            cfg.doAssess = true;
            tc.verifyError(@() bench_uxr_capture(cfg),'bench:CycleEchoMode');
            cfg.doAssess = false;
            cfg.processMode = "isar";
            tc.verifyError(@() bench_uxr_capture(cfg),'bench:CycleEchoMode');
            % 只采 CH2 时，循环单发 30 帧，不受 CH1 连续窗限制。
            cfg.processMode = "none";
            cfg.channels = "CH2";
            cfg.mockWaveforms.CH2 = struct('voltageV',zeros(2,30));
            out = bench_uxr_capture(cfg);
            tc.verifyEqual(out.channels.segmentCount,30);
            tc.verifyEqual(out.channels.sampleRateHz,200e6,'AbsTol',1e-5);
            c = load(out.channels.matPath,'capture').capture;
            tc.verifyEqual(c.multiFrameMode,"rtim_loop");
            tc.verifySize(c.rawWord,[2 30]);
            tc.verifyEqual(nnz(c.scpiLog == ":SINGle"),30);
            tc.verifyFalse(any(contains(upper(c.scpiLog),["SEGM","TTAG"])));
        end

        function test_uxr_segment_driver(tc)
            %TEST_UXR_SEGMENT_DRIVER 检查分段强制触发、BYTE 码与异常恢复。
            % 功能说明：用元胞波形逐段分块回读，并模拟分段配置和采集完成查询错误。
            % 输入参数：tc 为 1×1 测试实例。
            % 输出参数：无，核对电压、时间戳、字节位型和设备模式。
            h = hil_default_config();
            h.dso.useMock = true;
            h.dso.sampleRateHz = 100e6;
            h.dso.segmentCount = 3;
            h.dso.captureDurationSec = 1.3e-3;
            h.dso.triggerSource = "IMMEDIATE";
            h.dso.readChunkSamples = 2;
            h.dso.waveformFormat = "BYTE";
            wave = struct('segments',{{[-1 0 1],[2 3 -4],[0 5 6]}},'yinc',1);
            conn = hil_dso_connect(h,wave);
            release = onCleanup(@() conn.close());
            c = hil_dso_capture(conn,h);
            tc.verifyEqual(c.voltageV,single([-1 2 0;0 3 5;1 -4 6]));
            tc.verifyEqual(c.segmentTimestampsSec,[0;0.0332;0.0664],'AbsTol',1e-14);
            tc.verifyEqual(nnz(c.scpiLog == ":TRIGger:FORCe"),3);
            tc.verifyTrue(any(c.scpiLog == ":TRIGger:SWEep TRIGgered"));
            tc.verifyEqual(conn.query(':ACQuire:MODE?'),"RTIM");
            raw = hil_dso_capture(conn,h,struct('rawOutput',true));
            tc.verifyEqual(raw.rawWord,uint8([255 2 0;0 3 5;1 252 6]));
            h.dso.segmentCount = 4;
            tc.verifyError(@() hil_dso_capture(conn,h),'hil:DsoMockRange');
            tc.verifyEqual(conn.query(':ACQuire:MODE?'),"RTIM");
            % 错误队列返回 0 表示成功，*OPC? 返回 0 则必须先恢复模式再关闭连接。
            h.dso.segmentCount = 3;
            conn.query = @(cmd) "0";
            tc.verifyError(@() hil_dso_capture(conn,h),'hil:DsoOpc');
            log = conn.getLog();
            tc.verifyEqual(log(end-1:end),[":STOP";":ACQuire:MODE RTIM"]);
            tc.verifyError(@() conn.writeLine(':STOP'),'hil:DsoClosed');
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

function output = mock_md_model_ca(folder,opts)
%MOCK_MD_MODEL_CA 模拟不同目标提供部分 RCMC 诊断的评估器。
% 功能说明：返回与传入值不同的时延，验证会话值优先，并模拟乱序和缺行。
% 输入参数：folder 为会话目录，opts 为含 idCfg.tipLeverM (m)、adcDelayUs (µs)
%           和 dopplerCarrierHz (Hz) 的标量结构。
% 输出参数：output 为含两个目标摘要和各两帧轨迹的标量结构。
assert(isfolder(folder) && opts.phaseCompensationMode=="MODEL_CA" && opts.useFittedVelocityPrior);
assert(isequal(opts.idCfg.tipLeverM,0.874) && ismember(opts.rangeFitMethod,["robust","ols"]));
assert(isa(opts.adcDelayUs,'double') && opts.adcDelayUs==0.50);
assert(isa(opts.dopplerCarrierHz,'double') && opts.dopplerCarrierHz==12e9);
output.sessionInfo.adcDelayUs = 0.45;
output.sessionInfo.dopplerCarrierHz = opts.dopplerCarrierHz;
output.sessionInfo.dopplerLambdaM = 0.025;
output.summaryTable = table([0;3],[2;2],[0;0],[NaN;NaN],["";""],'VariableNames', ...
    {'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'});
output.perTarget = struct('targetIndex',{0,3},'cpi',[31;33],'tFrames',[0;0.2]);
output.perTarget(1).frameMetadata = table([33;31],[7;0],'VariableNames',{'cpi','rcmcMaxAbsShiftBins'});
output.perTarget(2).frameMetadata = table(33,"model_fixed_crop",321, ...
    'VariableNames',{'cpi','rcmcShiftSource','rcmcMaxAbsShiftBins'});
end

function output = mock_md_measured(folder,opts)
%MOCK_MD_MEASURED 模拟包含实测元数据和四个候选模型的 MD_ZT 输出。
% 功能说明：检查选项透传，用不同峰位覆盖居中和左右边界的距离窗。
% 输入参数：folder 为会话目录，opts 为评估选项标量结构。
% 输出参数：output 为含九帧幅度图及多普勒轴 (Hz) 的标量结构。
assert(isfolder(folder) && opts.phaseCompensationMode=="DOMINANT" && opts.tipGateReference=="peak");
assert(isequal(opts.useFittedVelocityPrior,true) && isequal(opts.tipGateSearchBoundsM,[0.27 0.85]));
output.sessionInfo = struct('wireIdOffset',-2,'wireIdAlignmentSource',"manifest", ...
    'phaseCompensationMode',opts.phaseCompensationMode,'tipGateReference',opts.tipGateReference, ...
    'useFittedVelocityPrior',opts.useFittedVelocityPrior,'dopplerHz',(-16:15).'*25);
output.summaryTable = table(4,9,-12,0.01,"H3",'VariableNames', ...
    {'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'});
cpi = (31:39).';
basePeakBin = [2;150;151;152;153;154;155;156;310];
tipRangeBin = basePeakBin+4;
tipGateSearchBins = basePeakBin+[2 6];
tipGateIntegrationBins = basePeakBin+[3 5];
tipGateHit = true(9,1);
hrrpSnrDb = cpi+1;
tipRelDb = -cpi/4;
t = struct('targetIndex',4,'tFrames',(0:8).'/10,'cpi',cpi,'rangeM',50000+cpi, ...
    'velocityMps',3500-cpi,'tracksHz',(-4:4).'*25,'tipRangeBin',tipRangeBin,'aHat',-12,'status',"OK");
t.frameMetadata = table(cpi,basePeakBin,hrrpSnrDb,tipRelDb,tipRangeBin, ...
    tipGateSearchBins,tipGateIntegrationBins,tipGateHit);
t.fitRecord = table(t.tFrames,t.rangeM,t.velocityMps,'VariableNames',{'epochSec','rangeM','velocityMps'});
t.identification.ladder = struct('Fjoint',42,'Fprecession',10,'unresolvedSwing',false);
for k = 1:4
    t.identification.fits{k} = struct('model',"H"+(k-1),'rss',10-k,'rmsHz',5-k, ...
        'bic',20-k,'theta',k+(1:8),'residual',zeros(9,1));
end
for k = 1:9
    img = zeros(32,320);
    img(17,basePeakBin(k)) = 1;
    img(12+k,tipRangeBin(k)) = 10^(tipRelDb(k)/20);
    t.isarImages{k,1} = img;
end
output.perTarget = t;
end

function output = mock_md_partial(folder,opts)
%MOCK_MD_PARTIAL 模拟缺少图像、元数据和候选拟合的旧评估器。
% 功能说明：检查空文本选项省略，显式 false 保留。
% 输入参数：folder 为会话目录，opts 为评估选项标量结构。
% 输出参数：output 为含两个目标、各两帧轨迹和部分检验字段的标量结构。
assert(isfolder(folder) && ~any(isfield(opts,{'phaseCompensationMode','tipGateReference'})));
assert(isequal(opts.useFittedVelocityPrior,false));
output.summaryTable = table([0;3],[2;2],[0;0],[NaN;NaN],["";""],'VariableNames', ...
    {'targetIndex','numFrames','fittedAccelMps2','rangeFitRmsM','selectedMode'});
output.perTarget = struct('targetIndex',0,'cpi',[31;33],'tFrames',[0;0.2], ...
    'tracksHz',[1;2],'tipRangeBin',[20;21],'status',"INSUFFICIENT_FRAMES");
output.perTarget.identification.ladder.Fjoint = 12;
output.perTarget(2) = output.perTarget(1);
output.perTarget(2).targetIndex = 3;
output.perTarget(2).tipRangeBin = [];
output.perTarget(2).identification = [];
output.perTarget(2).frameMetadata = table(33,80,85,[82 90], ...
    'VariableNames',{'cpi','basePeakBin','tipRangeBin','tipGateSearchBins'});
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
