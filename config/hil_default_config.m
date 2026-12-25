function hilCfg = hil_default_config(overrides)
%HIL_DEFAULT_CONFIG 返回带采样时钟、分块和仪器参数的 HIL 配置。
%
% 功能说明：
%   建立独立的 HIL 默认值，递归合并局部覆盖，并检查采样和分块约束。
%   仪器字段只保存连接参数。构造配置时无需连接设备。
%
% 输入参数：
%   overrides - 可选 1×1 struct，任意层的局部覆盖，默认 []。
%               awg.visaAddress 默认 ""，按 IP 使用 Raw Socket（端口 5025）。
%               awg.binblockChunkSamples 默认 8 MSa（8,388,608 点），
%               双标记 int16 每个满块的载荷为 16 MiB。
%               dso.singleChannelOnly 默认 false，接受逻辑标量或数值 0、1。
%
% 输出参数：
%   hilCfg - 1×1 struct，含 simCfg、tx、awg、dso 和 rx。频率单位 Hz，
%            时间单位 s，电压单位 V，块大小单位为对应采样域的点数。

hilCfg.simCfg = rv_isar_default_config();
hilCfg.simCfg.switches.runMode = "both";
hilCfg.simCfg.targets.R0 = [10050; 20050];          % 初始斜距 (m)
hilCfg.simCfg.targets.v_Mach = [0.05; 0.08];        % 速度 17、27.2 m/s
hilCfg.simCfg.targets.a_g = [0.1; 0.1];             % 加速度 1 m/s²
hilCfg.simCfg.scatterer.modelTypes = @scatterermodel.configs.cfg_ideal_point;
hilCfg.simCfg.isar.bodyRotationMode = "constantBodyRate";
hilCfg.simCfg.isar.omegaBody_B = [0, 0, pi/2];       % 绕机体系 +Z 轴，0.25 Hz
hilCfg.tx = struct('waveformType', "isar_rf", 'fsAwgHz', 64e9, ...
    'fsBasebandHz', 200e6, 'chunkSamples', 16384000, ...
    'normalizationMode', "exactScan", 'peakHeadroom', 1.05, ...
    'resampleHalfFilterLen', 10, 'resamplePadSamplesIn', 16, ...
    'rfInterpSampleRateHz', 1e6, 'saveToDisk', false, ...
    'frameEpochsSec', 0, 'rvIsarGapSec', 0, 'interFrameGapSec', 0);
hilCfg.awg = struct('ipAddress', "169.254.213.173", 'visaAddress', "", ...
    'timeoutSec', 120, 'binblockChunkSamples', 8 * 1024 * 1024, ...
    'markerMode', "ch3_ch4", 'ch3MarkerType', "frame_sync", ...
    'ch4MarkerType', "pri_sync", 'markerPulseWidthSec', 1e-6, ...
    'amplitudeVpp', [0.5 0.5 0.5], 'offsetV', [0 0 0], 'useMock', false);
hilCfg.dso = struct('ipAddress', "169.254.0.10", 'visaAddress', "", ...
    'interface', "inst0", 'channel', 1, 'singleChannelOnly', false, 'sampleRateHz', 1e9, ...
    'captureDurationSec', [], 'timebasePositionSec', [], 'triggerSource', "EXT", ...
    'triggerLevelV', 0.2, 'triggerSlope', "POS", 'readChunkSamples', 4e6, ...
    'timeoutSec', 60, 'useMock', false, 'waveformFormat', "WORD");
hilCfg.rx = struct('loMode', "multi_lo", 'sharedLoStartSec', [], ...
    'sharedBeatOffsetHz', [], 'hardwareDelaySec', 0, 'removeDc', true, ...
    'analyticMethod', "hilbert", 'compositeSliceMode', "auto", ...
    'frameIndex', 1, 'useRvPriorForIsar', true);

if nargin >= 1 && ~isempty(overrides)
    validateattributes(overrides, {'struct'}, {'scalar'}, mfilename, 'overrides');
    hilCfg = merge_fields(hilCfg, overrides);
end
tx = hilCfg.tx;
mustBeTextScalar(tx.waveformType);
mustBeTextScalar(tx.normalizationMode);
mustBeMember(tx.waveformType, ["isar_rf","rv_rf","isar_if_200m","rv_bb_200m","composite_rf","composite_200m"]);
validateattributes(tx.frameEpochsSec, {'numeric'}, {'real','finite','vector','nonempty'});
if ~issorted(tx.frameEpochsSec(:))
    error('hil:FrameEpochOrder', 'frameEpochsSec 必须非递减。');
