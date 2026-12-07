classdef test_hil_lo_delay_eval < matlab.unittest.TestCase
    %TEST_HIL_LO_DELAY_EVAL 检查合路实射频本振的测量精度、判定和采集接口。
    %
    % 功能说明：
    %   独立按连续时间相位合成 RF，不调用待测代码生成参考或峰位。
    %   一个标称案例使用 4000 万点，故障和文件案例缩短脉宽、PRI 和斜距。
    % 输入参数：
    %   无。运行 runtests('tests/test_hil_lo_delay_eval.m')。
    % 输出参数：
    %   MATLAB 单元测试结果。文件案例仅写入临时目录。

    methods (TestClassSetup)
        function setup_paths(tc)
            tc.addTeardown(@path,path);
            if isempty(which('signal.Peak_fit')) || isempty(which('hil_eval_lo_delays'))
                run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'startup_project.m'));
            end
        end
    end

    methods (Test)
        function composite_marker_selection(tc)
            fs = 64e9;
            frames = [0;160];
            rv = (0:2:10).';
            isar = (16:4:140).';  % 每帧 6 个 RV 子脉冲、32 个 ISAR PRI
            allPri = reshape([rv;isar]+frames.',[],1);
            isarPri = reshape(isar+frames.',[],1);
            plan = struct('waveformType',"composite_rf",'fsAwgHz',fs, ...
                'rawSamplesAwg',320,'totalSamplesAwg',512);
            plan.frames = table(frames,frames+isar(1),'VariableNames',{'offsetSamples','isarOffsetSamples'});
            kinds = repmat([repmat("rv",6,1);repmat("isar",32,1)],2,1);
            plan.pulses = table(allPri,kinds,'VariableNames',{'offsetSamples','segmentKind'});
            types = ["frame_sync","isar_frame_sync","isar_pri_sync","pri_sync"];
            expectedStarts = {frames,frames+isar(1),isarPri,allPri};
            samples = (1:325).';  % 块首在第一个两点脉冲中间，块尾含对齐补零
            expected = false(numel(samples),numel(types));
            for k = 1:numel(types)
                expected(:,k) = ismember(samples,expectedStarts{k}) | ismember(samples-1,expectedStarts{k});
            end
            for ch3 = 1:numel(types)
                for ch4 = 1:numel(types)
                    cfg = hil_default_config(struct('awg',struct('ch3MarkerType',types(ch3), ...
                        'ch4MarkerType',types(ch4),'markerPulseWidthSec',2/fs)));
                    [words,m3,m4] = hil_build_marker_chunk(zeros(size(samples)),samples(1),plan,cfg);
                    tc.verifyEqual(m3,expected(:,ch3));
                    tc.verifyEqual(m4,expected(:,ch4));
                    tc.verifyEqual(words,int16(256*double(expected(:,ch3))+512*double(expected(:,ch4))));
                end
            end
        end

        function noncomposite_marker_fallback(tc)
            cfg = hil_default_config(struct('awg',struct('ch3MarkerType',"isar_frame_sync", ...
                'ch4MarkerType',"isar_pri_sync",'markerPulseWidthSec',1/64e9)));
            plan = struct('waveformType',"rv_rf",'fsAwgHz',64e9,'rawSamplesAwg',16,'totalSamplesAwg',256);
            plan.frames = struct('offsetSamples',0,'isarOffsetSamples',16);  % RV 单帧的 ISAR 偏移在帧尾
            plan.pulses = struct('offsetSamples',[0;8]);  % 旧计划没有 segmentKind
            [~,m3,m4] = hil_build_marker_chunk(zeros(1,18),0,plan,cfg);
            tc.verifyEqual(find(m3),1);
            tc.verifyEqual(find(m4),[1 9]);
        end

        function dual_marker_batch_budget(tc)
            tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            scriptPath = fullfile(fileparts(fileparts(mfilename('fullpath'))),'code','hil_run_multiframe_batch_tx.m');
            hilCfg = struct('awg',struct('useMock',true)); %#ok<NASGU>
            scheduleOnly = true; %#ok<NASGU>
            allFrameEpochsSec = [0 1.9]; %#ok<NASGU>
            sessionDir = fullfile(tmp.Folder,'bench'); %#ok<NASGU>
            maxBatchSamplesAwg = 8e9; %#ok<NASGU>
            run(scriptPath);
            tc.verifyEqual(multiframeTxResult.batchTable.numFrames,2);
            tc.verifyEqual(multiframeTxResult.batchTable.samplesAwg,4249600000);
            sessionDir = fullfile(tmp.Folder,'below_pair'); %#ok<NASGU>
            maxBatchSamplesAwg = 4249600000-1; %#ok<NASGU>
            run(scriptPath);
            tc.verifyEqual(multiframeTxResult.batchTable.numFrames,[1;1]);
        end

        function nominal_full_size(tc)
            cfg = fixture_config(1);
            start = expected_times(cfg)+37.4e-9;
            wave = rf_record(cfg,40e9,start,0);
            report = hil_eval_lo_delays(wave); % 验证不提供任何配置的工程默认入口
            verify_nominal(tc,report,start,37.4e-9);
            tc.verifyEqual(report.waveformInfo.numSamples,40000000);
            tc.verifyEqual(report.waveformInfo.decimationFactor,5);
            tc.verifyEqual(report.waveformInfo.fsBbHz,8e9);
            tc.verifyEqual(report.expectedTable.targetRangeM,cfg.targetRangeM);
            tc.verifyEmpty(report.figureHandle);
        end

        function downchirp_at_64g(tc)
            cfg = fixture_config(0.01);
            cfg.fStartHz = 18e9;
            cfg.fStopHz = 12e9;
            cfg.biasMode = "none";
            cfg.hardwareDelaySec = 13.25e-9;
            cfg.windowType = "hann";
            start = expected_times(cfg)-18.38e-9;
            report = hil_eval_lo_delays(rf_record(cfg,64e9,start,-72.24e-9),cfg);
            verify_nominal(tc,report,start,-18.38e-9);
            tc.verifyEqual(report.waveformInfo.decimationFactor,8);
            tc.verifyEqual(report.expectedTable.expectedStartSec, ...
                2*cfg.targetRangeM/3e8+cfg.hardwareDelaySec,'AbsTol',1e-18);
        end

        function single_delay_fault(tc)
            cfg = fixture_config(0.01);
            start = expected_times(cfg)+37.4e-9;
            start(7) = start(7)+25e-9;
            report = hil_eval_lo_delays(rf_record(cfg,40e9,start,0),cfg);
            p = report.perPulse;
            tc.verifyFalse(report.passed);
            tc.verifyEqual(p.matchedCount,10);
            tc.verifyEqual(p.commonOffsetSec,37.4e-9,'AbsTol',0.1e-9);
            tc.verifyEqual(p.targetTable.relErrorSec(7),25e-9,'AbsTol',0.15e-9);
            tc.verifyEqual(find(p.targetTable.status=="FAIL_REL"),7);
            tc.verifyEqual(nnz(p.targetTable.status=="PASS"),9);
            tc.verifySubstring(report.summaryReason,"目标 7");
        end

        function missing_target(tc)
            cfg = fixture_config(0.01);
            start = expected_times(cfg)+37.4e-9;
            start(4) = NaN;
            report = hil_eval_lo_delays(rf_record(cfg,40e9,start,0),cfg);
            p = report.perPulse;
            tc.verifyFalse(report.passed);
            tc.verifyEqual([p.matchedCount p.missingCount p.extraCount],[9 1 0]);
            tc.verifyEqual(find(p.targetTable.status=="MISSING"),4);
            tc.verifyTrue(isnan(p.targetTable.measuredStartSec(4)));
            tc.verifyEqual(nnz(p.targetTable.status=="PASS"),9);
            tc.verifyEqual(p.commonOffsetSec,37.4e-9,'AbsTol',0.1e-9);
        end

        function extra_chirp(tc)
            cfg = fixture_config(0.01);
            start = [expected_times(cfg)+37.4e-9;5.92e-6];
            wave = rf_record(cfg,40e9,start,0);
            report = hil_eval_lo_delays(wave,cfg);
            p = report.perPulse;
            tc.verifyFalse(report.passed);
            tc.verifyEqual([p.matchedCount p.missingCount p.extraCount],[10 0 1]);
            tc.verifyTrue(all(p.targetTable.status=="PASS"));
            tc.verifyEqual(p.extraPeaksTable.measuredStartSec,start(end),'AbsTol',0.1e-9);
            tc.verifyEqual(p.extraPeaksTable.status,"EXTRA");
            cfg.allowExtraPeaks = true;
            allowed = hil_eval_lo_delays(wave,cfg);
            tc.verifyTrue(allowed.passed);
            tc.verifyEqual(allowed.perPulse.extraCount,1);
        end

        function three_pulse_jitter(tc)
            cfg = fixture_config(0.01);
            common = [11.37 39.61 -8.13]*1e-9;
            jitter = [-1.75 0.35 2.25]*1e-9;
            start = expected_times(cfg)+common;
            start(6,:) = start(6,:)+jitter;
            report = hil_eval_lo_delays(rf_record(cfg,40e9,start,-51.18e-9),cfg);
            tc.verifyTrue(report.passed,report.summaryReason);
            tc.verifyEqual(report.waveformInfo.numPulses,3);
            tc.verifyEqual([report.perPulse.commonOffsetSec],common,'AbsTol',0.1e-9);
            t = report.targetSummaryTable;
            tc.verifyEqual(t.passedPulseCount,3*ones(10,1));
            tc.verifyEqual(t.meanRelErrorSec(6),mean(jitter),'AbsTol',0.1e-9);
            tc.verifyEqual(t.stdRelErrorSec(6),std(jitter),'AbsTol',0.1e-9);
            tc.verifyEqual(t.peakToPeakJitterSec(6),max(jitter)-min(jitter),'AbsTol',0.15e-9);
            tc.verifyLessThan(max(t.peakToPeakJitterSec([1:5 7:10])),0.15e-9);
        end

        function offline_roundtrips(tc)
            tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            cfg = fixture_config(0.001);
            cfg.targetRangeM = cfg.targetRangeM(1:2);
            start = expected_times(cfg)+3.74e-9;
            capture = rf_record(cfg,40e9,start,-2.5e-9);
            fs = capture.sampleRateHz;
            y = capture.voltageV;
            t = capture.timeOriginSec+(0:numel(y)-1).'/fs;
            paths = fullfile(tmp.Folder,["capture.mat","flat.mat","trace.csv","scope.bin","raw.bin"]);
            save(paths(1),'capture');
            save(paths(2),'y','t');
            fid = fopen(paths(3),'wt');
            fprintf(fid,'Keysight Infiniium UXR\nTime,Channel 1\nSecond,Volt\n');
            fprintf(fid,'%.17g,%.9g\n',[t double(y)].');
            fclose(fid);
            write_ag_file(paths(4),capture);
            write_raw(paths(5),y,'single');
            opt = struct('waveformIndex',2,'sampleRateHz',fs,'timeOriginSec',t(1));
            formats = ["mat","mat","csv","keysight-bin","raw-bin"];
            for k = 1:numel(paths)
                loaded = hil_load_dso_waveform(paths(k),opt);
                tc.verifyEqual(loaded.format,formats(k));
                tc.verifyEqual(loaded.sourcePath,string(paths(k)));
                tc.verifyEqual(loaded.voltageV,y);
                tc.verifyEqual(loaded.sampleRateHz,fs,'RelTol',1e-12);
                tc.verifyEqual(loaded.timeOriginSec,t(1),'AbsTol',1e-17);
                report = hil_eval_lo_delays(loaded,cfg);
                verify_nominal(tc,report,start,3.74e-9);
            end
            digital = hil_load_dso_waveform(paths(4),struct('yInc',0.25,'yOrg',-1));
            tc.verifyEqual(digital.voltageV,single([0;1;2;3])*0.25-1);
        end

        function mock_capture(tc)
            cfg = fixture_config(0.01);
            start = expected_times(cfg)+37.4e-9;
            input = rf_record(cfg,40e9,start,-61.07e-9);
            input.xorg = input.timeOriginSec;
            input.yinc = 1e-4;
            hw = hil_default_config(struct('dso',struct('useMock',true,'sampleRateHz',40e9, ...
                'captureDurationSec',cfg.priSec,'readChunkSamples',50117)));
            conn = hil_dso_connect(hw,input);
            guard = onCleanup(conn.close);
            for configure = [true false]
                capture = hil_dso_capture(conn,hw,struct('configureInstrument',configure));
                report = hil_eval_lo_delays(capture,cfg);
                verify_nominal(tc,report,start,37.4e-9);
                tc.verifyEqual(capture.timeOriginSec,input.timeOriginSec,'AbsTol',1e-18);
            end
        end

        function raw_text_and_validation(tc)
            tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            path = fullfile(tmp.Folder,'trace.bin');
            opt = struct('sampleRateHz',50e9,'rawDataType',"int16",'yInc',0.25,'yOrg',1);
            for type = ["int8","int16","double"]
                opt.rawDataType = type;
                write_raw(path,[-4 0 2],type);
                record = hil_load_dso_waveform(path,opt);
                tc.verifyEqual(record.voltageV,single([0;1;1.5]));
                tc.verifyEqual(record.xinc,1/50e9);
            end
            tc.verifyError(@() hil_load_dso_waveform(path),'hil:LoRate');
            path = fullfile(tmp.Folder,'trace.txt');
            fid = fopen(path,'wt');
            fprintf(fid,'CH1 (V)\n0.25\n-0.5\n1.25\n');
            fclose(fid);
            record = hil_load_dso_waveform(path,opt);
            tc.verifyEqual(record.voltageV,single([0.25;-0.5;1.25]));
            record = rmfield(record,'xinc');
            record.sampleRateHz = 36e9;
            tc.verifyError(@() hil_eval_lo_delays(record),'hil:LoNyquist');
            write_raw(fullfile(tmp.Folder,'short.bin'),uint8('AG10'),'uint8');
            tc.verifyError(@() hil_load_dso_waveform(fullfile(tmp.Folder,'short.bin')),'hil:LoAgHeader');
        end

        function absolute_amplitude_and_no_peaks(tc)
            cfg = fixture_config(0.002);
            cfg.targetRangeM = cfg.targetRangeM(1:2);
            start = expected_times(cfg)+11.31e-9;
            wave = rf_record(cfg,50e9,start,0,[1;0.5]);
            cfg.absToleranceSec = 5e-9;
            report = hil_eval_lo_delays(wave,cfg);
            tc.verifyEqual(report.waveformInfo.decimationFactor,5);
            tc.verifyEqual(report.perPulse.targetTable.status,repmat("FAIL_ABS",2,1));
            cfg.hardwareDelaySec = 11.31e-9;
            cfg.maxAmpSpreadDb = 3;
            report = hil_eval_lo_delays(wave,cfg);
            tc.verifyEqual(report.perPulse.targetTable.status,["PASS";"FAIL_AMP"]);
            tc.verifyEqual(report.perPulse.targetTable.peakAmpV,[1;0.5],'AbsTol',0.02);
            tc.verifyEqual(report.perPulse.targetTable.relAmpDb(2),20*log10(0.5),'AbsTol',0.2);
            wave.voltageV(:) = 0;
            report = hil_eval_lo_delays(wave,cfg);
            tc.verifyFalse(report.passed);
            tc.verifyTrue(isnan(report.perPulse.commonOffsetSec));
            tc.verifyEqual(report.perPulse.missingCount,2);
            tc.verifyEqual(report.targetSummaryTable.matchedPulseCount,[0;0]);
        end

        function pri_boundary_and_time_origin(tc)
            cfg = fixture_config(0.002);
            cfg.biasMode = "none";
            cfg.frequencyBiasHz = 0;
            cfg.targetRangeM = 150e6*[0.04e-9;cfg.priSec-0.5*cfg.pulseWidthSec];
            cfg.numPulses = 1;
            start = expected_times(cfg);
            % 最后一根跨过 PRI 边界，下一 PRI 第一根的半个主瓣也落入本 PRI。
            % 两根应各计一次，且不得把后一 PRI 主瓣的边沿当成第三根。
            for fs = [80e9 128e9]
                wave = rf_record(cfg,fs,[start start],-20.14e-9);
                report = hil_eval_lo_delays(wave,cfg);
                verify_nominal(tc,report,start,0);
                tc.verifyEqual(report.waveformInfo.fsBbHz,8e9);
            end
            cfg.targetRangeM = 150e6*[0.28e-6;0.43e-6];
            start = expected_times(cfg);
            wave = rf_record(cfg,40e9,start,0);
            wave.timeOriginSec = 1e-3;
            cfg.useTimeOrigin = false;
            report = hil_eval_lo_delays(wave,cfg);
            verify_nominal(tc,report,start,0);
        end

        function file_script_and_figure(tc)
            tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            evalCfg = fixture_config(0.001);
            evalCfg.targetRangeM = evalCfg.targetRangeM(1:2);
            evalCfg.enablePlot = true;
            start = expected_times(evalCfg)+3.74e-9;
            dsoCapture = rf_record(evalCfg,40e9,start,0);
            inputFilePath = fullfile(tmp.Folder,'dso.mat');
            save(inputFilePath,'dsoCapture');
            oldVisible = get(groot,'DefaultFigureVisible');
            tc.addTeardown(@set,groot,'DefaultFigureVisible',oldVisible);
            set(groot,'DefaultFigureVisible','off');
            sourceMode = "file";
            run(fullfile(fileparts(fileparts(mfilename('fullpath'))),'code','hil_run_lo_delay_eval.m'));
            tc.addTeardown(@close,loDelayReport.figureHandle);
            tc.verifyTrue(isgraphics(loDelayReport.figureHandle,'figure'));
            tc.verifyEqual(numel(findall(loDelayReport.figureHandle,'Type','axes')),4);
            verify_nominal(tc,loDelayReport,start,3.74e-9);
            tc.verifyEqual(loDelayCapture.voltageV,dsoCapture.voltageV);
            tc.verifyEqual(sourceMode,"file");
            tc.verifyTrue(evalCfg.enablePlot);
            tc.verifyFalse(enableSaveReport || enableSaveCapture);
        end
    end
end

function cfg = fixture_config(scale)
cfg = struct('targetRangeM',scale*[10050;20050;30050;40050;50050;65050;75050;85050;100050;120050], ...
    'frequencyBiasHz',[20e6;45e6],'biasMode',"isar",'pulseWidthSec',100e-6*scale, ...
    'priSec',1e-3*scale,'fStartHz',12e9,'fStopHz',18e9,'hardwareDelaySec',0);
end

function start = expected_times(cfg)
start = cfg.targetRangeM/150e6+cfg.hardwareDelaySec;
if cfg.biasMode=="isar"
    bias = repmat(cfg.frequencyBiasHz,ceil(numel(start)/numel(cfg.frequencyBiasHz)),1);
    start = start-bias(1:numel(start))*cfg.pulseWidthSec/(cfg.fStopHz-cfg.fStartHz);
end
end

function record = rf_record(cfg,fs,starts,origin,amp)
% starts 为目标×脉冲的 PRI 内起点，NaN 跳过。只在各 chirp 的支撑区合成。
if nargin<5, amp = ones(size(starts,1),1); end
np = size(starts,2);
n = round((np*cfg.priSec-origin)*fs);
v = zeros(n,1,'single');
stream = RandStream('mt19937ar','Seed',179);
chunk = 500000;
for k = 1:chunk:n
    stop = min(k+chunk-1,n);
    v(k:stop) = single(0.02)*randn(stream,stop-k+1,1,'single');
end
slope = (cfg.fStopHz-cfg.fStartHz)/cfg.pulseWidthSec;
for p = 1:np
    for i = 1:size(starts,1)
        delay = starts(i,p)+(p-1)*cfg.priSec-origin;
        if isnan(delay), continue; end
        first = max(0,ceil(delay*fs));
        last = min(n-1,ceil((delay+cfg.pulseWidthSec)*fs)-1);
        for k = first:chunk:last
            stop = min(k+chunk-1,last);
            t = (k:stop).'/fs-delay;
            phase = (2*pi*cfg.fStartHz)*t+(pi*slope)*t.^2+0.27*i;
            v(k+1:stop+1) = v(k+1:stop+1)+single(amp(i)*cos(phase));
        end
    end
end
record = struct('voltageV',v,'sampleRateHz',fs,'xinc',1/fs,'timeOriginSec',origin);
end

function verify_nominal(tc,r,start,offset)
tc.verifyTrue(r.passed,r.summaryReason);
tc.verifyEqual(r.verdict,"PASS");
tc.verifyEqual([r.perPulse.matchedCount r.perPulse.missingCount r.perPulse.extraCount], ...
    [numel(start) 0 0]);
tc.verifyLessThan(abs(r.perPulse.commonOffsetSec-offset),0.1e-9);
t = r.perPulse.targetTable;
tc.verifyLessThan(max(abs(t.measuredStartSec-start)),0.1e-9);
tc.verifyLessThan(max(abs(t.relErrorSec)),0.1e-9);
tc.verifyEqual(t.equivRangeErrorM,150e6*t.relErrorSec,'AbsTol',1e-14);
tc.verifyGreaterThan(min(t.snrDb),15);
end

function write_raw(path,data,type)
fid = fopen(path,'wb','ieee-le');
guard = onCleanup(@() fclose(fid));
fwrite(fid,data,char(type));
end

function write_ag_file(path,record)
% 标准 12 B 文件头、140 B 波形头、12 B 缓冲头。第一个波形为数字码，
% 第二个为模拟电压；不同的显示原点、真实首点和分段序号用于定位字段。
fid = fopen(path,'wb','ieee-le');
guard = onCleanup(@() fclose(fid));
n = numel(record.voltageV);
fwrite(fid,'AG10','char');
fwrite(fid,[12+2*(140+12)+4+4*n,2],'uint32');
for i = 1:2
    count = [4 n];
    waveType = [6 1];
    bufferType = [6 1];
    width = [1 4];
    fwrite(fid,[140 waveType(i) 1 count(i) 1],'int32');
    fwrite(fid,count(i)*record.xinc,'single');
    fwrite(fid,[0.0123 record.xinc record.timeOriginSec],'double');
    fwrite(fid,[2 1],'int32');
    fwrite(fid,zeros(72,1),'uint8'); % 日期 16 + 时间 16 + 仪器 24 + 标签 16
    fwrite(fid,0,'double');
    fwrite(fid,i,'uint32');
    fwrite(fid,12,'uint32');
    fwrite(fid,[bufferType(i) width(i)],'int16');
    fwrite(fid,width(i)*count(i),'uint32');
    if i==1, fwrite(fid,0:3,'uint8'); else, fwrite(fid,record.voltageV,'single'); end
end
end
