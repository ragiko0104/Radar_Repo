%% 1. 示波器参数、会话与运动参数来源、工程初始化
% 首次按 Ctrl+Enter 逐节执行。已有工作区变量优先，可选中赋值语句按 F9 改参。
% 仅第 2 节 live 连接示波器。同一帧重跑第 3、4 节，单独换观察目标只需跑第 4 节。
if ~exist('dsoIp','var'),                  dsoIp = '192.168.1.2'; end
if ~exist('dsoChannel','var'),             dsoChannel = 1; end % 1..2，CH1 为去斜拍频抽头
if ~exist('dsoSampleRateHz','var'),        dsoSampleRateHz = 200e6; end % 200e6 或 1e9
if ~exist('dsoCaptureDurationSec','var'),  dsoCaptureDurationSec = 33.3e-3; end % RV + ISAR + 0.1 ms
if ~exist('dsoTimebasePositionSec','var'), dsoTimebasePositionSec = 0; end % 记录左端相对触发沿 (s)
% 只采 ISAR 时，可设 dsoTimebasePositionSec = 1.2e-3 和 dsoCaptureDurationSec = 32.1e-3。
if ~exist('dsoTriggerSource','var'),       dsoTriggerSource = 'AUX'; end % AUX / EXT / CHAN2 / IMMEDIATE
if ~exist('dsoTriggerSlope','var'),        dsoTriggerSlope = 'NEG'; end % POS / NEG / EITH
if ~exist('dsoTriggerLevelV','var'),       dsoTriggerLevelV = 0.4; end
if ~exist('dsoUseMock','var'),             dsoUseMock = false; end
if ~exist('mockWaveform','var'),           mockWaveform = []; end % 实电压向量 (V) 或含 voltageV 的结构体

if ~exist('captureSource','var'),     captureSource = 'live'; end % live / file / workspace
if ~exist('enableSaveCapture','var'), enableSaveCapture = true; end % 仅 live，6.66M single 约 26 MB
if ~exist('sessionDir','var'),        sessionDir = ''; end % 绝对路径或 results 下短会话名
if ~exist('targetsJson','var'),       targetsJson = ''; end % 缺省读会话真值，缺失用工程 10 目标
if ~exist('captureMatPath','var'),    captureMatPath = ''; end % file 留空时选会话内本通道最新 MAT
if ~exist('rvCsvPath','var'),         rvCsvPath = ''; end
if ~exist('manifestPath','var'),      manifestPath = ''; end
if ~exist('mode','var'),              mode = ''; end % A / B，留空按 session_meta.json，缺省 A
if ~exist('motionSource','var'),      motionSource = 'auto'; end % auto / manifest / rv_csv / truth
if ~exist('motionFrameIndex','var'),  motionFrameIndex = 'last'; end % 或正整数，先匹配 RV 帧号，再按一基帧序
if ~exist('figVisible','var'),        figVisible = 'on'; end
if ~exist('enableSaveOutputs','var'), enableSaveOutputs = false; end
if ~exist('saveDir','var'),           saveDir = ''; end % 默认每帧一个时间戳目录

% 分节执行时 mfilename 可能指向临时脚本，F9 时还可能为空。
inspectRoot = fileparts(fileparts(mfilename('fullpath')));
if isempty(inspectRoot) || ~isfile(fullfile(inspectRoot,'startup_project.m'))
    try
        inspectEditorRoot = fileparts(fileparts(matlab.desktop.editor.getActiveFilename));
    catch
        inspectEditorRoot = '';
    end
    inspectRoots = {inspectEditorRoot,pwd,fileparts(pwd)};
    inspectRoots = inspectRoots(~cellfun('isempty',inspectRoots));
    inspectIdx = find(isfile(fullfile(inspectRoots,'startup_project.m')),1);
    assert(~isempty(inspectIdx),'hil:MissingStartup', ...
        '未找到 startup_project.m，请在 RV_ISAR_Path 根目录或 code 目录执行第 1 节。');
    inspectRoot = inspectRoots{inspectIdx};
end
run(fullfile(inspectRoot,'startup_project.m'));
addpath(fullfile(inspectRoot,'bench','matlab'));

%% 2. 获取一帧拍频回波与指定帧的运动参数（实采 / 文件 / 复用内存）
mustBeTextScalar(captureSource);
mustBeMember(string(captureSource),["live","file","workspace"]);
mustBeTextScalar(sessionDir);
mustBeTextScalar(targetsJson);
mustBeTextScalar(captureMatPath);
mustBeTextScalar(rvCsvPath);
mustBeTextScalar(manifestPath);
mustBeTextScalar(saveDir);
mustBeTextScalar(mode);
mustBeTextScalar(motionSource);
mustBeMember(string(motionSource),["auto","manifest","rv_csv","truth"]);
if isnumeric(motionFrameIndex)
    validateattributes(motionFrameIndex,{'numeric'},{'scalar','integer','positive','finite','<=',flintmax});
else
    mustBeTextScalar(motionFrameIndex);
    mustBeMember(string(motionFrameIndex),"last");
