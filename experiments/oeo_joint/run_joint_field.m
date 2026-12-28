function run_joint_field(inputDir, outputDir)
%RUN_JOINT_FIELD 批量拟合实测锥桶的尖端及离轴点。
%
% 功能说明
%   只读取已关联的观测文件。实验设定在运行结束后由外部评估程序关联。
% 输入参数
%   inputDir - 存放 MAT 观测的目录。outputDir - 尚不存在的结果目录。
% 输出参数
%   无。每个会话输出一个结构体 MAT，保留预测和匹配结果。
assert(isfolder(inputDir) && ~isfolder(outputDir))
files = dir(fullfile(inputDir,'*.mat'));
assert(~isempty(files))
mkdir(outputDir)
fits = cell(numel(files),1);
levers = [];
for k = 1:numel(files)
    file = files(k).name;
    obs = load(fullfile(inputDir,file));
    fit = isar_fit_joint_cone_tracks(obs);
    assert(fit.cost<=fit.firstCost && all(isfinite(fit.x)))
    fits{k} = fit;
    if strcmp(fit.mode,'P') && size(fit.bodyM,1)>=2
        levers(end+1) = fit.leverM; %#ok<AGROW>
    end
    fprintf('%s %s g=%.4f h=%.4f spin=%.4f L=%.3f held=%d ctrl=%.1f\n', ...
        file,fit.mode,fit.baseHz,fit.apparentHz,fit.spinHz,fit.leverM,fit.hits,mean(fit.wrong))
end
% Infer the common scale only from precession-like trajectories. No motor labels.
leverM = median(levers);
if numel(levers)<3
    leverM = .5;
end
for k = 1:numel(files)
    file = files(k).name;
    fit = fits{k};
    if any(string(fit.mode)==["W","B"])
        obs = load(fullfile(inputDir,file));
        fit.reversal = isar_fit_axis_reversal(obs,fit,leverM);
    end
    fit.commonLeverM = leverM;
    save(fullfile(outputDir,file),'fit','-v7')
end
end