end
hilCfg.tx.frameEpochsSec = double(tx.frameEpochsSec(:));
validateattributes(tx.rvIsarGapSec, {'numeric'}, {'scalar','real','finite','nonnegative'});
validateattributes(tx.interFrameGapSec, {'numeric'}, {'scalar','real','finite','nonnegative'});
hilCfg.tx.rvIsarGapSec = double(tx.rvIsarGapSec);
hilCfg.tx.interFrameGapSec = double(tx.interFrameGapSec);
mustBeMember(tx.normalizationMode, ["exactScan","marginEstimate"]);
if ~isequal(tx.fsAwgHz, 64e9) || ~isequal(tx.fsBasebandHz, 200e6)
    error('hil:SampleRates', '要求 64 GSa/s 和 200 MSa/s 两个固定时钟，倍率为 320。');
end
validateattributes(tx.chunkSamples, {'double'}, {'scalar','integer','positive','finite'});
if mod(tx.chunkSamples, 256) ~= 0 || (endsWith(tx.waveformType, "_200m") && ...
        mod(tx.chunkSamples, tx.fsAwgHz / tx.fsBasebandHz) ~= 0)
    error('hil:ChunkAlignment', '块长须对齐 256 点，重采样模式还须对齐 320 点。');
end
validateattributes(tx.peakHeadroom, {'double'}, {'scalar','real','finite','>=',1});
validateattributes(tx.resampleHalfFilterLen, {'double'}, {'scalar','integer','nonnegative','finite'});
validateattributes(tx.resamplePadSamplesIn, {'double'}, ...
    {'scalar','integer','finite','>',tx.resampleHalfFilterLen});
validateattributes(tx.rfInterpSampleRateHz, {'double'}, {'scalar','real','positive','finite'});

awg = hilCfg.awg;
mustBeTextScalar(awg.markerMode);
mustBeTextScalar(awg.ch3MarkerType);
mustBeTextScalar(awg.ch4MarkerType);
mustBeMember(awg.markerMode, ["none","ch3","ch3_ch4"]);
markerTypes = ["frame_sync","isar_frame_sync","isar_pri_sync","pri_sync"];
mustBeMember(awg.ch3MarkerType, markerTypes);
mustBeMember(awg.ch4MarkerType, markerTypes);
validateattributes(awg.markerPulseWidthSec, {'double'}, {'scalar','real','finite','nonnegative'});
validateattributes(awg.amplitudeVpp, {'double'}, {'vector','numel',3,'real','finite','positive'});
validateattributes(awg.offsetV, {'double'}, {'vector','numel',3,'real','finite'});
mustBeMember(hilCfg.dso.interface, ["inst0","hislip0"]);
validateattributes(hilCfg.dso.singleChannelOnly, {'logical','numeric'}, {'scalar','binary'});
hilCfg.dso.singleChannelOnly = logical(hilCfg.dso.singleChannelOnly);
mustBeMember(hilCfg.dso.sampleRateHz, [200e6 1e9 40e9 50e9 64e9 80e9 128e9 160e9]);
if ~isempty(hilCfg.dso.timebasePositionSec)
    validateattributes(hilCfg.dso.timebasePositionSec,{'numeric'},{'scalar','real','finite'});
end
mustBeTextScalar(hilCfg.dso.waveformFormat);
hilCfg.dso.waveformFormat = upper(string(hilCfg.dso.waveformFormat));
mustBeMember(hilCfg.dso.waveformFormat, ["WORD","BYTE"]);
mustBeMember(hilCfg.dso.triggerSource, ["AUX","CHAN2","EXT","IMMEDIATE"]);
mustBeMember(hilCfg.rx.loMode, ["multi_lo","shared_lo"]);
mustBeTextScalar(hilCfg.rx.compositeSliceMode);
mustBeMember(hilCfg.rx.compositeSliceMode, ["auto","both","rv_only","isar_only"]);
validateattributes(hilCfg.rx.frameIndex, {'numeric'}, {'scalar','real','finite','positive','integer'});
validateattributes(hilCfg.rx.useRvPriorForIsar, {'logical'}, {'scalar'});
end

function base = merge_fields(base, overrides)
names = fieldnames(overrides);
for k = 1:numel(names)
    name = names{k};
    value = overrides.(name);
    if isstruct(value) && isscalar(value) && isfield(base, name) && ...
            isstruct(base.(name)) && isscalar(base.(name))
        base.(name) = merge_fields(base.(name), value);
    else
        base.(name) = value;
    end
end
end
