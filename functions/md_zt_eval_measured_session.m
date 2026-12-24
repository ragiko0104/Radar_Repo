function result = md_zt_eval_measured_session(sessionDirOrData, options)
%MD_ZT_EVAL_MEASURED_SESSION 从实测距速与板端距离像提取逐目标微动轨迹。
%
% 功能说明：
%   在各自的物理历元关联 count 观测和锁存描述符，用距离二次拟合加速度。
%   至少有三个独立 count 历元时，距离和速度拟合均只用 count 观测。
%   可按先验或实测散射点补偿板内已对齐的 HRRP，按相对距离限定锥尖搜索与积分。
%
% 输入参数：
%   sessionDirOrData - 实验目录，或含 hrrpFrames 的标量结构。每帧为标量结构，
%     含 iq (32×1024×N)、cpi、rangeM、velocityMps、epochSec（首脉冲时刻，s），
%     可附当帧描述符槽 targetId（默认 0:N-1）及 relay 同名的 lo_* 清单字段。
%     可选 rvMeasurements 含 epochSec、rangeM、
%     velocityMps，可给逐历元结构数组或 K×N 数值记录。循环采集时两种帧均可
%     附 frameId，缺省按 CPI 升序对应，内存帧的默认 ISAR 和 RV 时延均为零。
%   options - 可选标量结构。targetIds 默认 []，与 'auto' 均按关联后的
%     零基航迹编号升序评估。数值向量按首见的零基航迹编号筛选；
%     cyclicMode 默认 'off'，'auto' 检出回卷才解卷，'force' 始终重建历元。
%     cyclicEpochStepSec 默认 []，无等步长计划时指定物理步长 (s)。
%     cyclicStrategy 默认 'best_cycle'，也可 'merge_cycles' 按历元择优。
%     expectedCycleLength 默认 []，自动推断。
%     associationGateM 默认 500 m。frequencyBiasHz 按当帧零基描述符槽循环，
%     默认 [20e6 45e6]。frameEpochsSec 可按 CPI 升序指定各 ISAR 首脉冲时刻。
%     若 CPI 与 relay 独立计数，可按同一顺序给 hrrpFrameIds（uint32 线缆帧号）。
%     无直接匹配时，缺省按清单中全部锁存 Q5 距速及可用收发时间推断固定帧号差。
%     rcmcShifts 为板端已应用的位移 (bin)，支持 32×1、32×K、32×K×槽，
%     或按帧给 cell，每项 32×N，K 轴按 CPI 升序。默认 []，固定首脉冲截窗且
%     需要相位参考时按逐脉冲拍频整数门相对首脉冲估计，其余情况取零。
%     rcmcSearchRadiusBins 为板端 VIO 搜索半径 (bin)，仅限幅自动估计值，
%     默认 [] 不限幅，0 表示关闭 RCMC。gateHalfWidthBins 取 ca_chain 默认。
%     loClockHz 默认 400e6 Hz。loTrackingMode、cropWindowMode 默认 "AUTO"，
%     有效 step2x10 槽自动使用移动量化本振、固定首脉冲截窗。也可指定共享模式名。
%     显式连续模式及缺少有效 tick 的显式移动模式按锁存速度生成逐脉冲起点。
%     loOffsetUs 覆盖 step2x10 每帧的 lo_offset_us (µs，缺省 0)。
%     tauRefSec (s) 显式给定时优先于 -loOffsetUs*1e-6，两项默认均为 []。
%     adcDelayUs 为 RF 与 LO 相对板端 G2 截窗零点的公共到达延时 (µs)，
%     有限实标量，默认 0。正值表示两路均延后到达。
%     phaseCompensationMode 默认 "MODEL_CA"，可选 "VARIANCE_UNIT"（方差特显点）
%     或 "DOMINANT"（逐脉冲消除本帧最强距离列的相位）。
%     useFittedVelocityPrior 默认 false，为 true 且距离二次拟合可辨时，
%     仅用拟合距离的导数替换 MODEL_CA 的首脉冲目标运动学速度 (m/s)。
%     .2 板的 G2 截窗、G3 色散补偿和 G5 频窗坐标仍使用该帧 .3 原始锁存速度。
%     rangeFitMethod 默认 "robust"，至少 6 个不同历元、最大残差超过 0.5 m
%     且残差或留一残差显示明显离群时用 Tukey 双权迭代。可选 "ols" 仅用普通最小二乘。
%     tipGateSearchBoundsM 为相对参考位置的递增两元素距离窗 (m)，默认 [] 搜全幅。
%     tipGateReference 默认 "prior"（先验中心），"peak" 以幅度均值最大列为原点，
%     在 peak 模式下正向指向高 bin，负向指向低 bin。
%     tipGateRangeOffsetM 为加到距离窗两端的物理偏心 (m)，正值向远距，默认 0。
%     slowTimeZeroPaddingFactor 默认 8。idCfg 可覆盖识别参数。
%     rejectTrackOutliers 为 logical 标量，默认 true。至少有 10 个有效峰时，
%     识别前剔除偏离 Theil-Sen 趋势超过 max(165 Hz, 2.5 倍残差 MAD) 的跳点。
%     尚余至少 12 帧时，按初拟合中 RSS 最小模型的残差复查，阈值为
%     max(75 Hz, 4.5 × 1.4826 × 残差 MAD)。最多再剔除 15%，仅重拟合一次。
%     dopplerCarrierHz 为识别用等效多普勒载频 (Hz，有限正实标量)，默认 []，
%     沿用波形中心频率对应的波长。G6 跟踪锥尖时可设为 12e9，仅调整识别波长。
%     可单独指定 idCfg.lambdaM (m)。两项均非空时保留显式波长，若与载频换算
%     波长的相对差异超过 1e-9 则报错。
%     enablePlot、includeVarianceImage 默认 false。无计划时，isarDelaySec 默认取
%     RV 时长，rvRefOffsetSec 默认 0；仅 CSV 时可用显式历元恢复压缩播放的物理时间。
% 输出参数：
%   result - 标量结构，含 summaryTable、perTarget、sessionInfo、figureHandles。
%     开启循环检测时另含 cyclicInfo，记录原始帧号、可成像 CPI 与物理时间 (s)。
%     目录输入的 sessionInfo.captureIndex 按 CPI 列出 BIN、UDP 外层帧号、
%     主机接收时间（十进制纳秒字符串，保留全部有效位）和 viewer 日志匹配标志。
%     wireIdOffset、wireIdAlignmentSource 记录帧号偏移量及关联依据。
%     perTarget 中 tracksHz、isarImages 与 tFrames 逐帧对应，保留被剔除的原始峰值。
%     summaryTable.numFrames 为有效内点数，少于 9 帧时跳过识别。
%     perTarget.fitRecord 记录实际拟合输入。count 历元不足时以锁存值补缺，
%     有公共锚点时将补点距离对齐到 count 基准。距离二次拟合可辨时，
%     rangeFitRmsM 为全点残差 RMS (m)，perTarget.rangeFitInlierCount 为有效点数。
%     两点用速度斜率，单点按匀速成像并标注来源。
%     sessionInfo.adcDelayUs 为公共延时 (µs，double 标量)，不计入帧元数据的 tauRefSec。
%     sessionInfo.dopplerCarrierHz (Hz) 和 dopplerLambdaM (m) 为识别实际使用的
%     等效载频与波长，均为 double 标量。
%     sessionInfo.hrrpFrames(k).slotMetadata 按描述符列出清单来源、实际相位来源、
%     两种模式、逐脉冲起点 (cell，每项 Na×1 s 或 []) 和另加的 tauRefSec (s)。
%     burst 仅归档，自动模式沿用标量。loError 为真时禁用清单步进表。
%     perTarget.frameMetadata 为本航迹逐帧选中的行，另含 G2 标量起点 (s)、
%     rcmcShiftSource ("explicit" / "model_fixed_crop" / "zero")、rcmcMaxAbsShiftBins (bin)、
%     一基闭区间搜索门与积分门、选中 bin 及命中标志。basePeakBin 为主峰列，
%     hrrpSnrDb 为主峰与幅度中位数之比，tipRelDb 为锥尖相对全图峰值 (dB)。
%     dopplerFocusDb 为选中距离列的多普勒峰中比 (dB)，trackOutlier 为 N×1 logical
%     野值标记。未提取到峰值时 tipRelDb 和 dopplerFocusDb 为 NaN，野值标记为 false。

if nargin < 2 || isempty(options), options = struct(); end
validateattributes(options, {'struct'}, {'scalar'});
mode = opt(options,'cyclicMode',"off");
mustBeTextScalar(mode);
options.cyclicMode = lower(string(mode));
assert(ismember(options.cyclicMode,["off","auto","force"]),'MD_ZT:CyclicMode','无效的 cyclicMode。');
board = rv_isar_default_config();
cfg = md_zt_default_config("ca_chain", struct('waveform', struct( ...
    'fL',board.isar.fL,'fH',board.isar.fH,'Tr',board.isar.Tr, ...
    'Ta',board.isar.Ta,'fs',board.isar.fs,'fs_scope',board.isar.fs_scope)));
w = cfg.waveform;
p = isarpath_settings(w);
p.timeWindowMode = "MOVING_PULSE";
p.timeWindowSamples = 20000;
p.rangeFftPoints = 32768;
p.hrrfBins = 1024;
p.timeMarginSamples = 128;
p.dispersionCompensationEnabled = true;
p.cropCenterOffsetBinsEffective = 110;
p.phaseCompensationMode = read_mode(options,'phaseCompensationMode', ...
    ["MODEL_CA","VARIANCE_UNIT","DOMINANT"]);
options.tipGateReference = lower(read_mode(options,'tipGateReference',["PRIOR","PEAK"]));
options.rangeFitMethod = lower(read_mode(options,'rangeFitMethod',["ROBUST","OLS"]));
options.rcmcShifts = opt(options,'rcmcShifts',[]);
useFitted = opt(options,'useFittedVelocityPrior',false);
validateattributes(useFitted,{'logical','numeric'},{'scalar','binary'},mfilename,'options.useFittedVelocityPrior');
options.useFittedVelocityPrior = logical(useFitted);
options.rejectTrackOutliers = opt(options,'rejectTrackOutliers',true);
validateattributes(options.rejectTrackOutliers,{'logical'},{'scalar'},mfilename,'options.rejectTrackOutliers');
p.slowTimeZeroPaddingFactor = opt(options,'slowTimeZeroPaddingFactor',p.slowTimeZeroPaddingFactor);
half = opt(options,'gateHalfWidthBins',cfg.ca.gateHalfWidthBins);
gateBounds = opt(options,'tipGateSearchBoundsM',[]);
if ~isempty(gateBounds)
    validateattributes(gateBounds,{'numeric'},{'vector','numel',2,'real','finite','increasing'}, ...
        mfilename,'options.tipGateSearchBoundsM');