end
validateattributes(enableSaveCapture,{'logical','numeric'},{'scalar','binary'});
validateattributes(dsoUseMock,{'logical','numeric'},{'scalar','binary'});
validateattributes(dsoChannel,{'numeric'},{'scalar','integer','>=',1,'<=',2});
validateattributes(dsoSampleRateHz,{'numeric'},{'scalar','real','finite'});
mustBeMember(dsoSampleRateHz,[200e6 1e9]);
validateattributes(dsoCaptureDurationSec,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(dsoTimebasePositionSec,{'numeric'},{'scalar','real','finite'});

inspectSessionDir = string(sessionDir);
truthPath = string(targetsJson);
isarManifestPath = string(manifestPath);
isarCsvPath = string(rvCsvPath);
sessionMeta = struct();
debugParent = fullfile(inspectRoot,'results','isar_debug');
if inspectSessionDir ~= ""
    if fileparts(inspectSessionDir) == ""
        inspectSessionDir = fullfile(inspectRoot,'results',inspectSessionDir);
    end
    assert(isfolder(inspectSessionDir),'hil:MissingSession','会话目录不存在：%s。',inspectSessionDir);
    debugParent = fullfile(inspectSessionDir,'uxr','isar_debug');
    metaPath = fullfile(inspectSessionDir,'session_meta.json');
    if isfile(metaPath)
        sessionMeta = jsondecode(fileread(metaPath,'Encoding','UTF-8'));
        validateattributes(sessionMeta,{'struct'},{'scalar'});
    end
    if truthPath == "" && isfile(fullfile(inspectSessionDir,'targets_truth.json'))
        truthPath = fullfile(inspectSessionDir,'targets_truth.json');
    end
    if isarManifestPath == "", isarManifestPath = fullfile(inspectSessionDir,'frame_manifest.jsonl'); end
    if isarCsvPath == ""
        isarCsvPath = fullfile(inspectSessionDir,'rv_frames.csv');
        if ~isfile(isarCsvPath)
            dryRuns = dir(fullfile(inspectSessionDir,'*','rv_frames.csv'));
            dryRuns = dryRuns(startsWith(string({dryRuns.folder}),fullfile(inspectSessionDir,'dryrun_')));
            if ~isempty(dryRuns)
                [~,newest] = max([dryRuns.datenum]);
                isarCsvPath = fullfile(dryRuns(newest).folder,"rv_frames.csv");
            end
        end
    end
elseif string(captureSource) == "file"
    error('hil:MissingSession','file 回放请指定 sessionDir。');
end

benchMode = upper(string(mode));
if benchMode == "" && isfield(sessionMeta,'mode'), benchMode = upper(string(sessionMeta.mode)); end
if benchMode == "", benchMode = "A"; end
mustBeTextScalar(benchMode);
mustBeMember(benchMode,["A","B"]);
sessionRadius = [];
if isfield(sessionMeta,'rcmcRadius') && (~isfield(sessionMeta,'mode') || strcmpi(benchMode,sessionMeta.mode))
    sessionRadius = sessionMeta.rcmcRadius;
end
simCfg = bench_apply_targets_config(rv_isar_default_config(),struct('targetsJson',truthPath));
simCfg.switches.runMode = "isar";
simCfg.isar.bodyRotationMode = "coneSpin";
simCfg.isar.postprocess.timeWindowMode = "MOVING_PULSE";
if isfield(sessionMeta,'waveform') && strcmpi(sessionMeta.waveform,'rcs10')
    simCfg.scatterer.modelTypes = "rcs_cone";
    simCfg.scatterer.overrides.initialAttitudeYprRad = [-3*pi/4,pi/2,0];
    simCfg.isar.postprocess.phaseCompensationMode = "MODEL_CA";
end
hilCfg = hil_default_config(struct('simCfg',simCfg));
hilCfg.tx.waveformType = "composite_rf";
hilCfg.rx.compositeSliceMode = "isar_only";
scene = rv_isar_build_scene(hilCfg.simCfg);
[isarPlan,isarSource] = hil_plan_waveforms(scene,hilCfg);
isarEpochSec = isarPlan.rvDurationSec + hilCfg.tx.rvIsarGapSec;
isarFrameScene = isarSource.atEpoch("isar",isarEpochSec);

inspectStamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
inspectFrameDir = string(saveDir);
if inspectFrameDir == "", inspectFrameDir = fullfile(debugParent,inspectStamp); end
inspectMatPath = "";
switch string(captureSource)
    case "live"
        mustBeNonzeroLengthText(dsoIp);
        mustBeTextScalar(dsoTriggerSource);
        mustBeMember(upper(string(dsoTriggerSource)),["AUX","EXT","CHAN2","IMMEDIATE"]);
        mustBeTextScalar(dsoTriggerSlope);
        mustBeMember(upper(string(dsoTriggerSlope)),["POS","NEG","EITH","POSITIVE","NEGATIVE","EITHER"]);
        validateattributes(dsoTriggerLevelV,{'numeric'},{'scalar','real','finite'});
        hilCfg.dso.ipAddress = string(dsoIp);
        hilCfg.dso.channel = dsoChannel;
        hilCfg.dso.sampleRateHz = double(dsoSampleRateHz);
        hilCfg.dso.captureDurationSec = double(dsoCaptureDurationSec);
        % 驱动按 ceil 下发点数。33.3 ms × 200 MSa/s 浮点乘积比 6660000 大一个 ulp。
        exactPoints = hilCfg.dso.captureDurationSec * hilCfg.dso.sampleRateHz;
        if exactPoints > round(exactPoints) && exactPoints-round(exactPoints) <= eps(exactPoints)
            hilCfg.dso.captureDurationSec = hilCfg.dso.captureDurationSec - eps(hilCfg.dso.captureDurationSec);
        end
        hilCfg.dso.timebasePositionSec = double(dsoTimebasePositionSec);
        hilCfg.dso.triggerSource = upper(string(dsoTriggerSource));
        hilCfg.dso.triggerSlope = upper(string(dsoTriggerSlope));
        hilCfg.dso.triggerLevelV = dsoTriggerLevelV;
        hilCfg.dso.useMock = logical(dsoUseMock);
        isarWave = mockWaveform;
        if ~isempty(isarWave)
            assert(logical(dsoUseMock),'hil:MockMode','提供 mockWaveform 时请设 dsoUseMock=true。');
            if isnumeric(isarWave), isarWave = struct('voltageV',isarWave); end
            assert(isstruct(isarWave) && isscalar(isarWave) && isfield(isarWave,'voltageV'), ...
                'hil:MockWaveform','模拟记录须含 voltageV。');
            if ~isfield(isarWave,'xorg'), isarWave.xorg = dsoTimebasePositionSec; end
        end
        if enableSaveCapture
            if ~isfolder(inspectFrameDir), mkdir(inspectFrameDir); end
            inspectMatPath = fullfile(inspectFrameDir,"isar_debug_ch"+dsoChannel+"_"+inspectStamp+".mat");
            assert(~isfile(inspectMatPath),'hil:CaptureExists','拒绝覆盖已有采集文件 %s。',inspectMatPath);
        end
        conn = hil_dso_connect(hilCfg,isarWave);
        try
            dsoCapture = hil_dso_capture(conn,hilCfg,struct('saveMatPath',inspectMatPath));
        catch cause
            conn.close();
            rethrow(cause);
        end
        conn.close();
    case "file"
        inspectMatPath = string(captureMatPath);
        if inspectMatPath == ""
            records = dir(fullfile(inspectSessionDir,'**','*.mat'));
            records = records(~[records.isdir]);
            names = lower(string({records.name}));
            tag = "ch"+dsoChannel;
            isarMatch = contains("_"+names,"_"+tag+"_") | endsWith("_"+names,"_"+tag+".mat");
            records = records(isarMatch & ~startsWith(names,["lo_debug_","rv_debug_"]));
            assert(~isempty(records),'hil:MissingCapture','会话内没有 CH%d 记录，请指定 captureMatPath。',dsoChannel);
            newest = find([records.datenum] == max([records.datenum]),1,'last');
            inspectMatPath = string(fullfile(records(newest).folder,records(newest).name));
        end
        assert(isfile(inspectMatPath) && endsWith(inspectMatPath,".mat",'IgnoreCase',true), ...
            'hil:MissingCapture','请选择有效的示波器 MAT 文件：%s。',inspectMatPath);
        dsoCapture = hil_load_dso_waveform(inspectMatPath);
        if string(captureMatPath) == "" && isfield(dsoCapture,'channel')
            assert(dsoCapture.channel == dsoChannel,'hil:CaptureChannel','记录通道与文件名不符。');
        end
    case "workspace"
        assert(exist('dsoCapture','var') && isstruct(dsoCapture) && isscalar(dsoCapture) && ...
            all(isfield(dsoCapture,{'voltageV','sampleRateHz','timeOriginSec'})), ...
            'hil:MissingCapture','工作区需有含 voltageV、sampleRateHz 和 timeOriginSec 的 dsoCapture。');
        validateattributes(dsoCapture.voltageV,{'numeric'},{'vector','nonempty','real','finite','nonsparse'});
        validateattributes(dsoCapture.sampleRateHz,{'numeric'},{'scalar','real','finite','positive'});
        validateattributes(dsoCapture.timeOriginSec,{'numeric'},{'scalar','real','finite'});
end
if inspectMatPath ~= "", fprintf('采集文件 %s\n',inspectMatPath); end
isarFsHz = double(dsoCapture.sampleRateHz);
isarCount = numel(dsoCapture.voltageV);
isarChannel = dsoChannel;
if isfield(dsoCapture,'channel'), isarChannel = dsoCapture.channel; end
fprintf('UXR CH%d 实际 %d 点，%.9g MSa/s，首点 %.12g s，模式 %s，场景 %d 个目标。\n', ...
    isarChannel,isarCount,isarFsHz/1e6,dsoCapture.timeOriginSec,benchMode,scene.nTargets);

% 两类日志按同一 RV 帧号选择。manifest 记录下一帧的下发值，已含中继外推和 range_offset_m。
% last 始终检查末帧，无目标时由 auto 回退到 CSV，避免悄悄拿上一帧成像。
loadedMotion = struct('source',"truth",'frameId',NaN,'hrrpFrameId',NaN, ...
    'rangeM',scene.truth.R0(:),'velocityMps',scene.truth.v_radial0(:),'targetsCount',scene.nTargets);
motionKinds = ["manifest","rv_csv"];
if string(motionSource) ~= "auto", motionKinds = motionKinds(motionKinds == string(motionSource)); end
for motionKind = motionKinds
    motionPath = isarManifestPath;
    if motionKind == "rv_csv", motionPath = isarCsvPath; end
    if motionPath == "" || ~isfile(motionPath)
        if string(motionSource) == "auto", continue; end
        error('hil:MissingMotion','未找到 %s 运动参数文件，请检查路径 %s。',motionKind,motionPath);
    end
    try
        hrrpFrameId = NaN;
        if motionKind == "manifest"
            manifestLines = strip(readlines(motionPath,'Encoding','UTF-8'));
            manifestLines(manifestLines == "") = [];
            assert(~isempty(manifestLines),'hil:MotionFrame','manifest 为空。');
            % last 只解码一行。数字选择时暂存对应行，遇到同号 RV 帧则优先采用它。
            searchRows = numel(manifestLines);
            if isnumeric(motionFrameIndex), searchRows = 1:numel(manifestLines); end
            entry = [];
            for rowIdx = searchRows
                item = jsondecode(manifestLines(rowIdx));
                validateattributes(item,{'struct'},{'scalar'});
                itemId = rowIdx;
                if isfield(item,'rv_frame_id')
                    itemId = item.rv_frame_id;
                elseif isfield(item,'frame_id')
                    itemId = item.frame_id;
                elseif isfield(item,'hrrp_frame_id')
                    itemId = item.hrrp_frame_id;
                end
                matched = ~isnumeric(motionFrameIndex) || isequal(itemId,motionFrameIndex);
                if matched || isequal(rowIdx,motionFrameIndex)
                    entry = item;
                    frameId = itemId;
                end
                if matched, break; end
            end
            assert(~isempty(entry),'hil:MotionFrame','manifest 中找不到帧 %s。',string(motionFrameIndex));
            if isfield(entry,'hrrp_frame_id')
                hrrpFrameId = entry.hrrp_frame_id;
                validateattributes(hrrpFrameId,{'numeric'},{'scalar','integer','nonnegative','finite'});
            end
            % rv_hrrp_host_relay.py 写入按下发槽排列的 [距离 Q5, 速度 Q5]。
            if isfield(entry,'targets_q5') && ~isempty(entry.targets_q5)
                pairs = entry.targets_q5;
                validateattributes(pairs,{'numeric'},{'real','integer','finite','2d'});
                pairs = double(pairs)/32;
            else
                % 兼容以 m 和 m/s 直接记录的目标列表。
                if isfield(entry,'sent_targets') && ~isempty(entry.sent_targets)
                    targets = entry.sent_targets;
                elseif isfield(entry,'targets') && ~isempty(entry.targets)
                    targets = entry.targets;
                else
                    error('hil:MotionFrame','manifest 帧 %d 没有目标。',frameId);
                end
                if isstruct(targets)
                    if isfield(targets,'vel_mps')
                        pairs = [[targets.range_m].' [targets.vel_mps].'];
                    else
                        pairs = [[targets.range_m].' [targets.v_radial_mps].'];
                    end
                else
                    pairs = targets;
                end
            end
            if isnumeric(pairs) && numel(pairs) == 2, pairs = reshape(pairs,1,2); end
        else
            rvRows = readtable(motionPath,'VariableNamingRule','preserve','Encoding','UTF-8');
            assert(all(ismember(["frame_id","range_m","vel_mps"],string(rvRows.Properties.VariableNames))), ...
                'hil:MotionColumns','RV CSV 需含 frame_id、range_m 和 vel_mps。');
            frameIds = unique(rvRows.frame_id,'stable');
            validateattributes(frameIds,{'numeric'},{'vector','nonempty','integer','nonnegative','finite'});
            frameId = frameIds(end);
            if isnumeric(motionFrameIndex)
                if any(frameIds == motionFrameIndex)
                    frameId = double(motionFrameIndex);
                else
                    assert(motionFrameIndex <= numel(frameIds),'hil:MotionFrame', ...
                        'RV CSV 中找不到帧 %d。',motionFrameIndex);
                    frameId = frameIds(motionFrameIndex);
                end
            end
            rvSelected = rvRows(rvRows.frame_id == frameId,:);
            if ismember('target_index',rvSelected.Properties.VariableNames)
                slot = rvSelected.target_index;
            elseif ismember('target_idx',rvSelected.Properties.VariableNames)
                slot = rvSelected.target_idx;
            else
                error('hil:MotionColumns','RV CSV 缺少 target_index 或 target_idx。');
            end
            validateattributes(slot,{'numeric'},{'vector','integer','nonnegative','finite'});
            assert(numel(unique(slot)) == numel(slot),'hil:MotionSlot','RV 帧 %d 有重复目标序号。',frameId);
            [~,slotOrder] = sort(slot);
            pairs = [rvSelected.range_m(slotOrder) rvSelected.vel_mps(slotOrder)];
        end
        validateattributes(frameId,{'numeric'},{'scalar','integer','nonnegative','finite'});
        validateattributes(pairs,{'numeric'},{'nonempty','real','finite','size',[NaN 2]});
        assert(all(pairs(:,1) > 0),'hil:MotionRange','帧 %d 中存在非正距离。',frameId);
        assert(size(pairs,1) >= scene.nTargets,'hil:MotionCount', ...
            '帧 %d 只有 %d 个目标，场景需要 %d 个。',frameId,size(pairs,1),scene.nTargets);
        if isnumeric(motionFrameIndex) && ~isequal(frameId,motionFrameIndex)
            fprintf('未匹配帧号 %d，按第 %d 帧选中帧号 %d。\n',motionFrameIndex,motionFrameIndex,frameId);
        end
        if size(pairs,1) > scene.nTargets
            warning('hil:MotionCount','%s 帧 %d 有 %d 个目标，按槽序取前 %d 个。', ...
                motionKind,frameId,size(pairs,1),scene.nTargets);
        end
        loadedMotion = struct('source',motionKind,'frameId',frameId,'hrrpFrameId',hrrpFrameId, ...
            'rangeM',pairs(1:scene.nTargets,1),'velocityMps',pairs(1:scene.nTargets,2), ...
            'targetsCount',scene.nTargets);
        fprintf('读取运动参数 %s\n',motionPath);
        break
    catch motionError
        if string(motionSource) ~= "auto", rethrow(motionError); end
        warning('hil:MotionFallback','%s 不可用，继续按优先级查找。%s',motionPath,motionError.message);
    end
end
fprintf('运动来源 %s，帧号 %g，下发 HRRP 帧号 %g（NaN 表示无记录）。\n', ...
    loadedMotion.source,loadedMotion.frameId,loadedMotion.hrrpFrameId);
disp(table((1:loadedMotion.targetsCount).',loadedMotion.rangeM,loadedMotion.velocityMps, ...
    'VariableNames',{'Target','RangeM','VelocityMps'}));

%% 3. ISAR 可调参数、成像与评估（改参后可反复只跑第 3、4 节）
if ~exist('useMeasuredMotion','var'),  useMeasuredMotion = true; end % false 切回场景真值并停用距离微调
if ~exist('motionRangeOffsetM','var'), motionRangeOffsetM = 0; end % 仅叠加在实测距离上 (m)
if ~exist('rcmcRadiusBins','var'),     rcmcRadiusBins = []; end % 显式值 > 会话半径 > A 250 / B 80
% auto 沿用场景默认值。可选 VARIANCE_UNIT（特显点）、MODEL_CV（匀速）、MODEL_CA（匀加速）、NONE。
if ~exist('phaseCompMode','var'),      phaseCompMode = 'auto'; end
if ~exist('phaseMinPowerDb','var'),    phaseMinPowerDb = []; end % 特显点相对功率下限，[] 沿用场景
if ~exist('cropWindowMode','var'),     cropWindowMode = ''; end % FIXED_FIRST_PULSE / MOVING_VELOCITY
% 本振可选 FIXED_FIRST_PULSE / MOVING_QUANTIZED_400MHZ / MOVING_VELOCITY（后端名 MOVING_CONTINUOUS）。
if ~exist('loTrackingMode','var'),     loTrackingMode = ''; end
if ~exist('useTimeOrigin','var'),      useTimeOrigin = true; end
if ~exist('segmentOffsetSec','var'),   segmentOffsetSec = 0; end % 相对 ISAR 名义起点的微调 (s)，正值后移
% 一基目标编号可用标量 1、向量 1:10 或 [1 3 5]，'all' 表示全部目标 1:nTargets。
if ~exist('plotTargetIndex','var'),     plotTargetIndex = 1; end
% 距离半宽 (m)：[] 时单目标显示全轴，多目标按各自主峰 ±3 m 放大。Inf 显示全轴，正数指定半宽。
if ~exist('plotRangeHalfWidthM','var'), plotRangeHalfWidthM = []; end

validateattributes(useMeasuredMotion,{'logical','numeric'},{'scalar','binary'});
validateattributes(motionRangeOffsetM,{'numeric'},{'scalar','real','finite'});
validateattributes(useTimeOrigin,{'logical','numeric'},{'scalar','binary'});
validateattributes(segmentOffsetSec,{'numeric'},{'scalar','real','finite'});
mustBeTextScalar(phaseCompMode);
mustBeMember(upper(string(phaseCompMode)),["AUTO","VARIANCE_UNIT","MODEL_CV","MODEL_CA","NONE"]);
mustBeTextScalar(cropWindowMode);
mustBeTextScalar(loTrackingMode);

% 从第 2 节的场景重新解析，清空覆盖值即可恢复自动选择，不沿用上次的后处理缓存。
isarScene = isarFrameScene;
isarPostCfg = isarScene.cfgISAR.postprocess;
if benchMode == "A"
    isarPostCfg.rcmcSearchRadiusBins = 250;
    isarPostCfg.cropWindowMode = "FIXED_FIRST_PULSE";
    isarPostCfg.loTrackingMode = "MOVING_QUANTIZED_400MHZ";
else
    isarPostCfg.rcmcSearchRadiusBins = 80;
    isarPostCfg.cropWindowMode = "MOVING_VELOCITY";
    isarPostCfg.loTrackingMode = "MOVING_VELOCITY";
end
if ~isempty(sessionRadius), isarPostCfg.rcmcSearchRadiusBins = sessionRadius; end
if ~isempty(rcmcRadiusBins), isarPostCfg.rcmcSearchRadiusBins = rcmcRadiusBins; end
validateattributes(isarPostCfg.rcmcSearchRadiusBins,{'numeric'}, ...
    {'scalar','integer','nonnegative','<=',isarPostCfg.hrrfBins});
isarPostCfg.rcmcSearchRadiusBins = double(isarPostCfg.rcmcSearchRadiusBins);
if string(cropWindowMode) ~= "", isarPostCfg.cropWindowMode = upper(string(cropWindowMode)); end
if string(loTrackingMode) ~= "", isarPostCfg.loTrackingMode = upper(string(loTrackingMode)); end
if isarPostCfg.loTrackingMode == "MOVING_VELOCITY", isarPostCfg.loTrackingMode = "MOVING_CONTINUOUS"; end
if ~strcmpi(phaseCompMode,'auto'), isarPostCfg.phaseCompensationMode = upper(string(phaseCompMode)); end
if ~isempty(phaseMinPowerDb), isarPostCfg.phaseMinPowerDb = phaseMinPowerDb; end
if isarPostCfg.phaseCompensationMode == "MODEL_CA"
    % 中继只提供距速，沿用 bench_uxr_capture 的 ISAR 历元场景加速度。
    isarScene.cfgISAR.priorAccelerationMps2 = isarScene.truth.a_radial;
end
isarScene.cfgISAR.postprocess = isarPostCfg;
isarScene.isarSettings = isarpath_settings(isarScene.cfgISAR);

priorMotion = [];
isarPriorSource = "truth";
isarAppliedOffsetM = 0;
if useMeasuredMotion && loadedMotion.source ~= "truth"
    isarPriorSource = loadedMotion.source;
    isarAppliedOffsetM = double(motionRangeOffsetM);
    priorMotion = struct('rangeM',loadedMotion.rangeM + isarAppliedOffsetM,'velocityMps',loadedMotion.velocityMps);
    validateattributes(priorMotion.rangeM,{'numeric'},{'finite','positive'});
end

% 复合帧和带触发时标的短采集都用 1.2 ms。预处理会扣除首点时刻，不能再减一次示波器位置。
% 已裁成 32/32.1 ms 的零时标记录（或关闭时标时）从记录首点算起，物理成像历元保持不变。
isarStartSec = isarEpochSec;
isarShortRecord = isarCount/isarFsHz < isarPlan.isarDurationSec + isarEpochSec/2;
if isarShortRecord && (~useTimeOrigin || dsoCapture.timeOriginSec == 0)
    isarStartSec = 0;
end
isarOpts = struct('useTimeOrigin',useTimeOrigin,'segmentOffsetSec',isarStartSec + double(segmentOffsetSec));
isarRes = hil_process_isar_capture(dsoCapture,isarScene,priorMotion,hilCfg,isarOpts);
isarPrep = isarRes.hilPreprocess;
isarWindowSec = isarPrep.segmentOffsetSec + isarPrep.hardwareDelaySec + [0 isarPrep.Na*isarPrep.Ta];
fprintf('ISAR 窗 [%.9g, %.9g) ms，补零 %d 点，成像有效 %d/%d，先验 %s，距离微调 %+.6g m。\n', ...
    isarWindowSec*1e3,isarPrep.paddedSamples,nnz(isarRes.post.valid),isarScene.nTargets, ...
    isarPriorSource,isarAppliedOffsetM);
fprintf('RCMC ±%d bin，相位 %s，截窗 %s，本振 %s。\n',isarPostCfg.rcmcSearchRadiusBins, ...
    isarPostCfg.phaseCompensationMode,isarPostCfg.cropWindowMode,isarPostCfg.loTrackingMode);
[isarAssessDetail,isarMetricsTable] = assess_isar_image(isarRes,struct('printSummary',true));

% 与 bench_uxr_capture 的 assess_segments 同口径。使用实际采样率下的实电压，排除直流和负频率。
priIndex = (1:isarPrep.Na).';
priWidth = round(isarFsHz*isarPrep.Ta);
priFirst = round((isarWindowSec(1)+(priIndex-1)*isarPrep.Ta-isarPrep.timeOriginSec)*isarFsHz)+1;
priLast = min(priFirst+priWidth-1,isarCount);
priFirst = max(1,priFirst);
priSamples = max(0,priLast-priFirst+1);
priSnrDb = nan(isarPrep.Na,1);
priPeakHz = nan(isarPrep.Na,1);
for pulseIdx = 1:isarPrep.Na
    nSamples = priSamples(pulseIdx);
    if priWidth-nSamples > 64 || nSamples < 0.99*priWidth, continue; end
    pulseV = double(dsoCapture.voltageV(priFirst(pulseIdx):priLast(pulseIdx)));
    pulsePower = abs(fft(pulseV-mean(pulseV))).^2;
    pulsePower = pulsePower(2:floor(nSamples/2)+1);
    [peakPower,peakBin] = max(pulsePower);
    if peakPower > 0
        floorPower = max(median(pulsePower)/log(2),eps(peakPower));
        priSnrDb(pulseIdx) = 10*log10(peakPower/floorPower);
        priPeakHz(pulseIdx) = peakBin*isarFsHz/nSamples;
    end
end
validPulseCount = nnz(priSnrDb >= 25);
isarPriTable = table(priIndex,priSamples,priPeakHz,priSnrDb,priSnrDb >= 25, ...
    'VariableNames',{'PRI','Samples','PeakHz','SnrDb','Valid'});
fprintf('CH%d 拍频有效脉冲 %d/%d（谱峰 SNR ≥ 25 dB），最低 SNR %.2f dB。\n', ...
    isarChannel,validPulseCount,isarPrep.Na,min(priSnrDb,[],'omitnan'));
disp(isarPriTable);

% 保留加载值和实际送入成像的先验。真值按 ISAR 历元求值，切换后仍能追溯原测量。
nTargets = isarScene.nTargets;
isarMotionTable = table((1:nTargets).',repmat(loadedMotion.source,nTargets,1), ...
    repmat(loadedMotion.frameId,nTargets,1),repmat(loadedMotion.hrrpFrameId,nTargets,1), ...
    loadedMotion.rangeM,loadedMotion.velocityMps,repmat(isarPriorSource,nTargets,1), ...
    repmat(isarAppliedOffsetM,nTargets,1),isarRes.scene.priorRangeM,isarRes.scene.priorVelocityMps, ...
    'VariableNames',{'Target','LoadedSource','FrameId','HrrpFrameId','LoadedRangeM','LoadedVelocityMps', ...
    'Source','RangeOffsetM','RangeM','VelocityMps'});
disp(isarMotionTable);

%% 4. 拍频、HRRP 与二维 ISAR 可视化，按需防覆盖导出
mustBeTextScalar(figVisible);
mustBeMember(lower(string(figVisible)),["on","off"]);
validateattributes(enableSaveOutputs,{'logical','numeric'},{'scalar','binary'});
if isStringScalar(plotTargetIndex) || (ischar(plotTargetIndex) && isrow(plotTargetIndex))
    assert(strcmpi(plotTargetIndex,'all'),'hil:PlotTargetIndex','plotTargetIndex 的文本值仅支持 ''all''。');
    plotTargets = 1:nTargets;
else
    assert(isnumeric(plotTargetIndex) && isreal(plotTargetIndex) && isvector(plotTargetIndex) && ...
        ~isempty(plotTargetIndex) && all(plotTargetIndex >= 1 & plotTargetIndex <= nTargets & ...
        plotTargetIndex == fix(plotTargetIndex)),'hil:PlotTargetIndex', ...
        'plotTargetIndex 须为 1 至 %d 的整数标量、非空整数向量或 ''all''。',nTargets);
    plotTargets = unique(double(plotTargetIndex(:)).','stable');
end
assert(isnumeric(plotRangeHalfWidthM) && (isempty(plotRangeHalfWidthM) || ...
    (isscalar(plotRangeHalfWidthM) && isreal(plotRangeHalfWidthM) && plotRangeHalfWidthM > 0)), ...
    'hil:PlotRangeHalfWidthM','plotRangeHalfWidthM 须为 [] 或正实标量（含 Inf）。');

% 拍频与 SNR 由所有目标共享，HRRP 始终取所选的首个目标。
isarTarget = plotTargets(1);
isarRangeM = isarRes.post.rangeAxisM{isarTarget};
isarHrrp = abs(isarRes.post.hrrfAligned{isarTarget});
isarHrrpDb = 20*log10(max(isarHrrp/max(max(isarHrrp,[],'all'),realmin),1e-4));
isarVisible = lower(string(figVisible));

figIsarRawHrrp = figure('Name','UXR 拍频与距离像','NumberTitle','off','Color','w', ...
    'Visible',isarVisible,'WindowStyle','normal','Position',[45 45 1130 860]);
rawLayout = tiledlayout(figIsarRawHrrp,3,1,'TileSpacing','compact','Padding','compact');
title(rawLayout,sprintf('CH%d   |   %.6g MSa/s   |   %d 点   |   ISAR 窗 %.6f 至 %.6f ms', ...
    isarChannel,isarFsHz/1e6,isarCount,isarWindowSec*1e3));
axIsarTime = nexttile(rawLayout);
% 分块保留极值，避免等间距抽点恰好落在拍频的相同相位。最后一块单独处理。
blockWidth = ceil(isarCount/6000);
blockCount = floor(isarCount/blockWidth);
blocks = reshape(dsoCapture.voltageV(1:blockWidth*blockCount),blockWidth,blockCount);
blockMin = min(blocks,[],1);
blockMax = max(blocks,[],1);
if blockWidth*blockCount < isarCount
    tailV = dsoCapture.voltageV(blockWidth*blockCount+1:end);
    blockMin(end+1) = min(tailV);
    blockMax(end+1) = max(tailV);
end
clear blocks
blockMs = (isarPrep.timeOriginSec+(0:numel(blockMin)-1)*blockWidth/isarFsHz)*1e3;
plot(axIsarTime,repelem(blockMs,2),reshape([blockMin;blockMax],1,[]),'Color',[0.08 0.38 0.62]);
xline(axIsarTime,isarWindowSec*1e3,'--r','LineWidth',1.4);
xlim(axIsarTime,(isarPrep.timeOriginSec+[0 isarCount/isarFsHz])*1e3);
grid(axIsarTime,'on');
if isarOpts.useTimeOrigin
    xlabel(axIsarTime,'相对触发时间 (ms)');
else
    xlabel(axIsarTime,'相对首点时间 (ms)');
end
ylabel(axIsarTime,'拍频电压 (V)');

axIsarSnr = nexttile(rawLayout);
plot(axIsarSnr,priIndex,priSnrDb,'o-','LineWidth',1.2,'MarkerSize',4);
yline(axIsarSnr,25,'--r','25 dB');
grid(axIsarSnr,'on');
xlim(axIsarSnr,[1 isarPrep.Na]);
xlabel(axIsarSnr,'脉冲号');
ylabel(axIsarSnr,'谱峰 SNR (dB)');
title(axIsarSnr,sprintf('有效脉冲 %d/%d   |   缺测 %d',validPulseCount,isarPrep.Na,nnz(isnan(priSnrDb))));

axIsarHrrp = nexttile(rawLayout);
imagesc(axIsarHrrp,isarRangeM,priIndex,isarHrrpDb,[-50 0]);
axis(axIsarHrrp,'xy');
colormap(axIsarHrrp,turbo(256));
hrrpBar = colorbar(axIsarHrrp);
hrrpBar.Label.String = '相对幅度 (dB)';
xlabel(axIsarHrrp,'距离偏移 (m)');
ylabel(axIsarHrrp,'脉冲号');
title(axIsarHrrp,sprintf('目标 %d   |   RCMC 对齐后 HRRP   |   先验 %.3f m，%.3f m/s', ...
    isarTarget,isarMotionTable.RangeM(isarTarget),isarMotionTable.VelocityMps(isarTarget)));

isarQuality = isarAssessDetail(plotTargets);
isarHalfWidthM = double(plotRangeHalfWidthM);
if isscalar(plotTargets)
    nRows = 2;
    nCols = 2;
    imagePosition = [80 80 1240 790];
    targetLabel = sprintf('%d/%d',isarTarget,nTargets);
else
    nCols = min(numel(plotTargets),5);
    nRows = ceil(numel(plotTargets)/nCols);
    imagePosition = [60 60 min(1600,320*nCols+120) min(900,360*nRows+120)];
    targetLabel = strjoin("T"+plotTargets,', ');
    if isempty(isarHalfWidthM), isarHalfWidthM = 3; end
end
figIsarImage = figure('Name','ISAR 成像与聚焦评估','NumberTitle','off','Color','w', ...
    'Visible',isarVisible,'WindowStyle','normal','Position',imagePosition);
imageLayout = tiledlayout(figIsarImage,nRows,nCols,'TileSpacing','compact','Padding','compact');
phaseLabel = strjoin(unique(isarRes.post.phaseReferenceMode(plotTargets),'stable'),'/');
title(imageLayout,sprintf('目标 %s   |   模式 %s   |   %s   |   距离微调 %+.3f m   |   相位 %s', ...
    targetLabel,benchMode,isarPriorSource,isarAppliedOffsetM,phaseLabel),'Interpreter','none');

if isscalar(plotTargets)
    isarCrossM = isarRes.post.crossAxisM{isarTarget};
    isarImageDb = 20*log10(max(abs(isarRes.post.image{isarTarget}),1e-4));
    axIsarImage = nexttile(imageLayout);
    imagesc(axIsarImage,isarRangeM,isarCrossM,isarImageDb,[-45 0]);
    axis(axIsarImage,'xy');
    colormap(axIsarImage,turbo(256));
    imageBar = colorbar(axIsarImage);
    imageBar.Label.String = '相对幅度 (dB)';
    xlabel(axIsarImage,'距离偏移 (m)');
    ylabel(axIsarImage,'方位 (m)');
    title(axIsarImage,sprintf('熵 %.3f   |   2D PSLR %.2f dB   |   3 dB 能量比 %.3f', ...
        isarQuality.entropy,isarQuality.pslr2dDb,isarQuality.energyRatio3dB));

    axIsarCut = nexttile(imageLayout);
    if isarQuality.valid
        plot(axIsarCut,isarRangeM-isarQuality.peakRange,isarImageDb(isarQuality.peakRow,:), ...
            isarCrossM-isarQuality.peakCrossRange,isarImageDb(:,isarQuality.peakColumn),'LineWidth',1.1);
        yline(axIsarCut,-3,':k','-3 dB','HandleVisibility','off');
        ylim(axIsarCut,[-65 2]);
        legend(axIsarCut,{'距离向','方位向'},'Location','best');
        grid(axIsarCut,'on');
        xlabel(axIsarCut,'相对主峰偏移 (m)');
        ylabel(axIsarCut,'相对幅度 (dB)');
    else
        text(axIsarCut,0.5,0.5,'无有效图像峰值','HorizontalAlignment','center');
    end
    title(axIsarCut,'过二维主峰的剖面');

    axIsarCompare = nexttile(imageLayout);
    yyaxis(axIsarCompare,'left');
    bar(axIsarCompare,isarMetricsTable.Target,isarMetricsTable.ImagePslr2dDb,0.6);
    ylabel(axIsarCompare,'2D PSLR (dB)');
    yyaxis(axIsarCompare,'right');
    plot(axIsarCompare,isarMetricsTable.Target,isarMetricsTable.ImageEntropy,'o-','LineWidth',1.5);
    ylabel(axIsarCompare,'图像熵');
    xlim(axIsarCompare,[0.5 nTargets+0.5]);
    xticks(axIsarCompare,1:nTargets);
    grid(axIsarCompare,'on');
    xlabel(axIsarCompare,'目标编号');
    title(axIsarCompare,'各目标聚焦质量');

    axIsarRcmc = nexttile(imageLayout);
    yyaxis(axIsarRcmc,'left');
    plot(axIsarRcmc,priIndex,isarRes.post.rangeMigrationBins(isarTarget,:),'o-','MarkerSize',4);
    ylabel(axIsarRcmc,'RCMC 移位 (bin)');
    yyaxis(axIsarRcmc,'right');
    % 相关得分矩阵每行覆盖全部候选移位。取行峰值并按本脉冲和参考脉冲的包络范数归一化。
    isarScores = isarRes.post.rcmcCorrelationScore{isarTarget};
    profileNorm = vecnorm(isarRes.post.hrrfModelCrop{isarTarget},2,2);
    corrScale = profileNorm*profileNorm(1);
    corrScale(corrScale == 0) = NaN;
    isarCorrelation = max(isarScores,[],2)./corrScale;
    plot(axIsarRcmc,priIndex,isarCorrelation,'.-','MarkerSize',12);
    ylabel(axIsarRcmc,'归一化相关峰值');
    ylim(axIsarRcmc,[0 1.05]);
    xlim(axIsarRcmc,[1 isarPrep.Na]);
    grid(axIsarRcmc,'on');
    xlabel(axIsarRcmc,'脉冲号');
    title(axIsarRcmc,sprintf('目标 %d   |   参考脉冲 1   |   搜索半径 %d bin', ...
        isarTarget,isarRes.sharedParameters.rcmcSearchRadiusBins));
else
    axIsarImage = gobjects(1,numel(plotTargets));
    tileTitles = strings(size(plotTargets));
    for plotIdx = 1:numel(plotTargets)
        axIsarImage(plotIdx) = nexttile(imageLayout);
        tileQuality = isarQuality(plotIdx);
        if tileQuality.valid
            tileTitles(plotIdx) = sprintf('T%d | 熵 %.2f | PSLR %.1f dB', ...
                plotTargets(plotIdx),tileQuality.entropy,tileQuality.pslr2dDb);
        else
            tileTitles(plotIdx) = sprintf('T%d | 无效',plotTargets(plotIdx));
        end
    end
    % 成像已在方位维做过 fftshift，直接按各目标的物理坐标绘制。
    plotting.draw_isar_img(isarRes.post.image(plotTargets),isarRes.post.rangeAxisM(plotTargets), ...
        isarRes.post.crossAxisM(plotTargets),'Axes',axIsarImage,'ApplyFftshiftDim1',false, ...
        'CLimDb',[-45 0],'Colormap',turbo(256),'Titles',tileTitles,'ShowColorbar',false, ...
        'XLabel','距离偏移 (m)','YLabel','方位 (m)');
    imageBar = colorbar(axIsarImage(end));
    imageBar.Layout.Tile = 'east';
    imageBar.Label.String = '相对幅度 (dB)';
end

% 只缩放二维像。单目标全轴沿用 imagesc 的默认边界，网格中无效目标保留完整距离轴。
for plotIdx = 1:numel(plotTargets)
    tileRangeM = isarRes.post.rangeAxisM{plotTargets(plotIdx)};
    if isarQuality(plotIdx).valid && ~isempty(isarHalfWidthM) && isfinite(isarHalfWidthM)
        peakRangeM = isarQuality(plotIdx).peakRange;
        tileHalfWidthM = max(isarHalfWidthM,eps(peakRangeM)); % 避免极小半宽舍入后两端重合
        xlim(axIsarImage(plotIdx),[max(tileRangeM(1),peakRangeM-tileHalfWidthM) ...
            min(tileRangeM(end),peakRangeM+tileHalfWidthM)]);
    elseif ~isscalar(plotTargets)
        xlim(axIsarImage(plotIdx),[tileRangeM(1) tileRangeM(end)]);
    end
end

% 任一产物已存在时，四份结果一起放到新的时间戳子目录。原始 MAT 只在第 2 节保存。
inspectSaveDir = inspectFrameDir;
if enableSaveOutputs
    isarFiles = ["isar_raw_hrrp.png","isar_image_eval.png","isar_metrics.csv","isar_motion_prior.csv"];
    if any(isfile(fullfile(inspectFrameDir,isarFiles)))
        inspectSaveDir = fullfile(inspectFrameDir,string(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
        assert(~isfolder(inspectSaveDir),'hil:OutputExists','拒绝覆盖历史目录 %s。',inspectSaveDir);
    end
    saveOpts = struct('enable',true,'dir',inspectSaveDir,'dpi',150);
    % 拍频来自同一路总场，各目标共享同一组 32 个 PRI 的 SNR。
    isarExportTable = isarMetricsTable;
    isarExportTable.ValidPulseCount = repmat(validPulseCount,nTargets,1);
    isarExportTable.PriSnrDb = repmat(priSnrDb.',nTargets,1);
    save_output_artifact(figIsarRawHrrp,"figure",saveOpts,'isar_raw_hrrp');
    save_output_artifact(figIsarImage,"figure",saveOpts,'isar_image_eval');
    save_output_artifact(isarExportTable,"table",saveOpts,'isar_metrics');
    save_output_artifact(isarMotionTable,"table",saveOpts,'isar_motion_prior');
    fprintf('已导出两张 PNG 和两份 CSV 到 %s。\n',inspectSaveDir);
end
% 隐藏图窗仍保留句柄，检查后可执行 close([figIsarRawHrrp figIsarImage])。
