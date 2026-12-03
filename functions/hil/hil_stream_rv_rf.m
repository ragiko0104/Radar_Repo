function stream = hil_stream_rv_rf(scene, hilCfg, options)
%HIL_STREAM_RV_RF 构造六段 LFM 测距测速回波的内存射频流。
%
% 功能说明：
%   沿用 RV 参考链的六段频偏、载频、时延及逐段雷达波长。目标状态按
%   wf.slowTimeSec 加脉内快时间求值，各记录按 Ta 排列在 AWG 时间轴上。
%
% 输入参数：
%   scene   - 1×1 struct，rv_isar_build_scene 返回的通用场景。
%   hilCfg  - 1×1 struct，hil_default_config 返回的 HIL 配置。
%   options - 可选 1×1 struct，targetAmplitude 为目标数×Na 或目标数×1
%             的相干幅度（无量纲），默认全 1。
%
% 输出参数：
%   stream - 1×1 struct，含 plan、wf、peakScale、numChunks 和 getChunk。
%            [x,offset,len] = stream.getChunk(k)，k 从 1 起，x 为 len×1
%            归一化实数 double，offset 为 64 GSa/s 域零基偏移（点）。

if nargin < 3 || isempty(options)
    options = struct();
end
validateattributes(options, {'struct'}, {'scalar'});
hilCfg.tx.waveformType = "rv_rf";
plan = hil_plan_waveforms(scene, hilCfg);
wf = rvpath_derive_waveform(scene.cfgRV);
% 两个入口共用同一分块合成器。此描述已含绝对射频和各段状态查询波长。
rf.plan = plan;
rf.targets = scene.targets;
rf.radarState = repmat(scene.radarState, 1, numel(wf.f0_v));
for j = 1:numel(wf.f0_v)
    rf.radarState(j).carrierFrequencyHz = wf.fc_v(j);
    rf.radarState(j).wavelengthM = scene.constants.c / wf.fc_v(j);
end
rf.f0Hz = wf.fc + wf.f0_v;
rf.f1Hz = wf.fc + wf.f1_v;
rf.deltaSec = wf.delta_tau;
rf.widthSec = wf.Tr;
rf.recordSec = wf.T;
rf.epochSec = wf.slowTimeSec;
rf.c = scene.constants.c;
rf.frozen = false;
stream = hil_stream_isar_rf(struct('lfmSequence', rf), hilCfg, options);
stream.wf = wf;
end