end
rangeOffset = opt(options,'tipGateRangeOffsetM',0);
validateattributes(rangeOffset,{'numeric'},{'scalar','real','finite'},mfilename,'options.tipGateRangeOffsetM');
clockHz = opt(options,'loClockHz',400e6);
validateattributes(clockHz,{'numeric'},{'scalar','real','positive','finite'},mfilename,'options.loClockHz');
p.loQuantizationHz = double(clockHz);
adcDelayUs = opt(options,'adcDelayUs',0);
validateattributes(adcDelayUs,{'numeric'},{'scalar','real','finite'},mfilename,'options.adcDelayUs');
options.adcDelayUs = double(adcDelayUs);
for name = ["loOffsetUs","tauRefSec"]
    value = opt(options,name,[]);
    if ~isempty(value)
        validateattributes(value,{'numeric'},{'scalar','real','finite'},mfilename,"options."+name);
    end
end
loMode = read_mode(options,'loTrackingMode', ...
    ["AUTO","FIXED_FIRST_PULSE","MOVING_CONTINUOUS","MOVING_QUANTIZED_400MHZ"]);
cropMode = read_mode(options,'cropWindowMode',["AUTO","MOVING_VELOCITY","FIXED_FIRST_PULSE"]);
gateM = opt(options,'associationGateM',500);
bias = opt(options,'frequencyBiasHz',[20e6;45e6]);
validateattributes(p.slowTimeZeroPaddingFactor,{'numeric'},{'scalar','integer','positive','finite'});
validateattributes(half,{'numeric'},{'scalar','integer','nonnegative','finite'});
validateattributes(gateM,{'numeric'},{'scalar','real','nonnegative','finite'});
validateattributes(bias,{'numeric'},{'vector','real','finite','nonempty'});
idOverrides = opt(options,'idCfg',struct());
dopplerCarrierHz = opt(options,'dopplerCarrierHz',[]);
lambdaFromCarrier = w.lambda;
if ~isempty(dopplerCarrierHz)
    validateattributes(dopplerCarrierHz,{'numeric'},{'scalar','real','finite','positive'}, ...
        mfilename,'options.dopplerCarrierHz');
    lambdaFromCarrier = w.propagationSpeed / double(dopplerCarrierHz);
end
lambdaM = opt(idOverrides,'lambdaM',lambdaFromCarrier);
validateattributes(lambdaM,{'numeric'},{'scalar','real','finite','positive'},mfilename,'options.idCfg.lambdaM');
idOverrides.lambdaM = double(lambdaM);
if ~isempty(dopplerCarrierHz) && abs(idOverrides.lambdaM-lambdaFromCarrier) > 1e-9*lambdaFromCarrier
    error('MD_ZT:DopplerCarrierConflict', ...
        'options.idCfg.lambdaM (%.12g m) 与 options.dopplerCarrierHz 换算的波长 (%.12g m) 相对差异超过 1e-9。', ...
        idOverrides.lambdaM,lambdaFromCarrier);
