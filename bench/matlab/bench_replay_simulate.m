function summary = bench_replay_simulate(libraryDir,modelFile,root,focus,minPowerDb)
%BENCH_REPLAY_SIMULATE 生成并验证 100 µs 回放，从 MARK 文件仿真至原始 ADC 和 ISAR。
%
% 功能说明：
%   全程离线。读回整轮导频、角反和无人机 RF，按 .1 描述字实混频，
%   滤波后生成 .2 格式的模拟采样。独立生成未量化射频对应的理想差频对照。
% 输入参数：
%   libraryDir - replay prepare 生成的库。modelFile - .1 标定文件。
%   root - 新的实验目录，至少预留 8 GB，不覆盖原有结果。
%   focus - 默认 robust，legacy 复算旧处理。minPowerDb - 仅 legacy 特显点使用，默认 −6 dB。
% 输出参数：
%   summary - 模拟上传、LO、两组评估和图像对比摘要，不可作为硬件标定。
if nargin<4, focus = "robust"; end
if nargin<5, minPowerDb = -6; end
focus = lower(string(focus));
mustBeMember(focus,["robust","legacy"]);
root = string(root);
assert(~isfolder(root) && isfile(modelFile) && isfile(fullfile(libraryDir,'envelopes.mat')));
mkdir(root);
bench_replay_export(libraryDir,fullfile(root,'awg'));
bench_replay_sim_adc(libraryDir,modelFile,root);
rf = bench_replay_eval(fullfile(root,'rf'),minPowerDb,true,focus);
ideal = bench_replay_eval(fullfile(root,'ideal'),minPowerDb,true,focus);
summary = bench_replay_compare(root,rf,ideal);
end
