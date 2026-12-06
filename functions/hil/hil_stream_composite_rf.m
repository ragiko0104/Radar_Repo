function stream = hil_stream_composite_rf(scene, hilCfg, options)
%HIL_STREAM_COMPOSITE_RF 按帧串接同一运动场景的 RV 和 ISAR 实射频回波。
%
% 功能说明：
%   共用 ISAR 的微动目标和分块合成器。各帧在绝对历元查询目标，
%   按规划的连续播放偏移输出，整个序列采用同一个归一化因子。
%
% 输入参数：
%   scene   - 1×1 struct，rv_isar_build_scene 的场景。
%   hilCfg  - 1×1 struct，包含帧历元 (s) 和 AWG 时钟 (Hz)。
%   options - 可选 1×1 struct，先验、场景设置和逐脉冲幅度同 hil_stream_isar_rf。
%
% 输出参数：
%   stream - 1×1 struct，含 plan、peakScale、numChunks、getChunk、
%            rvWf、isarScene 及绝对帧历元列向量 frameEpochsSec (s)。

if nargin < 3 || isempty(options), options = struct(); end
validateattributes(options,{'struct'},{'scalar'});
hilCfg.tx.waveformType = "composite_rf";
hilCfg = hil_default_config(hilCfg);
[plan,source] = hil_plan_waveforms(scene,hilCfg);
isarStart = plan.rvDurationSec + hilCfg.tx.rvIsarGapSec;
input = source.atEpoch("isar",plan.frames.epochSec(1)+isarStart);
sceneOptions = options;
sceneOptions.sceneOnly = true;
reference = hil_stream_isar_rf(input,hilCfg,sceneOptions);
s = reference.isarScene;
s.cfg.bodyRotationMode = scene.cfgISAR.bodyRotationMode;
s.cfg.omegaBody_B = scene.cfgISAR.omegaBody_B;
s.targetsISAR = source.targets;
s.microMotion = source.motion;
rf = struct('plan',plan,'targets',source.targets,'radarState',s.radarState, ...
    'isarScene',s,'rvWf',source.rvWf,'c',scene.constants.c);
stream = hil_stream_isar_rf(struct('lfmSequence',rf),hilCfg,options);
stream.rvWf = source.rvWf;
stream.isarScene = s;
stream.frameEpochsSec = plan.frames.epochSec;
end
