classdef test_hil_hrrp_udp_eval < matlab.unittest.TestCase
    %TEST_HIL_HRRP_UDP_EVAL 离线验证 HRRP-UDP 分节评估脚本。
    % 功能说明：用合成复矩阵和临时协议帧检查读取、定标、补偿、图像和防覆盖导出。
    % 输入参数：无，由 runtests 调度，文件测试使用配套 FPGA 工程的 read_hrrp。
    % 输出参数：无，断言结果记录于 matlab.unittest.TestResult。

    properties
        root
        scriptFile
        folder
        sections
    end

    methods (TestMethodSetup)
        function prepare_session(tc)
            %PREPARE_SESSION 准备独立会话与可单独运行的四个分节。
            % 功能说明：隔离路径和图窗，只清理测试中新建的文件与图窗。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，路径写入用例属性。
            tc.root = fileparts(fileparts(mfilename('fullpath')));
            tc.addTeardown(@path,path);
            run(fullfile(tc.root,'startup_project.m'));
            tmp = tc.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            tc.folder = tmp.Folder;
            existing = findall(groot,'Type','figure');
            tc.addTeardown(@() delete(setdiff(findall(groot,'Type','figure'),existing)));
            tc.scriptFile = fullfile(tc.root,'code','hil_hrrp_udp_eval.m');
            lines = readlines(tc.scriptFile,'Encoding','UTF-8');
            starts = find(startsWith(lines,"%%"));
            tc.assertNumElements(starts,4);
            tc.assertFalse(any(startsWith(strip(lines),"function ")));
            starts(5) = numel(lines)+1;
            tc.sections = fullfile(tc.folder,"udp_section_"+(1:4)+".m");
            for sectionIdx = 1:4
                rows = starts(sectionIdx):starts(sectionIdx+1)-1;
                writelines(lines(rows),tc.sections(sectionIdx),'Encoding','UTF-8');
            end
        end
    end

    methods (Test)
        function test_editor_initialization(tc)
            %TEST_EDITOR_INITIALIZATION 模拟编辑器临时脚本初始化。
            % 功能说明：从 code 目录定位工程，检查默认值以及重复执行时的工作区优先级。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(tc.folder));
            tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(fullfile(tc.root,'code')));
            udp_section_1;
            tc.verifyEqual(inspectRoot,tc.root);
            tc.verifyEqual(which('bench_apply_targets_config'), ...
                fullfile(tc.root,'bench','matlab','bench_apply_targets_config.m'));
            tc.verifyEqual(captureSource,'file');
            tc.verifyEqual(binFrameIndex,'last');
            tc.verifyEqual(figVisible,'on');
            tc.verifyFalse(enableSaveOutputs);
            tc.verifyEmpty(binFile);
            tc.verifyEmpty(sessionDir);
            tc.verifyEmpty(fpgaRoot);
            tc.verifyEmpty(targetsJson);
            tc.verifyEmpty(eval('mode'));
            tc.verifyEmpty(saveDir);
            captureSource = 'workspace';
            binFrameIndex = 2;
            udp_section_1;
            tc.verifyEqual(captureSource,'workspace');
            tc.verifyEqual(binFrameIndex,2);
            tc.verifyEqual(exist('hrrpIq','var'),0);
        end

        function test_focus_and_retune(tc)
            %TEST_FOCUS_AND_RETUNE 验证特显点补偿与同帧反复调参。
            % 功能说明：与无补偿作逐目标比较，检查默认单目标两张图以及换窗、改变 FFT 长度后的坐标。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            [originalIq,peakBins] = synthetic_hrrp();
            captureSource = 'workspace';
            hrrpIq = originalIq;
            figVisible = 'off';
            run(tc.scriptFile);
            tc.verifyEqual(hrrpMeta,struct('cpi',NaN,'targetId',0:2));
            tc.verifyEqual(benchMode,"A");
            tc.verifyEqual(truthOrder,(1:3).');
            tc.verifyEqual(hrrpPostCfg.phaseCompensationMode,"VARIANCE_UNIT");
            tc.verifyEqual(hrrpPostCfg.phaseThreshold,0.12);
            tc.verifyEqual(hrrpPostCfg.phaseMinPowerDb,-6);
            tc.verifyEqual(hrrpPostCfg.windowType,"NO");
            tc.verifyEqual(hrrpPostCfg.slowTimeZeroPaddingFactor,8);
            tc.verifyEqual(hrrpEvalTable.Properties.VariableNames, ...
                {'Target','BinTargetId','RangeM','VelocityMps','HrrpPeakBin','HrrpSnrDb','DominantBin', ...
                'MinNormVar','PhaseMode','ImageEntropy','ImageEntropyNormalized','ImagePslr2dDb', ...
                'Range3dBWidthM','CrossRange3dBWidthM','ImageEnergyRatio3dB','Valid'});
            focused = hrrpEvalTable;
            tc.verifyEqual(focused.Target,(1:3).');
            tc.verifyEqual(focused.BinTargetId,(0:2).');
            tc.verifyTrue(all(isnan(focused.RangeM) & isnan(focused.VelocityMps)));
            tc.verifyTrue(all(focused.Valid & focused.PhaseMode == "VARIANCE_UNIT"));
            tc.verifyEqual(focused.DominantBin,peakBins);
            tc.verifyEqual(focused.HrrpPeakBin,peakBins);
            tc.verifyGreaterThan(focused.HrrpSnrDb,60);
            tc.verifyLessThan(focused.MinNormVar,1e-4);
            tc.verifyGreaterThan(focused.Range3dBWidthM,0);
            tc.verifyGreaterThan(focused.CrossRange3dBWidthM,0);
            tc.verifyGreaterThan(focused.ImageEnergyRatio3dB,0.5);
            tc.verifyEqual([hrrpAssessDetail.peakRow],[129 129 129]);
            post = hrrpIsarRes.post;
            for t = 1:3
                tc.verifyTrue(post.valid(t));
                tc.verifySize(post.image{t},[256 1024]);
                tc.verifyEqual(post.rangeAxisM{t},isarScene.commonRangeAxisM);
                tc.verifyEqual(post.crossAxisM{t},isarScene.crossAxisM{t});
                tc.verifyEqual(post.hrrfAligned{t},originalIq(:,:,t));
                tc.verifyEqual(post.phaseReferenceDiagnostics{t}.mode,"VARIANCE_UNIT");
                tc.verifyEqual(post.phaseReferenceDiagnostics{t}.referenceBin,focused.DominantBin(t));
                tc.verifyEqual(post.phaseReferenceDiagnostics{t}.minNormVar,focused.MinNormVar(t));
                ref = originalIq(:,peakBins(t),t);
                tc.verifyEqual(post.phaseCorrection{t},conj(ref)./abs(ref),'AbsTol',1e-12);
                tc.verifyEqual(post.phaseCompensatedHrrf{t}(:,peakBins(t)),abs(ref),'AbsTol',1e-8);
            end
            tc.verifyEqual(plotTargets,1);
            tc.verifyEmpty(plotRangeHalfWidthM);
            tc.verifyEqual(profileLayout.GridSize,[2 1]);
            tc.verifyEqual(imageLayout.GridSize,[2 2]);
            tc.verifyEqual(char(figHrrpProfile.Visible),'off');
            tc.verifyEqual(char(figHrrpIsar.Visible),'off');
            tc.verifyNumElements(findall(figHrrpProfile,'Type','axes'),2);
            tc.verifyNumElements(findall(figHrrpIsar,'Type','axes'),4);
            marker = findall(axHrrpProfile,'Tag','HrrpDominantBin');
            tc.assertNumElements(marker,1);
            tc.verifyEqual(marker.Value,isarScene.commonRangeAxisM(peakBins(1)));
            tc.verifyNumElements(findall(axRangeProfile,'Type','line'),2);
            tc.verifyNumElements(findall(axIsarCut,'Type','line'),2);
            tc.verifyEqual(axIsarImage.CLim,[-45 0]);
            tc.verifyLessThanOrEqual(axIsarImage.XLim(1),isarScene.commonRangeAxisM(1));
            tc.verifyGreaterThanOrEqual(axIsarImage.XLim(2),isarScene.commonRangeAxisM(end));
            tc.verifyEqual(axPhase.Children(1).YData(:),unwrap(angle(post.phaseCorrection{1})),'AbsTol',1e-12);
            tc.verifyEqual(fileparts(inspectSaveDir),fullfile(string(tc.root),'results','hrrp_eval'));
            tc.verifyFalse(isfolder(inspectSaveDir));

            phaseCompMode = 'NONE';
            run(tc.sections(3));
            tc.verifyTrue(all(hrrpEvalTable.PhaseMode == "NONE"));
            tc.verifyEqual(hrrpIsarRes.post.phaseCorrection{1},ones(32,1));
            tc.verifyEqual(hrrpIsarRes.post.phaseCompensatedHrrf{1},originalIq(:,:,1));
            tc.verifyGreaterThan(hrrpEvalTable.ImageEntropy-focused.ImageEntropy,1);
            tc.verifyGreaterThan(focused.ImagePslr2dDb-hrrpEvalTable.ImagePslr2dDb,5);
            phaseCompMode = 'variance_unit';
            phaseThreshold = 0.08;
            phaseMinPowerDb = -12;
            windowType = 'HANN';
            slowTimeZeroPaddingFactor = 4;
            run(tc.sections(3));
            tc.verifyEqual(hrrpPostCfg.windowType,"HANNING");
            tc.verifyEqual(hrrpPostCfg.phaseThreshold,phaseThreshold);
            tc.verifyEqual(hrrpPostCfg.phaseMinPowerDb,phaseMinPowerDb);
            tc.verifySize(hrrpIsarRes.post.image{3},[128 1024]);
            tc.verifyEqual(hrrpIsarRes.post.crossAxisM{3},post.crossAxisM{3}(1:2:end),'AbsTol',1e-12);
            tc.verifyTrue(all(hrrpEvalTable.Valid));
            tc.verifyEqual(hrrpIq,originalIq);
            plotRangeHalfWidthM = 1.25;
            run(tc.sections(4));
            tc.verifyEqual(axIsarImage.XLim,hrrpAssessDetail(1).peakRange+[-1.25 1.25],'AbsTol',1e-12);
        end

        function test_grid_and_exports(tc)
            %TEST_GRID_AND_EXPORTS 验证网格、逐目标放大与重复导出。
            % 功能说明：按最近距离匹配默认场景，重绘 all 和指定子集，核对每组 PNG 和 CSV。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            sessionDir = tc.folder;
            captureSource = 'workspace';
            hrrpIq = synthetic_hrrp();
            hrrpMeta = struct('cpi',51,'targetId',[4 7 2],'rangeQ27_5',int32(32*[30051 10052 20049]));
            plotTargetIndex = 1:3;
            figVisible = 'off';
            enableSaveOutputs = true;
            run(tc.scriptFile);
            tc.verifyEqual(truthOrder,[3;1;2]);
            tc.verifyEqual(isarScene.priorRangeM,[30050;10050;20050]);
            tc.verifyEqual(hrrpEvalTable.BinTargetId,[4;7;2]);
            tc.verifyTrue(all(isnan(hrrpEvalTable.VelocityMps)));
            tc.verifyEqual(plotTargets,1:3);
            tc.verifyEqual(profileLayout.GridSize,[1 3]);
            tc.verifyEqual(imageLayout.GridSize,[1 3]);
            for fig = [figHrrpProfile figHrrpIsar]
                tc.verifyNumElements(findall(fig,'Type','axes'),3);
                tc.verifyNumElements(findall(fig,'Type','colorbar'),1);
            end
            for t = 1:3
                tc.verifyEqual(axHrrpProfile(t).CLim,[-50 0]);
                tc.verifySize(axHrrpProfile(t).Children(1).CData,[32 1024]);
                tc.verifyEqual(axIsarImage(t).CLim,[-45 0]);
                tc.verifyEqual(axIsarImage(t).Layout.Tile,t);
                tc.verifyTrue(startsWith(axIsarImage(t).Title.String,sprintf('T%d | 熵',t)));
                tc.verifyEqual(axIsarImage(t).XLim,hrrpAssessDetail(t).peakRange+[-3 3],'AbsTol',1e-12);
            end
            tc.verifyEqual(fileparts(inspectSaveDir),fullfile(string(sessionDir),'hrrp_eval'));
            verify_exports(tc,inspectSaveDir,hrrpEvalTable);

            saveDir = inspectSaveDir;
            firstFiles = dir(fullfile(saveDir,'hrrp_*.*'));
            plotTargetIndex = 'all';
            plotRangeHalfWidthM = Inf;
            run(tc.sections(4));
            tc.verifyEqual(plotTargets,1:3);
            for t = 1:3
                tc.verifyEqual(axIsarImage(t).XLim,isarScene.commonRangeAxisM([1 end]),'AbsTol',1e-12);
            end
            tc.verifyEqual(fileparts(inspectSaveDir),saveDir);
            verify_exports(tc,inspectSaveDir,hrrpEvalTable);
            afterFiles = dir(fullfile(saveDir,'hrrp_*.*'));
            tc.verifyEqual([afterFiles.datenum],[firstFiles.datenum]);
            tc.verifyEqual([afterFiles.bytes],[firstFiles.bytes]);

            enableSaveOutputs = false;
            plotTargetIndex = uint8([3;1;3]);
            plotRangeHalfWidthM = 2;
            hrrpAssessDetail(3).peakRange = isarScene.commonRangeAxisM(1);
            hrrpAssessDetail(1).valid = false;
            run(tc.sections(4));
            tc.verifyEqual(plotTargets,[3 1]);
            tc.verifyEqual(imageLayout.GridSize,[1 2]);
            tc.verifyEqual(axIsarImage(1).XLim,isarScene.commonRangeAxisM(1)+[0 2],'AbsTol',1e-12);
            tc.verifyEqual(axIsarImage(2).XLim,isarScene.commonRangeAxisM([1 end]),'AbsTol',1e-12);
            tc.verifyTrue(contains(axIsarImage(2).Title.String,'无效'));
        end

        function test_bin_frames_and_slots(tc)
            %TEST_BIN_FRAMES_AND_SLOTS 验证完整帧选择、槽序定标和显式路径。
            % 功能说明：写入时间与文件名顺序相反的两个 CPI，混入错误版本和截断帧，核对真实解码结果。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            sessionPath = tempname(fullfile(tc.root,'results'));
            [ok,msg] = mkdir(sessionPath);
            tc.assertTrue(ok && isempty(msg),msg);
            tc.addTeardown(@rmdir,sessionPath,'s');
            [~,sessionDir] = fileparts(sessionPath);
            writelines('{"mode":"B"}',fullfile(sessionPath,'session_meta.json'));
            rows = struct('R0_m',{20050,40050,10050},'v_radial_mps',{-5,50,30});
            writelines(jsonencode(struct('targets',rows)),fullfile(sessionPath,'targets_truth.json'));
            originalIq = synthetic_hrrp();
            q5 = 32*[40120.5 10120 20120.25;49.5 30.25 -5.125];
            earlyFile = fullfile(sessionPath,'cpi_900.bin');
            latestFile = fullfile(sessionPath,'cpi_001.bin');
            corruptFile = fullfile(sessionPath,'cpi_950.bin');
            write_cpi(earlyFile,-originalIq,900,q5,1);
            pause(1.1); % dir.datenum 可能只有秒级分辨率
            write_cpi(latestFile,originalIq,1,q5,1);
            write_cpi(corruptFile,originalIq,950,q5,0);
            writelines('HRRP',fullfile(sessionPath,'cpi_990.bin'));
            figVisible = 'off';
            run(tc.scriptFile);
            tc.verifyEqual(captureSource,'file');
            tc.verifyEqual(inspectSessionDir,string(sessionPath));
            tc.verifyEqual(hrrpBinPath,string(latestFile));
            tc.verifyEqual(hrrpIq,originalIq);
            tc.verifyEqual(hrrpMeta.cpi,1);
            tc.verifyEqual(hrrpEvalTable.BinTargetId,(0:2).');
            tc.verifyEqual(hrrpEvalTable.RangeM,q5(1,:).'/32);
            tc.verifyEqual(hrrpEvalTable.VelocityMps,q5(2,:).'/32);
            tc.verifyEqual(benchMode,"B");
            tc.verifyEqual(hrrpPostCfg.cropWindowMode,"MOVING_VELOCITY");
            tc.verifyEqual(truthOrder,[2;3;1]);
            tc.verifyEqual(isarScene.priorRangeM,[40050;10050;20050]);
            tc.verifyEqual(isarScene.priorVelocityMps,[50;30;-5],'AbsTol',1e-10);
            tc.verifyTrue(all(hrrpEvalTable.Valid));

            binFrameIndex = 1;
            run(tc.sections(2));
            tc.verifyEqual(hrrpBinPath,string(earlyFile));
            tc.verifyEqual(hrrpMeta.cpi,900);
            tc.verifyEqual(hrrpIq,-originalIq);
            binFrameIndex = 2;
            run(tc.sections(2));
            tc.verifyEqual(hrrpBinPath,string(latestFile));
            tc.verifyError(@() load_file(tc.sections(2),tc.root,sessionPath,'',3),'hil:NoFrame');
            tc.verifyError(@() load_file(tc.sections(2),tc.root,'',corruptFile,1),'HRRP:Header');

            sessionDir = '';
            binFile = earlyFile;
            fpgaRoot = resolvedFpgaRoot;
            targetsJson = fullfile(sessionPath,'targets_truth.json');
            mode = 'A';
            run(tc.sections(2));
            tc.verifyEqual(hrrpBinPath,string(earlyFile));
            tc.verifyEqual(benchMode,"A");
            tc.verifyEqual(isarScene.sharedParameters.cropWindowMode,"FIXED_FIRST_PULSE");
            tc.verifyEqual(isarScene.priorRangeM,[40050;10050;20050]);
        end

        function test_missing_truth_and_zero_input(tc)
            %TEST_MISSING_TRUTH_AND_ZERO_INPUT 检查不足的真值和零能量目标。
            % 功能说明：十槽回退到默认目标并分两行绘制，随后单独加载全零目标检查无效标志。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            captureSource = 'workspace';
            figVisible = 'off';
            targetsJson = fullfile(tc.folder,'one.json');
            writelines('{"targets":[{"R0_m":15000,"v_radial_mps":10}]}',targetsJson);
            sample = synthetic_hrrp();
            hrrpIq = sample(:,:,mod(0:9,3)+1);
            hrrpMeta = struct('rangeQ27_5',32*(15001:15010));
            plotTargetIndex = 1:10;
            slowTimeZeroPaddingFactor = 1;
            run(tc.scriptFile);
            defaults = rv_isar_default_config();
            tc.verifyEqual(isarScene.priorRangeM,defaults.targets.R0);
            tc.verifyEqual(profileLayout.GridSize,[2 5]);
            tc.verifyEqual(imageLayout.GridSize,[2 5]);
            tc.verifyEqual(axIsarImage(10).Layout.Tile,10);
            tc.verifySize(hrrpIsarRes.post.image{10},[32 1024]);
            tc.verifyTrue(all(hrrpEvalTable.Valid));
            hrrpIq = zeros(32,1024);
            hrrpMeta = struct();
            plotTargetIndex = 'all';
            run(tc.sections(2));
            run(tc.sections(3));
            run(tc.sections(4));
            tc.verifyEqual(isarScene.priorRangeM,15000);
            tc.verifyEqual(plotTargets,1);
            tc.verifyFalse(hrrpIsarRes.post.valid);
            tc.verifyFalse(hrrpEvalTable.Valid);
            tc.verifyTrue(isnan(hrrpEvalTable.HrrpSnrDb));
            tc.verifyEqual(hrrpEvalTable.PhaseMode,"NONE_INVALID_REFERENCE");
            tc.verifyTrue(isnan(hrrpEvalTable.DominantBin) && isnan(hrrpEvalTable.MinNormVar));
            tc.verifyTrue(contains(axIsarImage.Title.String,'无效'));
        end

        function test_invalid_parameters(tc)
            %TEST_INVALID_PARAMETERS 验证输入、处理参数与绘图参数的边界检查。
            % 功能说明：在独立工作区运行分节，验证异常发生在成像或创建图窗之前。
            % 输入参数：tc - 1×1 matlab.unittest.TestCase。
            % 输出参数：无，由 tc 记录断言结果。
            badIq = zeros(32,1024);
            badIq(7,2) = NaN;
            for value = {badIq,zeros(31,1024),zeros(32,1023),zeros(32,1024,0), ...
                    zeros(32,1024,11),zeros(32,1024,1,2),'IQ'}
                tc.verifyError(@() load_workspace(tc.sections(2),tc.root,value{1}),'hil:HrrpIq');
            end
            for value = {0,-1,1.5,Inf,NaN,[1 2],'first'}
                tc.verifyError(@() load_file(tc.sections(2),tc.root,tc.folder,'',value{1}),'hil:BinFrameIndex');
            end
            processFile = tc.sections(3);
            tc.verifyError(@() process_options(processFile,'MODEL_CA',0.12,'NO',8),'hil:PhaseCompMode');
            tc.verifyError(@() process_options(processFile,'NONE',0.12,'RECT',8),'hil:WindowType');
            for value = {0,-1,NaN,Inf,1i,[1 2]}
                tc.verifyError(@() process_options(processFile,'NONE',value{1},'NO',8),'hil:PhaseThreshold');
                tc.verifyError(@() process_options(processFile,'NONE',0.12,'NO',value{1}),'hil:PaddingFactor');
            end
            tc.verifyError(@() process_options(processFile,'NONE',0.12,'NO',2.5),'hil:PaddingFactor');
            for value = {0,4,-1,[2 4],[],1.2,NaN,Inf,1i,ones(2),'bad',["all" "all"]}
                tc.verifyError(@() plot_options(tc.sections(4),value{1},[]),'hil:PlotTargetIndex');
            end
            for value = {0,-1,-Inf,NaN,1i,[1 2],"3"}
                tc.verifyError(@() plot_options(tc.sections(4),1,value{1}),'hil:PlotRangeHalfWidthM');
            end
        end
    end
end

function [iq,peakBins] = synthetic_hrrp()
%SYNTHETIC_HRRP 生成带随机脉冲相位和两个弱散射点的三目标整数 I/Q。
% 功能说明：相邻弱点和主点组成稳定的两单元幅度窗，另一弱点与主点分离，三者共用脉间相位误差。
% 输入参数：无，局部随机流固定种子，不改变全局随机状态。
% 输出参数：iq - 32×1024×3 complex double，peakBins - 3×1 double，主点的一基距离单元。
stream = RandStream('mt19937ar','Seed',47);
phaseError = exp(2i*pi*rand(stream,32,3));
pulse = (0:31).';
peakBins = [380;520;660];
iq = complex(zeros(32,1024,3));
for t = 1:3
    b = peakBins(t);
    h = complex(randn(stream,32,1024),randn(stream,32,1024));
    h(:,b) = h(:,b) + 10000;
    h(:,b-1) = h(:,b-1) + 1200*exp(2i*pi*3*pulse/32);
    h(:,b+19) = h(:,b+19) + 800*exp(-2i*pi*5*pulse/32);
    iq(:,:,t) = round(h.*phaseError(:,t));
end
end

function write_cpi(file,iq,cpi,q5,version)
%WRITE_CPI 保存供真实 read_hrrp 读取的临时小端协议帧。
% 功能说明：按 HRRP 文件格式写入 16 字节固定头、槽描述符、8 字节对齐填充和交织 int32 I/Q。
% 输入参数：file - 文件路径，iq - 32×1024×N 复码值，cpi、version - 标量帧号、版本号。
%           q5 - 2×N double，距离与速度的 Q27.5 码值。
% 输出参数：无，文件写入临时会话目录。
n = size(iq,3);
headerBytes = 8*ceil((16+12*n)/8);
[fid,msg] = fopen(file,'wb','ieee-le');
assert(fid >= 0,'hil:TestBin','%s',msg);
closeFile = onCleanup(@() fclose(fid));
fwrite(fid,'HRRP','char');
fwrite(fid,[version n],'uint8');
fwrite(fid,headerBytes,'uint16');
fwrite(fid,[cpi 8*numel(iq)],'uint32');
fwrite(fid,[0:n-1;q5],'int32');
fwrite(fid,zeros(1,headerBytes-16-12*n),'uint8');
words = reshape(permute(iq,[2 1 3]),1,[]);
fwrite(fid,[real(words);imag(words)],'int32');
end

function verify_exports(tc,folder,metrics)
%VERIFY_EXPORTS 检查导出图片及逐目标数值。
% 功能说明：检查图像格式、尺寸和 CSV 表头，回读关键指标。
% 输入参数：tc - 标量测试用例，folder - 目录文本，metrics - N×16 table。
% 输出参数：无，由 tc 记录断言结果。
tc.verifyNumElements(dir(fullfile(folder,'*.png')),2);
tc.verifyNumElements(dir(fullfile(folder,'*.csv')),1);
for name = ["hrrp_profile.png","hrrp_isar_eval.png"]
    info = imfinfo(fullfile(folder,name));
    tc.verifyEqual(info.Format,'png');
    tc.verifyGreaterThan(min(info.Width,info.Height),300);
end
saved = readtable(fullfile(folder,'hrrp_isar_metrics.csv'),'TextType','string');
tc.verifyEqual(saved.Properties.VariableNames,metrics.Properties.VariableNames);
tc.verifyEqual(saved.PhaseMode,metrics.PhaseMode);
tc.verifyEqual(saved.BinTargetId,metrics.BinTargetId);
tc.verifyEqual(saved.ImageEntropy,metrics.ImageEntropy,'AbsTol',1e-9);
tc.verifyEqual(saved.ImagePslr2dDb,metrics.ImagePslr2dDb,'AbsTol',1e-9);
tc.verifyEqual(saved.CrossRange3dBWidthM,metrics.CrossRange3dBWidthM,'AbsTol',1e-9);
end

function load_file(sectionFile,inspectRoot,sessionDir,binFile,binFrameIndex)
%LOAD_FILE 在独立工作区执行文件选择。
% 功能说明：传入帧号或显式文件以检查第 2 节的错误路径。
% 输入参数：sectionFile、inspectRoot、sessionDir、binFile 为路径文本，binFrameIndex 为待测帧序号。
% 输出参数：无，异常交由 verifyError 检验。
captureSource = 'file';
fpgaRoot = '';
targetsJson = '';
mode = '';
run(sectionFile);
end

function load_workspace(sectionFile,inspectRoot,hrrpIq)
%LOAD_WORKSPACE 在独立工作区检查输入矩阵。
% 功能说明：只运行第 2 节，无需读取协议文件。
% 输入参数：sectionFile、inspectRoot 为路径文本，hrrpIq 为待测输入。
% 输出参数：无，异常交由 verifyError 检验。
captureSource = 'workspace';
sessionDir = '';
targetsJson = '';
mode = '';
run(sectionFile);
end

function process_options(sectionFile,phaseCompMode,phaseThreshold,windowType,slowTimeZeroPaddingFactor)
%PROCESS_OPTIONS 在独立工作区检查后处理参数。
% 功能说明：只运行第 3 节，预期在读取场景之前报错。
% 输入参数：sectionFile 为路径文本，其余为待测模式、门限、窗名和零填充倍率。
% 输出参数：无，异常交由 verifyError 检验。
run(sectionFile);
end

function plot_options(sectionFile,plotTargetIndex,plotRangeHalfWidthM)
%PLOT_OPTIONS 在独立工作区检查绘图参数。
% 功能说明：以三个目标为界，只运行第 4 节，预期在绘图前报错。
% 输入参数：sectionFile 为路径文本，plotTargetIndex 和 plotRangeHalfWidthM 为待测目标和半宽 (m)。
% 输出参数：无，异常交由 verifyError 检验。
nTargets = 3;
figVisible = 'off';
enableSaveOutputs = false;
run(sectionFile);
end
