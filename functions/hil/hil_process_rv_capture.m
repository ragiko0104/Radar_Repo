function rvRes = hil_process_rv_capture(captureOrPrep, scene, hilCfg, options)
%HIL_PROCESS_RV_CAPTURE 将单通道 UXR 实采送入六段 RV 测量链。
%
% 功能说明：
%   按 RV 时序获取解析基带，复用波形派生、脉压、CFAR 和距速解算算子。
%
% 输入参数：
%   captureOrPrep - 单帧采集结构 (V) 或 rv 链的预处理结果。
%   scene, hilCfg - 统一场景及 HIL 配置，均为标量结构。
%   options - 可选标量结构，useTimeOrigin 默认 false，cfarOverrides、
%             solveOptions 透传给后端，默认使用原门限并关闭解算打印。
%
% 输出参数：
%   rvRes - 与 rvpath_run 同构的标量结构。echoBaseband 为 Na×N 复电压 (V)，
%           echo.total 为按软件载频约定恢复的等效 RF 样本，hilPreprocess 为采集元数据及帧。

if nargin < 4 || isempty(options), options = struct(); end
options.chain = "rv";
prep = hil_preprocess_dso_capture(captureOrPrep, scene, hilCfg, options);
wf = rvpath_derive_waveform(scene.cfgRV);
cfarOptions = struct();
solveOptions = struct('printSummary',false);
if isfield(options,'cfarOverrides'), cfarOptions = options.cfarOverrides; end
if isfield(options,'solveOptions'), solveOptions = options.solveOptions; end
bb = prep.frameMatrix;
pc = rvpath_pulse_compress(bb,wf,scene.switches.rvLfmSpectrumMode);
cfar = rvpath_cfar_peaks(pc,wf,cfarOptions);
measurement = rvpath_solve_rv(pc,cfar,wf,scene.truth,scene.constants,solveOptions);
echo = struct('total',bb .* exp(1j*2*pi*wf.fc*wf.fastTimeSec), ...
    'groups',struct([]),'groupKeys',strings(0,1),'groupNames',strings(0,1));
rvRes = struct('cfg',wf,'echo',echo,'echoBaseband',bb,'pulseCompression',pc, ...
    'cfar',cfar,'measurement',measurement,'hilPreprocess',prep);
end
