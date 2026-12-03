function [H, alignedH, shifts, ref, ck, pk, audit] = md_ca_synthesize_frame(target, sensor, baseCfg, echoPrior, phasePrior, tPulses, frameOpts)
%MD_CA_SYNTHESIZE_FRAME 根据测量先验合成单帧距离像，按全场移位对齐各通道。
%
% 功能说明：
%   回波目标仅交给合成器。记录窗口取自 echoPrior，相位参考单独取自 phasePrior。
% 输入参数：
%   target, sensor - 各 1×1 struct，散射模型与雷达状态。
%   baseCfg        - 1×1 struct，scene.waveform，采样率 Hz、脉宽 s。
%   echoPrior, phasePrior - 各 1×1 struct，由 isar_cone_processing_prior 构造；
%                    关闭相位参考时 phasePrior 可传 []。
%   tPulses        - Na×1 double，本帧绝对脉冲时刻 (s)。
%   frameOpts      - 可选，1×1 struct，对齐、徙动与相位模式默认取自 isarpath_settings；
%                    computePhaseRef 默认 true。
% 输出参数：
%   H, alignedH    - Na×Nr×Nc complex double，原始与对齐后的距离像。
%   shifts         - Na×1 double，全场对齐移位 (bin)。
%   ref            - 1×1 struct，相位参考；未计算时为 []。
%   ck, pk, audit  - 各 1×1 struct，本帧波形、处理设置及合成审计。

if nargin < 7 || isempty(frameOpts), frameOpts = struct(); end
validateattributes(frameOpts, {'struct'}, {'scalar'});
validateattributes(tPulses, {'numeric'}, {'real','finite','vector','nonempty'});
validate_record_prior(echoPrior);
ck = baseCfg;
ck.T = ceil((echoPrior.loStartSec + ck.Tr + 16e-6) * ck.fs / 32000) * 32000 / ck.fs;
pk = isarpath_settings(ck);
for name = ["rangeAlignmentMode", "rangeMigrationMode", "phaseCompensationMode"]
    if isfield(frameOpts, name), pk.(name) = upper(string(frameOpts.(name))); end
end
phaseMode = pk.phaseCompensationMode;
assert(isscalar(phaseMode) && ismember(phaseMode, ["NONE","MODEL_CV","MODEL_CA","VARIANCE_UNIT"]), ...
    'MD_ZT:PhaseMode', '无效的相位补偿方案。');
assert(ismember(pk.rangeAlignmentMode, ["INTEGER","FRACTIONAL"]) && ...
    ismember(pk.rangeMigrationMode, ["NONE","FFT2048_SINGLE","XCORR","MODEL_XCORR"]), ...
    'MD_ZT:RangeMode', '无效的距离对齐或徙动方案。');
computePhaseRef = ~isfield(frameOpts, 'computePhaseRef') || frameOpts.computePhaseRef;
if computePhaseRef && phaseMode ~= "NONE", validate_record_prior(phasePrior); end
tPulses = tPulses(:);
[H, ~, audit] = isarpath_synthesize_profiles(target, sensor, ck, echoPrior, tPulses, pk);
[~, shifts] = isarpath_align_profiles(H(:, :, 1), pk);
alignedH = isarpath_align_profiles(H, pk, shifts);
ref = [];
if computePhaseRef && phaseMode ~= "NONE"
    ref = isarpath_prior_phase(ck, phasePrior, tPulses, pk, shifts, phaseMode);
end
end

function validate_record_prior(prior)
sources = ["record(measured)", "record(exact)"];
assert(isstruct(prior) && isscalar(prior) && isfield(prior, 'sources') && ...
    all(isfield(prior.sources, {'range','velocity','acceleration'})) && ...
    ismember(string(prior.sources.range), sources) && ...
    ismember(string(prior.sources.velocity), sources) && strcmp(prior.sources.acceleration, 'range-fit'), ...
    'MD_ZT:RecordPrior', '帧处理需要由测量记录生成的先验。');
end