end
idCfg = isar_tip_motion_cfg(idOverrides);
idCfg.prfHz = 1/w.Ta;
idCfg.dwellSec = w.Na*w.Ta;
nf = w.Na*p.slowTimeZeroPaddingFactor;
fd = ((0:nf-1).'-floor(nf/2))/(nf*w.Ta);
[frames,rv,info,cyclicInfo] = load_session(sessionDirOrData,options,board);
cycleApplied = ~isempty(cyclicInfo) && cyclicInfo.applied;
if cycleApplied
    [~,keep] = ismember(cyclicInfo.selectedCpis,[frames.cpi]);
    assert(~isempty(keep),'MD_ZT:CyclicCpi','所选周期没有可成像的 CPI。');
    shifts = options.rcmcShifts;
    if iscell(shifts)
        assert(numel(shifts)==numel(frames),'MD_ZT:RcmcShape','位移 cell 需逐帧提供。');
        options.rcmcShifts = shifts(keep);
    elseif ~isempty(shifts) && ~(isvector(shifts) && numel(shifts)==w.Na)
        assert(size(shifts,2)==numel(frames),'MD_ZT:RcmcShape','位移的第二维需对应全部 CPI。');
        options.rcmcShifts = shifts(:,keep,:);
    end
    frames = frames(keep);
    if isfield(info,'captureIndex'), info.captureIndex = info.captureIndex(keep,:); end
    info.epochSource = "cyclic RV";
    if isfield(info,'timing')
        info.timing.source = info.epochSource;
        info.timing.hrrpFrameIds = info.timing.hrrpFrameIds(keep);
    end
    for k = 1:numel(frames), frames(k).epochSec = cyclicInfo.isarEpochsSec(k); end
    % 有丢帧时实际峰值时间仍带空洞，但可辨识频带由原播放步长限定。
    idCfg = set_sample_step(idCfg,cyclicInfo.epochStepSec);
end
info.loClockHz = p.loQuantizationHz;
info.adcDelayUs = options.adcDelayUs;
info.phaseCompensationMode = p.phaseCompensationMode;
info.useFittedVelocityPrior = options.useFittedVelocityPrior;
info.rejectTrackOutliers = options.rejectTrackOutliers;
info.rangeFitMethod = options.rangeFitMethod;
info.tipGateReference = options.tipGateReference;
info.tipGateSearchBoundsM = double(gateBounds(:).');
info.tipGateRangeOffsetM = double(rangeOffset);
gateBounds = double(gateBounds(:)) + info.tipGateRangeOffsetM;
for k = 1:numel(frames)
    frames(k).slotMetadata = resolve_slot_lo(frames(k),p,w,bias,loMode,cropMode,options);
end
info.rcmcSearchRadiusBins = opt(options,'rcmcSearchRadiusBins',[]);
if ~isempty(info.rcmcSearchRadiusBins)
    validateattributes(info.rcmcSearchRadiusBins,{'numeric'}, ...
        {'scalar','real','finite','integer','nonnegative'},mfilename,'options.rcmcSearchRadiusBins');
end
options.rcmcSearchRadiusBins = double(info.rcmcSearchRadiusBins);
[slots, ids] = associate_frames(frames,gateM);
wanted = opt(options,'targetIds',[]);
if isempty(wanted) || ((ischar(wanted) || isStringScalar(wanted)) && strcmpi(wanted,'auto'))
    wanted = sort(ids);
end
measurements = associate_rv(frames,slots,rv,gateM,cycleApplied);
validateattributes(wanted,{'numeric'},{'vector','integer','nonnegative','finite'});
[found,indices] = ismember(wanted(:),ids);
assert(all(found) && numel(unique(indices)) == numel(indices), ...
    'MD_ZT:TargetIds','targetIds 有重复或未出现的航迹号。');
for i = 1:numel(indices)
    j = indices(i);
    [perTarget(i),rows(i)] = process_track(frames,slots(:,j),ids(j),measurements{j}, ...
        w,p,fd,half,gateBounds,bias,idCfg,options); %#ok<AGROW>
end
info.hrrpFrames = frames;
info.processingSettings = p;
info.waveform = w;
info.dopplerCarrierHz = w.propagationSpeed / idCfg.lambdaM;
info.dopplerLambdaM = idCfg.lambdaM;
info.dopplerHz = fd;
result = struct('summaryTable',struct2table(rows(:)), 'perTarget',perTarget, ...
    'sessionInfo',info,'figureHandles',gobjects(0));
if ~isempty(cyclicInfo)
    result.cyclicInfo = cyclicInfo;
end
if cycleApplied
    fprintf('RV 循环  首帧 %d  末帧 %d  K=%d  入选周期 %s  剔除错配 HRRP %s\n', ...
        cyclicInfo.firstFrameId,cyclicInfo.lastFrameId,cyclicInfo.cycleLength, ...
        mat2str(cyclicInfo.selectedCycleIndex),mat2str(cyclicInfo.excludedWrapFrameIds.'));
end
if opt(options,'enablePlot',false)
    result.figureHandles = plot_session(result,opt(options,'figureVisible','on'));
end
end

function [frames,rv,info,cyclicInfo] = load_session(source,o,board)
cyclicInfo = [];
rv = zeros(0,3);  % [物理时间 s、距离 m、速度 m/s]，每行一个 count 观测
explicit = opt(o,'frameEpochsSec',[]);
if isstruct(source)
    validateattributes(source,{'struct'},{'scalar'});
    raw = source.hrrpFrames;
    if isstruct(raw), raw = num2cell(raw); end
    assert(iscell(raw) && ~isempty(raw),'MD_ZT:Frames','hrrpFrames 不能为空。');
    info = struct('directory',"",'epochSource',"hrrpFrames.epochSec");
    if isfield(source,'rvMeasurements') && ~isempty(source.rvMeasurements)
        [rv,countIndex] = unpack_rv(source.rvMeasurements);
    end
else
    mustBeTextScalar(source);
    assert(isfolder(source),'MD_ZT:SessionDir','找不到会话目录 %s。',source);
    files = dir(fullfile(source,'cpi_*.bin'));
    assert(~isempty(files),'MD_ZT:Frames','%s 中缺少 cpi_*.bin。',source);
    raw = cell(numel(files),1);
    for k = 1:numel(files)
        raw{k} = read_bin(fullfile(files(k).folder,files(k).name));
    end
    info = struct('directory',string(source),'epochSource',"");
end
for k = 1:numel(raw)
    f = raw{k};
    n = size(f.iq,3);
    assert(isnumeric(f.iq) && ndims(f.iq)<=3 && size(f.iq,1)==32 && ...
        size(f.iq,2)==1024 && n>=1 && n<=16 && all(isfinite(f.iq(:))), ...
        'MD_ZT:FrameSize','每帧需要 32×1024×N 有限 IQ，1≤N≤16。');
    validateattributes(f.cpi,{'numeric'},{'scalar','integer','>=',0,'<=',2^32-1});
    validateattributes(f.rangeM,{'numeric'},{'vector','numel',n,'real','finite','nonnegative'});
    validateattributes(f.velocityMps,{'numeric'},{'vector','numel',n,'real','finite'});
    id = opt(f,'targetId',0:n-1);
    validateattributes(id,{'numeric'},{'vector','numel',n,'integer','nonnegative','finite'});
    assert(numel(unique(id))==n,'MD_ZT:Descriptor','同帧 targetId 必须唯一。');
    frame = struct('cpi',double(f.cpi),'targetId',double(id(:)), ...
        'rangeM',double(f.rangeM(:)),'velocityMps',double(f.velocityMps(:)), ...
        'epochSec',opt(f,'epochSec',NaN),'iq',f.iq);
    frames(k,1) = copy_lo_fields(frame,f); %#ok<AGROW>
end
[cpi,order] = sort([frames.cpi].');
frames = frames(order);
assert(all(diff(cpi)>0),'MD_ZT:Cpi','会话含重复 CPI。');
if ~isempty(explicit)
    validateattributes(explicit,{'numeric'},{'vector','numel',numel(cpi),'real','finite'});
end
info.wireIdAlignmentSource = "direct";
if ~isstruct(source)
    info.captureIndex = read_capture_index(source,files(order),frames);
    [epochs,rv,timing,loRows,cyclicInfo] = disk_timing(source,frames,info.captureIndex,explicit,o,board);
    for k = 1:numel(frames)
        if ~isempty(loRows{k}), frames(k) = copy_lo_fields(frames(k),loRows{k}); end
    end
    info.epochSource = timing.source;
    info.timing = timing;
    info.wireIdAlignmentSource = timing.wireIdAlignmentSource;
    wire = timing.hrrpFrameIds;
else
    wire = cpi;
    epochs = [frames.epochSec];
    if ~isempty(explicit)
        epochs = explicit;
        info.epochSource = "options.frameEpochsSec";
    end
    if o.cyclicMode~="off"
        raw = raw(order);
        wire = cellfun(@(f) double(opt(f,'frameId',f.cpi)),raw);
        wire = double(opt(o,'hrrpFrameIds',wire));
        if ~isempty(opt(o,'hrrpFrameIds',[])) || any(wire(:)~=cpi)
            info.wireIdAlignmentSource = "explicit";
        end
        counts = rv;
        if ~isempty(rv)
            data = source.rvMeasurements;
            if istable(data), data = table2struct(data); end
            if isfield(data,'frameId')
                countIds = double(vertcat(data.frameId));
            else
                countIds = wire(:);
                if max(countIndex)~=numel(countIds)
                    % 表格也可按目标逐行提供同一历元的多个观测。
                    [~,~,countIndex] = unique(rv(:,1),'stable');
                end
            end
            assert(max(countIndex)==numel(countIds),'MD_ZT:CyclicRv','内存 count 与 CPI 数目不符，请提供逐帧 frameId。');
            counts(:,1) = countIds(countIndex);
        end
        [cyclicInfo,selectedRv] = select_cycle(frames,wire(:),raw,counts,o,[], ...
            opt(o,'isarDelaySec',0),opt(o,'rvRefOffsetSec',0));
        if cyclicInfo.applied
            rv = selectedRv;
        elseif all(isnan(epochs))
            % 与磁盘回放一致，缺显式时钟时保留 RV 步数推断出的整帧空洞。
            [~,pos] = ismember(wire(:),cyclicInfo.selectedFrameIds);
            epochs = cyclicInfo.rvEpochsSec(pos)-opt(o,'rvRefOffsetSec',0)+opt(o,'isarDelaySec',0);
            info.epochSource = "options.cyclicEpochStepSec";
        end
    end
end
delta = wire(:)-cpi;
info.wireIdOffset = 0;
if all(delta==delta(1)), info.wireIdOffset = delta(1); end
if ~isempty(cyclicInfo) && cyclicInfo.applied, return; end
validateattributes(epochs,{'numeric'},{'real','finite','vector','numel',numel(cpi)});
assert(numel(unique(epochs))==numel(cpi),'MD_ZT:Epoch','各 CPI 的慢时间必须互异。');
for k = 1:numel(frames), frames(k).epochSec = double(epochs(k)); end
end

function index = read_capture_index(folder,files,frames)
% 两个 Python 接收器共用 BIN 命名格式。外层 UDP 帧号与 CPI 分别保留。
binFile = string({files.name}).';
cpi = [frames.cpi].';
udpFrame = nan(size(cpi));
rxUnixNs = strings(size(cpi));
rxUnixNs(:) = missing;
viewerLogged = false(size(cpi));
for k = 1:numel(files)
    fields = regexpi(files(k).name, ...
        '^cpi_([0-9a-f]{8})_frame_([0-9a-f]{8})_(\d+)\.bin$','tokens','once');
    if isempty(fields), continue; end
    if hex2dec(fields{1})~=cpi(k)
        warning('MD_ZT:CaptureIndex','文件名与 BIN 头的 CPI 不一致，已忽略文件名元数据：%s',binFile(k));
        continue
    end
    udpFrame(k) = hex2dec(fields{2});
    rxUnixNs(k) = string(fields{3});
end
logFile = fullfile(folder,'hrrp_frames.jsonl');
if isfile(logFile)
    rows = strip(readlines(logFile,'Encoding','UTF-8'));
    rows(rows=="") = [];
    byName = containers.Map(cellstr(binFile),1:numel(files));
    for j = 1:numel(rows)
        line = char(rows(j));
        try
            entry = jsondecode(line);
            if ~isKey(byName,entry.bin_file), continue; end
            k = byName(entry.bin_file);
            % jsondecode 将 JSON 数值转为 double，需从原文读取整数纳秒。
            stamp = regexp(line,'"rx_unix_ns"\s*:\s*(\d+)\s*[,}]','tokens','once');
            assert(~isempty(stamp) && isequal(entry.cpi,cpi(k)) && ...
                isequal(entry.targets,numel(frames(k).targetId)) && ...
                isequal(entry.r_q5(:),32*frames(k).rangeM) && ...
                isequal(entry.v_q5(:),32*frames(k).velocityMps),'时间戳或 BIN 描述符不匹配。');
            validateattributes(entry.frame,{'numeric'},{'scalar','integer','>=',0,'<',2^32});
            assert(isnan(udpFrame(k)) || (udpFrame(k)==entry.frame && rxUnixNs(k)==string(stamp{1})), ...
                'UDP 帧号或纳秒时间戳冲突。');
        catch err
            % viewer 先写 BIN 后追加日志；中断写入的附属记录不妨碍完整 BIN 回放。
            warning('MD_ZT:CaptureIndex','已忽略 %s 第 %d 行：%s',logFile,j,err.message);
            continue
        end
        udpFrame(k) = entry.frame;
        rxUnixNs(k) = string(stamp{1});
        viewerLogged(k) = true;
    end
end
index = table(binFile,cpi,udpFrame,rxUnixNs,viewerLogged);
end

function f = read_bin(file)
[fid,msg] = fopen(file,'rb','ieee-le');
assert(fid>=0,'MD_ZT:BinOpen','%s: %s',file,msg);
guard = onCleanup(@() fclose(fid));
magic = fread(fid,4,'*char').';
version = fread(fid,1,'uint8');
n = fread(fid,1,'uint8');
header = fread(fid,1,'uint16');
cpi = fread(fid,1,'uint32');
bytes = fread(fid,1,'uint32');
assert(strcmp(magic,'HRRP') && ~isempty(bytes) && version==1 && n>=1 && n<=16 ...
    && header==8*ceil((16+12*n)/8) && bytes==32*1024*8*n, ...
    'MD_ZT:BinHeader','HRRP 文件头无效：%s',file);
d = fread(fid,[3 n],'*uint32');
assert(numel(d)==3*n && isequal(double(d(1,:)),0:n-1), ...
    'MD_ZT:Descriptor','HRRP 槽号或描述符长度无效：%s',file);
padding = fread(fid,header-16-12*n,'*uint8');
assert(~any(padding) && ftell(fid)==header,'MD_ZT:BinPad','HRRP 补零无效：%s',file);
words = fread(fid,[2 bytes/8],'int32');
assert(numel(words)==bytes/4 && isempty(fread(fid,1,'*uint8')), ...
    'MD_ZT:BinSize','HRRP 载荷截断或末尾有多余字节：%s',file);
f = struct('iq',permute(reshape(complex(words(1,:),words(2,:)),1024,32,n),[2 1 3]), ...
    'cpi',cpi,'targetId',double(d(1,:)), 'rangeM',double(d(2,:))/32, ...
    'velocityMps',double(typecast(d(3,:),'int32'))/32);
end

function [rows,countIndex] = unpack_rv(data)
if istable(data), data = table2struct(data); end
assert(isstruct(data) && all(isfield(data,{'epochSec','rangeM','velocityMps'})), ...
    'MD_ZT:RvFields','rvMeasurements 需要 epochSec、rangeM、velocityMps。');
parts = cell(numel(data),1);
groups = cell(numel(data),1);
start = 0;
for k = 1:numel(data)
    t = double(data(k).epochSec(:));
    r = double(data(k).rangeM);
    v = double(data(k).velocityMps);
    assert(isequal(size(r),size(v)),'MD_ZT:RvShape','距离和速度维度不一致。');
    if isscalar(t)
        times = repmat(t,numel(r),1);
    elseif isvector(r) && numel(r)==numel(t)
        times = t;
    else
        assert(size(r,1)==numel(t),'MD_ZT:RvShape','矩阵每一行必须对应一个历元。');
        times = repmat(t,size(r,2),1);
    end
    parts{k} = [times,r(:),v(:)];
    % 按记录而非时间值区分不同播放周期中重复的物理历元。
    groups{k} = start+repmat((1:numel(t)).',numel(times)/numel(t),1);
    start = start+numel(t);
end
rows = vertcat(parts{:});
countIndex = vertcat(groups{:});
assert(isreal(rows) && all(isfinite(rows),'all') && all(rows(:,2)>=0), ...
    'MD_ZT:RvValues','count 测量含无效值。');
end

function [epochs,rv,timing,loRows,cyclicInfo] = disk_timing(folder,frames,captureIndex,explicit,o,board)
% base 表示 RV 段起始时刻。由同一物理时基分别定位 RV 测量和 ISAR 首脉冲。
cyclicInfo = [];
cpi = [frames.cpi].';
schedulePath = fullfile(folder,'epoch_schedule.json');
manifestPath = fullfile(folder,'frame_manifest.jsonl');
csvPath = fullfile(folder,'rv_frames.csv');
delay = opt(o,'isarDelaySec',board.rv.Na*board.rv.Ta);
offset = opt(o,'rvRefOffsetSec',0);
planIds = [];
planTimes = [];
if isfile(schedulePath)
    s = jsondecode(fileread(schedulePath));
    planTimes = double(s.epochs(:));
    validateattributes(planTimes,{'numeric'},{'real','finite','vector','nonempty'});
    delay = s.isar_delay_s;
    offset = s.rv_ref_offset_s;
    first = opt(s,'first_frame_id',0);
    validateattributes(first,{'numeric'},{'scalar','integer','>=',0,'<',2^32});
    assert(numel(planTimes)>=2 && all(diff(planTimes)>0) && all(diff(planTimes)+delay-offset>=0), ...
        'MD_ZT:Schedule','历元计划必须递增，且转发预测间隔必须非负。');
    planIds = mod(first+(0:numel(planTimes)-1).',2^32);
end
validateattributes(delay,{'numeric'},{'scalar','real','finite'});
validateattributes(offset,{'numeric'},{'scalar','real','finite'});
% 每条 manifest 是 RV(k) -> HRRP(k+1)。末条 dt_sec=null，无后继约束。
edges = zeros(0,3);
manifest = cell(0,1);
if isfile(manifestPath)
    lines = strip(readlines(manifestPath,'Encoding','UTF-8'));
    lines(lines=="") = [];
    edges = nan(numel(lines),3);
    manifest = cell(numel(lines),1);
    q5Keys = strings(numel(lines),1);
    txNs = -ones(numel(lines),1,'int64');
    for k = 1:numel(lines)
        line = char(lines(k));
        row = jsondecode(line);
        manifest{k} = copy_lo_fields(struct(),row);
        q = opt(row,'targets_q5',[]);
        if isnumeric(q) && ismatrix(q) && ~isempty(q) && (size(q,2)==2 || numel(q)==2) && ...
                all(isfinite(q) & q==fix(q),'all')
            % 每个槽按 r_q5、v_q5 顺序串接，保留目标个数和槽序。
            q5Keys(k) = sprintf('%d,%d;',q.');
            stamp = regexp(line,'"hrrp_tx_unix_ns"\s*:\s*"?(\d+)"?\s*[,}]','tokens','once');
            if ~isempty(stamp), txNs(k) = parse_unix_ns(stamp{1}); end
        end
        a = row.rv_frame_id;
        b = row.hrrp_frame_id;
        validateattributes(a,{'numeric'},{'scalar','integer','>=',0,'<',2^32});
        assert(b==mod(a+1,2^32),'MD_ZT:Manifest','manifest 第 %d 行帧号不连续。',k);
        edges(k,1:2) = [a,b];
        if ~isempty(row.dt_sec)
            validateattributes(row.dt_sec,{'numeric'},{'scalar','real','finite','nonnegative'});
            edges(k,3) = row.dt_sec-delay+offset;
        end
    end
end
csv = table();
csvIds = zeros(0,1);
if isfile(csvPath)
    imp = detectImportOptions(csvPath,'Delimiter',',','VariableNamingRule','preserve');
    fields = {'rx_unix_ns','frame_id','sequence','proc_latency_cycles','proc_latency_us', ...
        'target_index','range_m','vel_mps','r_q5','v_q5'};
    assert(all(ismember(fields,imp.VariableNames)),'MD_ZT:RvCsv','缺少 relay CSV 列。');
    imp = setvartype(imp,'rx_unix_ns','int64');
    imp = setvartype(imp,fields(2:end),'double');
    csv = readtable(csvPath,imp);
    csvIds = csv.frame_id;
    assert(all(isfinite(csvIds) & csvIds==fix(csvIds) & csvIds>=0 & csvIds<2^32) ...
        && all(csv.range_m==csv.r_q5/32 & csv.vel_mps==csv.v_q5/32), ...
        'MD_ZT:RvCsv','CSV 帧号或 Q5 测量不一致。');
end
alignmentSource = "direct";
wireIds = cpi;
if ~isempty(opt(o,'hrrpFrameIds',[]))
    wireIds = double(o.hrrpFrameIds);
    alignmentSource = "explicit";
elseif ~isempty(edges) && ~any(ismember(cpi,edges(:,2)))
    delta = manifest_wire_offset(frames,captureIndex.rxUnixNs,edges(:,2),q5Keys,txNs);
    if delta~=0
        wireIds = cpi + delta;
        alignmentSource = "manifest_q5_offset";
    end
end
validateattributes(wireIds,{'double'},{'vector','numel',numel(cpi),'integer','>=',0,'<',2^32});
wireIds = wireIds(:);
assert(numel(unique(wireIds))==numel(cpi),'MD_ZT:WireIds','hrrpFrameIds 必须逐帧唯一。');
% 显式按帧提供了时间，且两边各有 K 帧时，允许从 0 分别计数的文件按采集顺序配对。
% 丢帧、回卷等非一一情况仍通过显式线缆号或 CPI 对齐。
loggedIds = unique(csvIds,'stable');
if isempty(loggedIds), loggedIds = edges(:,1); end
if isempty(loggedIds), loggedIds = planIds; end
% 各版清单都可能从首个 CPI 的前一 RV 开始，优先保留已完整匹配的目的帧号。
indexed = alignmentSource=="direct" && ~isfield(o,'hrrpFrameIds') && (~isempty(explicit) || ...
    (o.cyclicMode~="off" && ~isempty(csvIds) && ~any(ismember(cpi,loggedIds)))) && ...
    (isempty(edges) || ~all(ismember(cpi,edges(:,2)))) && ...
    numel(loggedIds)==numel(cpi) && ~all(ismember(cpi,loggedIds));
if indexed
    wireIds = loggedIds(:);
    alignmentSource = "index";
end
[matched,rowIndex] = ismember(wireIds,edges(:,2));
loRows = cell(size(wireIds));
loRows(matched) = manifest(rowIndex(matched));
timing = struct('source',"",'isarDelaySec',delay,'rvRefOffsetSec',offset, ...
    'hrrpFrameIds',wireIds,'pairedByIndex',indexed,'manifestEdges',edges, ...
    'wireIdAlignmentSource',alignmentSource,'numMappedCountRows',0,'numCountRows',numel(csvIds));
if o.cyclicMode~="off"
    counts = zeros(0,3);
    if ~isempty(csvIds), counts = [csvIds,csv.range_m,csv.vel_mps]; end
    [cyclicInfo,rv] = select_cycle(frames,wireIds,loRows,counts,o,planTimes,delay,offset);
    if cyclicInfo.applied
        epochs = cyclicInfo.isarEpochsSec;
        timing.source = "cyclic RV";
        timing.numMappedCountRows = size(rv,1);
        return
    end
end
ids = unique([wireIds;planIds(:);edges(:,1);edges(:,2);csvIds]);
base = nan(size(ids));
[~,ci] = ismember(wireIds,ids);
[~,si] = ismember(planIds,ids);
[~,ri] = ismember(csvIds,ids);
[~,from] = ismember(edges(:,1),ids);
[~,to] = ismember(edges(:,2),ids);
base(si) = planTimes;
if ~isempty(explicit)
    base(ci) = explicit(:)-delay;
    source = "options.frameEpochsSec";
elseif ~isempty(planTimes)
    source = "epoch_schedule.json";
elseif ~isempty(from)
    base(from(1)) = 0;
    source = "frame_manifest.jsonl (relative physical epochs)";
elseif ~isempty(cyclicInfo)
    % 未检测到回卷且无物理时钟记录时，按给定步长保持原始采集顺序。
    [~,order] = ismember(cyclicInfo.selectedFrameIds,ids);
    base(order) = cyclicInfo.rvEpochsSec-offset;
    source = "options.cyclicEpochStepSec";
elseif ~isempty(ri)
    % CSV 独有接收机时钟，压缩播放与人工换批时无法据此反解场景物理历元。
    [indices,firstRow] = unique(ri,'stable');
    base(indices) = double(csv.rx_unix_ns(firstRow)-csv.rx_unix_ns(1))*1e-9;
    source = "rv_frames.csv (relative host receive time)";
    warning('MD_ZT:HostClock','仅有 CSV，本次采用主机接收相对时间。压缩播放或换批实验请提供 frameEpochsSec 或历元计划。');
else
    error('MD_ZT:Epoch','缺少时间记录，请按 CPI 升序给出 options.frameEpochsSec。');
end
for k = 1:numel(from)
    if isfinite(edges(k,3)) && isnan(base(to(k)))
        base(to(k)) = base(from(k))+edges(k,3);
    end
end
for k = numel(from):-1:1
    if isfinite(edges(k,3)) && isnan(base(from(k)))
        base(from(k)) = base(to(k))-edges(k,3);
    end
end
epochs = base(ci)+delay;
if ~isempty(explicit), epochs = explicit(:); end
assert(all(isfinite(epochs)),'MD_ZT:Epoch', ...
    '时间记录未覆盖全部 CPI（可能有丢帧或计数器重置），请指定 frameEpochsSec。');
rv = zeros(0,4);
if ~isempty(ri)
    mapped = isfinite(base(ri));
    [~,capture] = ismember(csvIds(mapped),wireIds);
    rv = [base(ri(mapped))+offset,csv.range_m(mapped),csv.vel_mps(mapped),capture];
end
timing.source = source;
timing.numMappedCountRows = size(rv,1);
end

function ns = parse_unix_ns(digits)
%PARSE_UNIX_NS 精确读取十进制纳秒时间戳。
% 功能说明：直接按有符号 64 位整数读取，避免转为 double 后丢失低位。
% 输入参数：digits 为十进制数字字符向量或标量 string。
% 输出参数：ns 为 int64 标量，单位 ns。
value = textscan(char(digits),'%d64',1);
ns = value{1};
end

function delta = manifest_wire_offset(frames,rxUnixNs,wireIds,q5Keys,txNs)
%MANIFEST_WIRE_OFFSET 用全槽锁存描述符估计清单目的帧号与 CPI 之差。
% 功能说明：收发时间均已知时只认 0 至 0.5 s（不含）的延迟。每个 CPI 对同一
%   差值最多投一票，重复周期造成的并列票不用于推断。
% 输入参数：frames 为 K 帧结构，rxUnixNs 为 K×1 纳秒字符串，wireIds、q5Keys、
%   txNs 为逐清单行的目的帧号、全槽 Q5 字符串及 int64 纳秒发送时间（-1 表示缺失）。
% 输出参数：delta 为标量 double，未找到唯一占优的固定差值时为 0。
delta = 0;
if all(q5Keys==""), return; end
votes = cell(numel(frames),1);
for k = 1:numel(frames)
    q = 32*[frames(k).rangeM,frames(k).velocityMps];
    rows = find(q5Keys==sprintf('%d,%d;',q.'));
    if ~isempty(rows) && ~ismissing(rxUnixNs(k))
        rxNs = parse_unix_ns(rxUnixNs(k));
        tx = txNs(rows);
        rows = rows(tx<0 | (rxNs>=tx & rxNs-tx<500000000));
    end
    votes{k} = unique(wireIds(rows)) - frames(k).cpi;
end
offsets = vertcat(votes{:});
if isempty(offsets), return; end
[best,count,leaders] = mode(offsets);
if isscalar(leaders{1}) && (count>=2 || isscalar(frames)) && ...
        frames(1).cpi+best>=0 && frames(end).cpi+best<2^32
    delta = best;
end
end

function [info,rv] = select_cycle(frames,wire,metadata,counts,o,planTimes,delay,offset)
%SELECT_CYCLE 以采集帧号连接 count、描述符和目标 CPI 的清单。
% 功能说明：缺 BIN 的 count 仍参与拟合，缺 count 的帧以锁存描述符判别回卷。
% 输入参数：frames、metadata 为 CPI 升序帧和清单，wire 为对应线缆帧号列，
%   counts 为 [帧号 距离(m) 速度(m/s)]，o 为选项，计划和时延单位均为 s。
% 输出参数：info 为解卷摘要，rv 为 [历元(s) 距离(m) 速度(m/s) 选后 CPI 下标]。
validateattributes(wire,{'numeric'},{'column','numel',numel(frames),'integer','nonnegative','finite'});
assert(numel(unique(wire))==numel(wire),'MD_ZT:WireIds','线缆帧号必须唯一。');
validateattributes(delay,{'numeric'},{'scalar','real','finite'});
validateattributes(offset,{'numeric'},{'scalar','real','finite'});
dt = opt(o,'cyclicEpochStepSec',[]);
origin = 0;
if ~isempty(planTimes)
    dt = median(diff(planTimes));
    assert(all(abs(diff(planTimes)-dt)<=1e-8*dt),'MD_ZT:CyclicStep','循环解卷需要等步长历元计划。');
    origin = planTimes(1);
end
assert(~isempty(dt),'MD_ZT:CyclicStep','无历元计划时请指定 cyclicEpochStepSec。');
args = struct('epochStepSec',dt,'strategy',opt(o,'cyclicStrategy',"best_cycle"), ...
    'expectedCycleLength',opt(o,'expectedCycleLength',[]),'associationGateM',opt(o,'associationGateM',500));
ids = unique(counts(:,1),'stable');
if isempty(ids)
    ids = wire;
elseif ~all(ismember(wire,ids))
    % 两种流独立丢帧。用首条 count 作参考恢复跨 uint32 零点的采集顺序。
    ids = union(ids,wire,'stable');
    [~,order] = sort(mod(ids-ids(1)+2^31,2^32)-2^31);
    ids = ids(order);
end
[~,bin] = ismember(ids,wire);
[~,group] = ismember(counts(:,1),ids);
rows = cell(numel(ids),1);
if ~isempty(group)
    rows = accumarray(group,(1:numel(group)).',[numel(ids),1],@(idx){idx},{[]});
end
input = repmat(struct('frameId',0,'rangesM',[],'velsMps',[],'cpi',[], ...
    'hasCompleteCpi',false,'loError',false),numel(ids),1);
for k = 1:numel(ids)
    input(k).frameId = ids(k);
    if bin(k)>0
        f = frames(bin(k));
        meta = metadata{bin(k)};
        input(k).cpi = f.cpi;
        input(k).hasCompleteCpi = opt(meta,'hasCompleteCpi',true);
        input(k).loError = lo_error_flag(meta);
        input(k).rangesM = f.rangeM;
        input(k).velsMps = f.velocityMps;
    end
    if ~isempty(rows{k})
        input(k).rangesM = counts(rows{k},2);
        input(k).velsMps = counts(rows{k},3);
    end
end
[u,info] = md_zt_unwrap_cyclic_frames(input,args);
info.applied = info.detected || o.cyclicMode=="force";
info.epochStepSec = double(dt);
info.rvEpochsSec = origin+u.rvEpochsSec+offset;
info.isarEpochsSec = origin+u.isarEpochsSec+delay;
% 第四列为零表示该 count 没有可用图像，关联时由邻近 CPI 外推。
[selected,pos] = ismember(group,u.rvIndices);
[~,anchor] = ismember(group(selected),u.isarIndices);
rv = [info.rvEpochsSec(pos(selected)),counts(selected,2:3),anchor];
end

function frame = copy_lo_fields(frame,source)
%COPY_LO_FIELDS 将 relay 原始本振字段挂接到帧。
% 功能说明：缺失字段统一填 []，保留输入 tick 类型。
% 输入参数：frame、source 为标量结构，source 为清单行或内存帧。
% 输出参数：frame 为附有清单字段和标量错误标志的结构。
for name = ["lo_init_ticks_10","lo_step_ticks_10","lo_ticks_10","lo_active_targets","lo_parked_slots","lo_offset_us"]
    frame.(name) = opt(source,name,[]);
end
frame.loError = lo_error_flag(source);
end

function failed = lo_error_flag(source)
%LO_ERROR_FLAG 统一读取 relay 清单和内存帧的本振错误。
% 功能说明：状态、布尔标志与非空错误文本中任一项指示错误即为失败。
% 输入参数：source 为标量结构或缺少清单时的 []。
% 输出参数：failed 为标量 logical。
failed = strcmpi(opt(source,'status',""),'lo_error');
for name = ["loError","lo_error"]
    value = opt(source,name,false);
    if ischar(value) || isStringScalar(value)
        value = strlength(string(value))>0;
    end
    validateattributes(value,{'numeric','logical'},{'scalar','binary'});
    failed = failed || logical(value);
end
end

function mode = read_mode(options,name,allowed)
%READ_MODE 读取并校验处理模式。
% 功能说明：空值与空文本均取 allowed 的首项。
% 输入参数：options 为标量结构，name 为字段名，allowed 为可选模式字符串行向量。
% 输出参数：mode 为已校验的大写标量 string。
value = opt(options,name,allowed(1));
mustBeTextScalar(value);
mode = upper(strip(string(value)));
if mode == "", mode = allowed(1); end
assert(ismember(mode,allowed),'MD_ZT:Mode','无效的 %s。',name);
end

function metadata = resolve_slot_lo(frame,p,w,bias,loMode,cropMode,o)
%RESOLVE_SLOT_LO 按每帧描述符槽解析本振与截窗设置。
% 功能说明：量化模式优先按整数表递推，连续模式按锁存速度计算。
% 输入参数：frame、p、w 为帧、共享设置和波形，bias 为逐槽频偏向量 (Hz)，
%   loMode、cropMode 为已校验的模式字符串，o 为会话选项。
% 输出参数：metadata 为逐槽 table，起点为 Na×1 double (s)，不含 tauRefSec。
descriptorSlot = frame.targetId;
n = numel(descriptorSlot);
clockHz = p.loQuantizationHz;
eligible = descriptorSlot<10;
active = frame.lo_active_targets;
parked = frame.lo_parked_slots;
if ~isempty(active)
    validateattributes(active,{'numeric'},{'scalar','real','finite','integer','nonnegative'});
    eligible = eligible & descriptorSlot<active;
end
if ~isempty(parked)
    validateattributes(parked,{'numeric'},{'vector','real','integer','>=',0,'<',10});
    eligible = eligible & ~ismember(descriptorSlot,parked);
end
loManifestSource = repmat("none",n,1);
if valid_ticks(frame.lo_ticks_10) && all(frame.lo_ticks_10>=0)
    loManifestSource(eligible) = "manifest_burst";
end
hasStepTable = valid_ticks(frame.lo_init_ticks_10) && all(frame.lo_init_ticks_10>=0) && ...
    valid_ticks(frame.lo_step_ticks_10);
hasStep = eligible & hasStepTable & ~frame.loError;
loManifestSource(hasStep) = "manifest_step2x10";
loTrackingMode = repmat(loMode,n,1);
if loMode=="AUTO"
    loTrackingMode(:) = p.loTrackingMode;
    loTrackingMode(hasStep) = "MOVING_QUANTIZED_400MHZ";
end
cropWindowMode = repmat(cropMode,n,1);
if cropMode=="AUTO"
    cropWindowMode(:) = p.cropWindowMode;
    cropWindowMode(hasStep) = "FIXED_FIRST_PULSE";
end
loSource = repmat("scalar_fallback",n,1);
loStartSecPerPulse = cell(n,1);
tauRefSec = zeros(n,1);
pulse = (0:w.Na-1).';
useStep = hasStep & loTrackingMode=="MOVING_QUANTIZED_400MHZ";
if any(useStep)
    idx = descriptorSlot(useStep)+1;
    init = double(frame.lo_init_ticks_10(idx));
    step = double(frame.lo_step_ticks_10(idx));
    starts = (init(:).' + pulse .* step(:).') ./ clockHz;
    assert(all(isfinite(starts),'all'),'MD_ZT:LoStarts','逐脉冲本振起点超出有限秒数范围。');
    loStartSecPerPulse(useStep) = num2cell(starts,1).';
    loSource(useStep) = "manifest_step2x10";
    % 起点表已含硬件偏置，另加参考延时，保留初值量化误差和逐脉冲整数步进。
    delay = opt(o,'tauRefSec',[]);
    if isempty(delay)
        offsetUs = opt(o,'loOffsetUs',opt(frame,'lo_offset_us',0));
        validateattributes(offsetUs,{'numeric'},{'scalar','real','finite'},mfilename,'lo_offset_us');
        delay = -double(offsetUs)*1e-6;
    end
    tauRefSec(useStep) = double(delay);
end
analytic = ~useStep & loTrackingMode~="FIXED_FIRST_PULSE";
if any(analytic)
    hz = double(bias(mod(descriptorSlot(analytic),numel(bias))+1));
    first = 2*frame.rangeM(analytic)/w.propagationSpeed - hz(:)/w.kr;
    starts = first.' + (pulse*w.Ta) .* (2*frame.velocityMps(analytic).')/w.propagationSpeed;
    quantized = loTrackingMode(analytic)=="MOVING_QUANTIZED_400MHZ";
    starts(:,quantized) = round(starts(:,quantized)*clockHz)/clockHz;
    loStartSecPerPulse(analytic) = num2cell(starts,1).';
    loSource(analytic) = "velocity_prior";
end
metadata = table(descriptorSlot,loManifestSource,loSource,loStartSecPerPulse,tauRefSec,loTrackingMode,cropWindowMode);
end

function ok = valid_ticks(x)
%VALID_TICKS 检查本振表的长度与整数值。
% 功能说明：初值及步长共用结构检查，初值的符号由调用方检查。
% 输入参数：x 为原始清单字段或 []，单位 tick。
% 输出参数：ok 为标量 logical。
ok = isnumeric(x) && isreal(x) && isvector(x) && numel(x)>=10 && all(isfinite(x)) && all(x==fix(x));
end

function [slots,ids] = associate_frames(frames,gate)
% slots(k,j) 为第 k 个 CPI 中航迹 j 的 MATLAB 槽下标，0 表示未检出。
[~,order] = sort([frames.epochSec]);
slots = zeros(numel(frames),0);
ids = zeros(0,1);
lastR = zeros(0,1); lastV = lastR; lastT = lastR;
for k = order(:).'
    f = frames(k);
    predicted = lastR+lastV.*(f.epochSec-lastT);
    [tracks,seen] = nearest_pairs(predicted,f.rangeM,gate);
    new = setdiff((1:numel(f.rangeM)).',seen,'stable');
    for s = reshape(new, 1, [])
        id = f.targetId(s);
        if ismember(id,ids), id = max(ids)+1; end
        ids(end+1,1) = id; %#ok<AGROW>
        tracks(end+1,1) = numel(ids); %#ok<AGROW>
        seen(end+1,1) = s; %#ok<AGROW>
    end
    slots(k,tracks) = seen.';
    lastR(tracks,1) = f.rangeM(seen);
    lastV(tracks,1) = f.velocityMps(seen);
    lastT(tracks,1) = f.epochSec;
end
end

function [left,right] = nearest_pairs(predicted,observed,gate)
% 在距离门内优先保留最大数目的配对，再使全体配对的距离和最小。
d = abs(predicted(:)-observed(:).');
if isempty(d)
    left = zeros(0,1); right = zeros(0,1);
    return
end
d(d>gate) = Inf;
pairs = matchpairs(d/max(1,gate),min(size(d))+1);
left = pairs(:,1); right = pairs(:,2);
end

function records = associate_rv(frames,slots,rv,gate,cycleApplied)
% 对独立采样的 RV 在其实际测量时刻做关联。第四列标记最近一次 HRRP 观测。
t = [frames.epochSec].';
records = repmat({zeros(0,4)},size(slots,2),1);
for epoch = reshape(unique(rv(:,1)), 1, [])
    obs = rv(rv(:,1)==epoch,:);
    anchor = zeros(size(records));
    prediction = nan(size(records));
    for i = 1:numel(records)
        present = find(slots(:,i)>0);
        k = 0;
        if size(obs,2)==4, k = obs(1,4); end
        if k==0 || slots(k,i)==0
            [~,near] = min(abs(t(present)-epoch));
            k = present(near);
        end
        s = slots(k,i);
        anchor(i) = k;
        % 回卷首帧虽借邻帧预测，不能挤掉邻帧自身的锁存记录。
        if cycleApplied, anchor(i) = obs(1,4); end
        prediction(i) = frames(k).rangeM(s)+frames(k).velocityMps(s)*(epoch-t(k));
    end
    [ii,jj] = nearest_pairs(prediction,obs(:,2),gate);
    for m = 1:numel(ii)
        i = ii(m);
        records{i}(end+1,:) = [obs(jj(m),1:3),anchor(i)];
    end
end
end

function [out,row] = process_track(frames,slots,id,measured,w,p,fd,half,gateBounds,bias,idCfg,o)
%PROCESS_TRACK 拟合单条航迹的平动参数并识别锥尖微动。
% 功能说明：逐帧成像并保留原始峰值，依次按直线趋势和初拟合残差筛选多普勒内点。
% 输入参数：frames 为 K×1 帧结构，slots 为 K×1 槽号，id 为航迹号，measured 为
%   M×4 count 记录 [历元 (s)、距离 (m)、速度 (m/s)、锚点帧下标]。w、p 为波形和
%   成像配置，fd 为多普勒轴 (Hz)，half 为积分半宽 (bin)，gateBounds 为距离窗 (m)
%   或 []，bias 为本振频偏向量 (Hz)，idCfg、o 为识别配置和会话选项。
% 输出参数：out、row 为标量结构，分别保存逐帧诊断与拟合结果、目标摘要。
kList = find(slots>0);
[t,order] = sort([frames(kList).epochSec].');
kList = kList(order);
n = numel(t);
r = zeros(n,1); v = zeros(n,1); wireIds = zeros(n,1);
for j = 1:n
    f = frames(kList(j));
    s = slots(kList(j));
    r(j) = f.rangeM(s); v(j) = f.velocityMps(s); wireIds(j) = f.targetId(s);
end
[record,isCount] = track_fit_record(measured,kList,t,r,v);
fitEpochSec = mean(record(:,1));
x = record(:,1)-fitEpochSec;
aVel = NaN; rmsM = NaN; inlierCount = NaN;
nEpochs = numel(unique(x));
if nEpochs>=2
    cv = [ones(size(x)),x]\record(:,3);
    aVel = cv(2);
end
if nEpochs>=3
    [coeff,rmsM,inlierCount] = fit_quadratic_range(x,record(:,2),nEpochs,o.rangeFitMethod);
    aHat = coeff(3);
    fitSource = "range_quadratic";
elseif isfinite(aVel)
    aHat = aVel;
    fitSource = "velocity_slope";
else
    aHat = 0;
    fitSource = "single_epoch_cv";
end
latched = struct('t',t,'rangeM',r,'velocityMps',v,'mode',"measured");
if p.phaseCompensationMode=="MODEL_CA" && o.useFittedVelocityPrior && fitSource=="range_quadratic"
    % 拟合以入选记录的平均历元为原点，速度须在各 ISAR 首脉冲时刻求值。
    latched.velocityMps = coeff(2) + aHat*(t-fitEpochSec);
end
images = cell(n,1);
variance = cell(0,1);
doVariance = opt(o,'includeVarianceImage',false);
if doVariance, variance = cell(n,1); end
tracks = nan(n,1);
gateBins = nan(n,1);
basePeakBin = nan(n,1);
hrrpSnrDb = nan(n,1);
tipRelDb = nan(n,1);
dopplerFocusDb = nan(n,1);
frameRows = cell(n,1);
loStartSec = zeros(n,1);
rcmcShiftSource = repmat("zero",n,1);
rcmcMaxAbsShiftBins = zeros(n,1);
needRef = p.phaseCompensationMode=="MODEL_CA" || (~isempty(gateBounds) && o.tipGateReference=="prior");
searchBins = repmat([1,p.hrrfBins],n,1);
integrationBins = nan(n,2);
adcDelaySec = o.adcDelayUs*1e-6;
for j = 1:n
    k = kList(j);
    s = slots(k);
    hz = bias(mod(wireIds(j),numel(bias))+1);
    prior = isar_cone_processing_prior(latched,j,aHat,hz,w);
    prior.processingVelocityMps = v(j);
    meta = frames(k).slotMetadata(s,:);
    frameRows{j} = meta;
    % G2 截窗以描述符的未量化参考起点定位；硬件 tick 只描述去斜用的 LO。
    loStartSec(j) = prior.loStartSec;
    prior.loStartSecPerPulse = meta.loStartSecPerPulse{1};
    % RF 与 LO 同步延后，G2 零点和清单中的本振偏置保持原值。
    prior.tauTxSec = adcDelaySec;
    prior.tauRefSec = meta.tauRefSec+adcDelaySec;
    pFrame = p;
    pFrame.loTrackingMode = meta.loTrackingMode;
    pFrame.cropWindowMode = meta.cropWindowMode;
    shifts = frame_shifts(o.rcmcShifts,k,s,numel(frames),numel(frames(k).targetId),w.Na);
    if ~isempty(o.rcmcShifts), rcmcShiftSource(j) = "explicit"; end
    H = double(frames(k).iq(:,:,s));
    profile = mean(abs(H),1);
    [peak,pkBin] = max(profile);
    basePeakBin(j) = pkBin;
    hrrpSnrDb(j) = 20*log10(peak/max(median(profile),eps));
    ref = [];
    if needRef
        pulseTime = t(j)+(0:w.Na-1).'*w.Ta;
        ref = isarpath_prior_phase(w,prior,pulseTime,pFrame,shifts,"MODEL_CA");
        if isempty(o.rcmcShifts) && pFrame.cropWindowMode=="FIXED_FIRST_PULSE"
            % 孔径中点与 G6 无关。复用共享模型的中点，位移非零时再按实际坐标求相位。
            shifts = fixed_crop_shifts(w,prior,pulseTime,pFrame,ref.apertureMidpointSec,o.rcmcSearchRadiusBins);
            rcmcShiftSource(j) = "model_fixed_crop";
            if any(shifts)
                ref = isarpath_prior_phase(w,prior,pulseTime,pFrame,shifts,"MODEL_CA");
            end
        end
    end
    rcmcMaxAbsShiftBins(j) = max(abs(shifts));
    if ~isempty(gateBounds)
        if o.tipGateReference=="peak"
            raw = round(pkBin + gateBounds/p.rangeBinSpacingM);
            bins = [max(1,raw(1)),min(p.hrrfBins,raw(2))];
            if bins(1)>bins(2), bins = [NaN NaN]; end
            searchBins(j,:) = bins;
        else
            searchBins(j,:) = tip_search_bins(gateBounds,w,prior,pFrame,ref);
        end
    end
    if pFrame.phaseCompensationMode=="DOMINANT"
        refSig = H(:,pkBin);
        refSig(abs(refSig)==0) = 1;
        total = H .* exp(-1i*angle(refSig));
    else
        total = isarpath_phase_compensate(H,pFrame,ref);
    end
    [images{j},valid] = isarpath_azimuth_fft(total,pFrame);
    if isnan(searchBins(j,1))
        warning('MD_ZT:EmptyTipGate','航迹 %d 的 CPI %d 距离窗内无 HRRP 单元，跳过该帧峰值提取。',id,frames(k).cpi);
    elseif valid
        [tracks(j),gateBins(j),integrationBins(j,:),peakRow] = extract_peak(total,fd,half,searchBins(j,:));
        if isfinite(gateBins(j))
            % 共享成像输出已按全图最大幅度归一化，取选中距离列和插值前的峰行。
            col = images{j}(:,gateBins(j));
            tipRelDb(j) = 20*log10(col(peakRow));
            dopplerFocusDb(j) = 20*log10(max(col)/max(median(col),eps));
        end
    end
    if doVariance
        if pFrame.phaseCompensationMode=="VARIANCE_UNIT"
            variance{j} = images{j};
        else
            pv = pFrame;
            pv.phaseCompensationMode = "VARIANCE_UNIT";
            variance{j} = isarpath_azimuth_fft(isarpath_phase_compensate(H,pv),pv);
        end
    end
end
frameMetadata = vertcat(frameRows{:});
frameMetadata.cpi = [frames(kList).cpi].';
frameMetadata.loStartSec = loStartSec;
frameMetadata.rcmcShiftSource = rcmcShiftSource;
frameMetadata.rcmcMaxAbsShiftBins = rcmcMaxAbsShiftBins;
frameMetadata.basePeakBin = basePeakBin;
frameMetadata.hrrpSnrDb = hrrpSnrDb;
frameMetadata.tipRelDb = tipRelDb;
frameMetadata.tipRangeBin = gateBins;
frameMetadata.tipGateSearchBins = searchBins;
frameMetadata.tipGateIntegrationBins = integrationBins;
frameMetadata.tipGateHit = ~isempty(gateBounds) & isfinite(gateBins);
frameMetadata.dopplerFocusDb = dopplerFocusDb;
good = isfinite(tracks);
trackOutlier = false(n,1);
if o.rejectTrackOutliers && nnz(good)>=10
    trackOutlier(good) = detect_track_outliers(t(good),tracks(good));
end
inlier = good & ~trackOutlier;
numFrames = nnz(inlier);
identification = [];
mode = "";
theta = nan(1,4);
status = "INSUFFICIENT_FRAMES";
if numFrames>=9
    peaks = table(t(inlier),tracks(inlier),'VariableNames',{'slowTimeSec','extractedTipPeakHz'});
    % 剔除跳点产生的空洞不改变原始采样步长及其对应的识别频带。
    step = diff(t(good));
    if max(abs(step-median(step))) <= 1e-8*median(step)
        idCfg = set_sample_step(idCfg,median(step));
    end
    idOptions = struct('Cfg',idCfg,'DopplerBinHz',fd(2)-fd(1));
    identification = md_identify_tip_mode_batch(peaks,idOptions);
    if o.rejectTrackOutliers && numFrames>=12
        fitOutlier = detect_fit_outliers(identification.fits,numFrames);
        if any(fitOutlier)
            trackOutlier(inlier) = fitOutlier;
            inlier = good & ~trackOutlier;
            numFrames = nnz(inlier);
            identification = md_identify_tip_mode_batch(peaks(~fitOutlier,:),idOptions);
        end
    end
    mode = identification.model;
    theta = identification.selected.theta;
    status = "OK";
end
frameMetadata.trackOutlier = trackOutlier;
row = struct('targetIndex',id,'numFrames',numFrames,'fittedAccelMps2',aHat, ...
    'velSlopeAccelMps2',aVel,'rangeFitRmsM',rmsM,'selectedMode',mode, ...
    'fpHz',theta(1),'alphaDeg',theta(2),'swingAmpDeg',theta(3),'fwHz',theta(4),'status',status);
out = struct('targetIndex',id,'tFrames',t,'cpi',[frames(kList).cpi].','targetId',wireIds, ...
    'rangeM',r,'velocityMps',v,'tracksHz',tracks,'gateCenterBins',gateBins, ...
    'tipRangeBin',gateBins,'frameMetadata',frameMetadata, ...
    'isarImages',{images},'varianceIsarImages',{variance},'identification',identification, ...
    'aHat',aHat,'accelerationSource',fitSource,'rangeFitInlierCount',inlierCount,'status',status,'fitRecord', ...
    table(record(:,1),record(:,2),record(:,3),isCount, ...
    'VariableNames',{'epochSec','rangeM','velocityMps','isCount'}));
end

function [record,isCount] = track_fit_record(measured,kList,t,r,v)
%TRACK_FIT_RECORD 为距离二次拟合和速度斜率拟合选取同一组记录。
% 功能说明：优先使用原始 count，避免将已去偏的锁存距离混入；不足三个独立
%   历元时才补锁存记录，并用公共锚点的平均速度消除两个采样时刻间的位移。
% 输入参数：measured 为 M×4 double [历元 (s)、距离 (m)、速度 (m/s)、锚点帧下标]，
%   kList、t、r、v 为 N×1 double，依次为帧下标、锁存历元 (s)、距离 (m)、速度 (m/s)。
% 输出参数：record 为按时间排序的 L×3 double [历元 (s)、距离 (m)、速度 (m/s)]，
%   isCount 为 L×1 logical，标记原始 count 记录。
record = measured(:,1:3);
isCount = true(size(record,1),1);
if numel(unique(measured(:,1)))<3
    useLatch = ~ismember(kList,measured(:,4));
    [shared,idx] = ismember(measured(:,4),kList);
    biasM = 0;
    if any(useLatch) && any(shared)
        idx = idx(shared);
        dtSec = t(idx)-measured(shared,1);
        biasM = median(measured(shared,2)+0.5*(measured(shared,3)+v(idx)).*dtSec-r(idx));
    end
    record = [record;t(useLatch),r(useLatch)+biasM,v(useLatch)];
    isCount = [isCount;false(nnz(useLatch),1)];
end
[record,order] = sortrows(record,1);
isCount = isCount(order);
end

function outlier = detect_track_outliers(t,y)
%DETECT_TRACK_OUTLIERS 用 Theil-Sen 直线和残差 MAD 标记锥尖多普勒跳点。
% 功能说明：按时间先后枚举不同历元的点对，每对只计算一次斜率。阈值下限为 165 Hz。
% 输入参数：t、y 为 N×1 double，分别为有效帧的互异历元 (s) 和峰频率 (Hz)，N≥10。
% 输出参数：outlier 为 N×1 logical，true 表示该峰不参与模式识别。
[i,j] = find(t < t.');
slopeHzPerSec = median((y(j)-y(i))./(t(j)-t(i)));
dtSec = t-median(t);
c0Hz = median(y-slopeHzPerSec*dtSec);
resHz = y-(c0Hz+slopeHzPerSec*dtSec);
madHz = median(abs(resHz-median(resHz)));
thrHz = max(165,2.5*madHz);
outlier = abs(resHz)>thrHz;
end

function outlier = detect_fit_outliers(fits,numFrames)
%DETECT_FIT_OUTLIERS 用初拟合残差检测直线趋势未能检出的锥尖跳点。
% 功能说明：选 RSS 最小的候选以保留合法双微动，按绝对残差优先剔除最严重的跳点。
% 输入参数：fits 为 1×4 cell，含 H0 至 H3 的初拟合结构及按内点顺序排列的残差 (Hz)。
%   numFrames 为第一阶段保留的帧数，double 标量，至少 12。
% 输出参数：outlier 为 numFrames×1 logical，标记第一阶段内点中的新增跳点。
[~,best] = min(cellfun(@(fit) fit.rss,fits));
resHz = fits{best}.residual;
validateattributes(resHz,{'double'},{'real','finite','column','numel',numFrames});
sigmaHz = 1.4826*median(abs(resHz-median(resHz)));
thrHz = max(75,4.5*sigmaHz);
limit = min(max(1,floor(0.15*numFrames)),numFrames-9);
[largestHz,idx] = maxk(abs(resHz),limit);
outlier = false(numFrames,1);
outlier(idx(largestHz>thrHz)) = true;
end

function [coeff,rmsM,inlierCount] = fit_quadratic_range(x,r,nEpochs,method)
%FIT_QUADRATIC_RANGE 由距离记录估计平均历元处的位置、速度和加速度。
% 功能说明：保留原 OLS 解，明显离群时尝试 Tukey 双权迭代，任一轮不可靠即回退。
% 输入参数：x、r 为 N×1 double，分别为居中时间 (s) 和距离 (m)，
%   nEpochs 为不同历元数 (至少 3)，method 为标量 string，取 "robust" 或 "ols"。
% 输出参数：coeff 为 3×1 double [距离 (m)；速度 (m/s)；加速度 (m/s²)]，
%   rmsM 为全点残差 RMS (m)，inlierCount 为权重大于 0.1 的点数，OLS 时为 N。
aHat = isar_ca_record_acceleration(struct('t',x,'rangeM',r));
linear = [ones(size(x)),x];
detrended = r-0.5*aHat*x.^2;
lineCoeff = linear\detrended;
coeff = [lineCoeff;aHat];
rmsM = sqrt(mean((detrended-linear*lineCoeff).^2));
inlierCount = numel(x);
if method=="ols" || nEpochs<6, return; end

X = [linear,0.5*x.^2];
res = r-X*coeff;
maxResM = max(abs(res));
if maxResM<=0.5, return; end
scaleM = 1.4826*median(abs(res));
if maxResM<=3*scaleM
    % 短序列首尾点的杠杆值较大，OLS 可能掩盖回卷首帧的跳变。
    % 以留一残差 res./(1-h) 复核，比较时避免除以接近零的分母。
    [basis,~] = qr(X,0);
    leverage = sum(basis.^2,2);
    if all(abs(res)<=3*scaleM*(1-leverage)), return; end
end

candidate = coeff;
minInliers = max(4,ceil(0.5*numel(x)));
for iteration = 1:15
    u = res/(4.685*max(scaleM,0.15));
    weights = max(0,1-u.^2).^2;
    count = nnz(weights>0.1);
    if count<minInliers || ~(rcond(X.'*(weights.*X))>1e-12), return; end
    % 条件数仅作护栏，直接解加权最小二乘以免放大舍入误差。
    rootW = sqrt(weights);
    updated = (rootW.*X)\(rootW.*r);
    if any(~isfinite(updated)), return; end
    change = max(abs(updated-candidate));
    candidate = updated;
    res = r-X*candidate;
    if change<1e-10, break; end
    scaleM = 1.4826*median(abs(res));
end
coeff = candidate;
rmsM = sqrt(mean(res.^2));
inlierCount = count;
end

function cfg = set_sample_step(cfg,dt)
%SET_SAMPLE_STEP 用慢时间采样步长约束识别频带。
% 功能说明：仅在奈奎斯特频率高于搜索下限时收紧搜索上限。
% 输入参数：cfg 为识别配置，dt 为正标量采样间隔 (s)。
% 输出参数：cfg 为更新采样间隔和搜索上限 (Hz) 的配置。
cfg.sampleStepSec = dt;
nyquist = 0.5/dt;
if nyquist>cfg.minFrequencyHz
    cfg.maxFrequencyHz = min(cfg.maxFrequencyHz,nyquist);
end
end

function shifts = frame_shifts(allShifts,k,s,nFrames,nSlots,na)
if isempty(allShifts)
    shifts = zeros(na,1);
elseif iscell(allShifts)
    assert(numel(allShifts)==nFrames && isequal(size(allShifts{k}),[na,nSlots]), ...
        'MD_ZT:RcmcShape','位移 cell 需逐帧提供 Na×N。');
    shifts = allShifts{k}(:,s);
elseif isvector(allShifts) && numel(allShifts)==na
    shifts = allShifts(:);
else
    assert(isnumeric(allShifts) && size(allShifts,1)==na && size(allShifts,2)==nFrames, ...
        'MD_ZT:RcmcShape','数值位移需为 Na×K 或 Na×K×槽。');
    if ismatrix(allShifts), shifts = allShifts(:,k); else, shifts = allShifts(:,k,s); end
end
validateattributes(shifts,{'numeric'},{'real','finite','column','numel',na});
shifts = double(shifts);
end

function shifts = fixed_crop_shifts(w,prior,pulseTime,p,midSec,radiusBins)
%FIXED_CROP_SHIFTS 估计固定 G5 截窗下 G6 相对首脉冲的整数距离位移。
% 功能说明：同带宽实测链路先折叠正频，再扣色散，逐脉冲取整后减首门。
% 输入参数：w、prior、p 为波形、运动先验、处理设置标量结构，pulseTime、midSec
%   为 Na×1 double 绝对慢时间和共享模型的孔径中点快时间 (s)，radiusBins 为
%   非负整数搜索半径 (bin) 或 []（不限幅）。
% 输出参数：shifts 为 Na×1 double 位移 (bin)，首元素为零。
dt = pulseTime-prior.epochSec;
beatHz = abs(signed_beat_hz(w,prior,p,dt,midSec));
if p.dispersionCompensationEnabled
    procVel = prior.velocityMps;
    if isfield(prior,'processingVelocityMps') && ~isempty(prior.processingVelocityMps)
        procVel = prior.processingVelocityMps;
    end
    startSec = prior.loStartSec;
    if p.timeWindowMode=="MOVING_PULSE"
        startSec = startSec + 2*procVel*dt/w.propagationSpeed;
    end
    segmentStartSec = round((startSec-p.timeMarginSamples/w.fs_scope)*w.fs_scope)/w.fs_scope;
    localWindowTimeSec = midSec-segmentStartSec;
    dispersionHz = (2*procVel/w.propagationSpeed)*(2*w.kr*localWindowTimeSec+w.fL);
    beatHz = beatHz-dispersionHz;
end
bins = round(beatHz/p.frequencyBinSpacingHz);
shifts = bins-bins(1);
if ~isempty(radiusBins)
    shifts = max(-radiusBins,min(radiusBins,shifts));
end
end

function signedHz = signed_beat_hz(w,prior,p,dt,midSec)
%SIGNED_BEAT_HZ 求同带宽 MODEL_CA 先验在有效孔径中点的有符号拍频。
% 功能说明：按实测本振起点求脉内时变距离和多普勒，保留折叠前的频率符号。
% 输入参数：w、prior、p 为波形、运动先验、处理设置标量结构，dt、midSec 为
%   首脉冲或全帧的 N×1 double 相对慢时间及孔径中点快时间 (s)。
% 输出参数：signedHz 为 N×1 double，色散补偿前的拍频 (Hz)。
modelTime = dt+midSec;
rangeM = prior.rangeM+prior.velocityMps*modelTime+0.5*prior.accelerationMps2*modelTime.^2;
% 与 isarpath_prior_phase 的同带宽分支一致，固定本振配随动截窗时两路均不加延时。
foldBeat = p.loTrackingMode~="FIXED_FIRST_PULSE" || p.cropWindowMode=="FIXED_FIRST_PULSE";
txDelaySec = 0;
if foldBeat && isfield(prior,'tauTxSec') && ~isempty(prior.tauTxSec)
    txDelaySec = prior.tauTxSec;
end
arrivalSec = txDelaySec+2*rangeM/w.propagationSpeed;
velocityMps = prior.velocityMps+prior.accelerationMps2*modelTime;
if p.loTrackingMode=="FIXED_FIRST_PULSE"
    loStartSec = round(prior.loStartSec*w.fs)/w.fs;
    if p.cropWindowMode=="FIXED_FIRST_PULSE"
        loStartSec = loStartSec+round(prior.tauRefSec*w.fs)/w.fs;
    end
else
    loStartSec = prior.loStartSecPerPulse(1:numel(dt))+prior.tauRefSec;
end
signedHz = w.kr*(arrivalSec-loStartSec) + ...
    2*velocityMps/w.propagationSpeed.*(w.fL+w.kr*(midSec-arrivalSec));
end

function bins = tip_search_bins(boundsM,w,prior,p,ref)
%TIP_SEARCH_BINS 将相对先验中心的距离窗映射到板内已对齐的 HRRP 列。
% 功能说明：从首脉冲裁剪坐标恢复正频谱距离轴，裁掉 1024 列以外的部分。
% 输入参数：boundsM 为含系统偏心的 2×1 距离窗 (m)，w、prior、p、ref
%   分别为当前实测波形、运动先验、处理设置和 MODEL_CA 相位参考结构。
% 输出参数：bins 为 1×2 double，一基闭区间 [首列 末列]，无交集时为 [NaN NaN]。
% RCMC 对齐到首脉冲。两个 G5 模式的裁剪中心都映射到一基列 floor(Nr/2)+1。
% fixedGateOffsetHz 已扣除该脉冲的实际裁剪中心、色散及传入的 RCMC 位移。
centre = floor(p.hrrfBins/2)+1 + ref.fixedGateOffsetHz/p.frequencyBinSpacingHz;
% 正频支路在零拍频处折叠。用孔径中点的有符号 IF 判定距离轴方向。
signedHz = signed_beat_hz(w,prior,p,0,ref.apertureMidpointSec(1));
if p.loTrackingMode=="FIXED_FIRST_PULSE" && p.cropWindowMode=="MOVING_VELOCITY"
    % 旧相位分支保留有符号的中心频率。G5 截取的仍是折叠后的正频谱。
    centre = centre + (abs(signedHz)-signedHz)/p.frequencyBinSpacingHz;
end
% 以 m 表示中心到零拍频的有符号距离，跨零时取折叠区间的完整像。
fromDcM = signedHz*p.rangeBinSpacingM/p.frequencyBinSpacingHz;
endsM = fromDcM + boundsM;
if endsM(1)>=0
    displacementM = boundsM + min(0,2*fromDcM);
elseif endsM(2)<=0
    displacementM = -flipud(boundsM) - max(0,2*fromDcM);
else
    displacementM = [0;max(abs(endsM))] - abs(fromDcM);
end
relativeM = ((1:p.hrrfBins) - centre)*p.rangeBinSpacingM;
keep = find(relativeM>=displacementM(1) & relativeM<=displacementM(2));
if isempty(keep)
    bins = [NaN NaN];
else
    bins = keep([1 end]);
end
end

function [hz,b,limits,i0] = extract_peak(total,fd,half,searchBins)
%EXTRACT_PEAK 在给定距离窗内选列、积分并细化多普勒峰。
% 功能说明：搜索窗同时限制门中心与积分边缘，零能量返回 NaN。
% 输入参数：total 为 Na×Nr 复距离像，fd 为多普勒轴 (Hz)，half 为积分半宽 (bin)，
%   searchBins 为 1×2 一基搜索边界。
% 输出参数：hz 为峰频率 (Hz)，b 为门中心，limits 为 1×2 实际积分边界 (bin)，
%   i0 为插值前多普勒峰的一基行号。
candidate = searchBins(1):searchBins(2);
[energy,idx] = max(sum(abs(total(:,candidate)).^2,1));
if energy==0
    hz = NaN; b = NaN; limits = [NaN NaN]; i0 = NaN;
    return
end
b = candidate(idx);
limits = [max(searchBins(1),b-half),min(searchBins(2),b+half)];
gate = limits(1):limits(2);
spectrum = fftshift(fft(total(:,gate),numel(fd),1),1)/size(total,1);
power = sum(abs(spectrum).^2,2);
[~,i0] = max(power);
hz = fd(i0);
if i0>1 && i0<numel(fd)
    bins = i0+[1 0 -1];
    lp = log(max(power(bins),realmin));
    if lp(3)-2*lp(2)+lp(1)<0, hz = signal.Peak_fit(fd(bins),lp); end
end
end

function figs = plot_session(result,visible)
figs = gobjects(2,1);
figs(1) = figure('Name','实测锥尖多普勒轨迹','Visible',visible);
ax = axes(figs(1)); hold(ax,'on');
for t = result.perTarget
    plot(ax,t.tFrames,t.tracksHz,'o-','DisplayName',sprintf('目标 %d',t.targetIndex));
end
grid(ax,'on'); legend(ax,'show'); xlabel(ax,'ISAR 首脉冲历元 (s)'); ylabel(ax,'锥尖峰值 (Hz)');
figs(2) = figure('Name','实测加速度与微动识别','Visible',visible);
ax = axes(figs(2));
T = result.summaryTable;
x = (1:height(T)).';
plot(ax,x,T.fittedAccelMps2,'o',x,T.velSlopeAccelMps2,'x');
labels = "目标 "+string(T.targetIndex)+" "+T.selectedMode;
labels(T.status~="OK") = "目标 "+string(T.targetIndex(T.status~="OK"))+" 帧数不足";
xticks(ax,1:height(T)); xticklabels(ax,labels);
ylabel(ax,'径向加速度 (m/s²)'); legend(ax,{'成像用加速度','速度斜率'}); grid(ax,'on');
end

function value = opt(s,key,fallback)
if isfield(s,key) && ~isempty(s.(key)), value = s.(key); else, value = fallback; end
end

