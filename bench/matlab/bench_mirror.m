function bench_mirror(cfg)
%BENCH_MIRROR 离线编译单根 LFM、拟合四相采集并评估独立复测。
%
% 功能说明
%   prepare 输出基线与四相计划。calibrate 拟合示波器文件并编译抵消段。
%   verify 读独立复测。simulate 通过相同的文件接口完成全流程，不访问仪器。
% 输入参数
%   cfg - exp.ps1 生成的 JSON 路径或同字段结构。
% 输出参数
%   无返回值。新建会话内写入 MAT、清单、统计和图像。
if ~isstruct(cfg), cfg = jsondecode(fileread(cfg,'Encoding','UTF-8')); end
action = string(cfg.action);
assert(ismember(action,["prepare","calibrate","verify","simulate"]),'mirror:Action','Unknown action.');
folder = string(cfg.sessionDir);
if ~isfolder(folder), mkdir(folder); end
marker = fullfile(folder,'mirror_request.json');
assert(~isfile(marker) && isempty(dir(fullfile(folder,'*.mat'))),'mirror:Archive','Use a new session directory.');
write_json(marker,cfg);
simulate = action=="simulate";
if simulate
    old = rng;
    restore = onCleanup(@() rng(old));
    rng(14800,'twister');
end
if action=="prepare" || simulate
    base = bench_mirror_compile(cfg);
    [~,id] = fileparts(folder);
    base.meta.batchId = char(id);
    labels = ["baseline","p000","p090","p180","p270"];
    weights = base.meta.probeGain*[0 1 1i -1 -1i];
    probes = arrayfun(@(w) bench_mirror_plan(base,w),weights);
    save(fullfile(folder,'probes.mat'),'base','labels','probes');
    write_json(fullfile(folder,'plan.json'),base.meta);
    baselineDac = bench_mirror_samples(probes(1));
    save(fullfile(folder,'baseline_dac.mat'),'baselineDac');
    records = struct([]);
    for j = 1:numel(labels)
        if simulate
            item = bench_mirror_synth(probes(j),labels(j),folder);
        else
            item = struct('label',char(labels(j)),'file',char(labels(j)+".mat"),'pulseStartUs',[]);
        end
        records = [records item]; %#ok<AGROW>
    end
    input = fullfile(folder,'captures.json');
    write_json(input,struct('batchId',base.meta.batchId,'simulated',simulate,'records',records));
    fprintf('Single LFM, DAC0 gate [%.6f, %.6f) us, digital %.4f to %.4f MHz.\n', ...
        base.meta.gateUs,probes(2).aux.digitalMHz([1 end]));
elseif action=="calibrate"
    src = load(fullfile(cfg.sourceDir,'probes.mat'),'base','labels');
    base = src.base;
    labels = src.labels;
    input = cfg.manifest;
end
if action=="calibrate" || simulate
    obs = bench_mirror_measure(base,input,labels);
    fit = bench_mirror_fit(base,obs);
    corrected = bench_mirror_plan(base,fit.weight);
    correctedDac = bench_mirror_samples(corrected);
    save(fullfile(folder,'corrected_dac.mat'),'correctedDac');
    save(fullfile(folder,'correction.mat'),'base','obs','fit','corrected');
    report = rmfield(fit,'weight');
    report.simulated = base.meta.simulated;
    report.batchId = base.meta.batchId;
    report.hardwareTested = false;
    write_json(fullfile(folder,'calibration.json'),report);
    stats = array2table([obs.beatMHz obs.timeUs obs.mainV2 obs.imageV2], ...
        'VariableNames',["beatMHz","timeUs","main_"+labels,"image_"+labels]);
    writetable(stats,fullfile(folder,'powers_v2.csv'));
    fprintf('Probe gain %.4f, fitted gain %.5f, applied %.5f at %.3f deg (digital).\n', ...
        base.meta.probeGain,fit.unconstrainedGain,fit.gain,fit.phaseDeg);
    if simulate
        record = bench_mirror_synth(corrected,"corrected",folder);
    else
        record = struct('label','corrected','file','corrected.mat','pulseStartUs',[]);
    end
    input = fullfile(folder,'verify_capture.json');
    write_json(input,struct('batchId',base.meta.batchId,'simulated',base.meta.simulated,'records',record));
elseif action=="verify"
    src = load(fullfile(cfg.sourceDir,'correction.mat'),'base','obs','fit');
    base = src.base;
    obs = src.obs;
    fit = src.fit;
    input = cfg.manifest;
end
if action=="verify" || simulate
    check = bench_mirror_measure(base,input,"corrected");
    assert(~any(strcmpi(obs.files,check.files)) && obs.sampleRateHz==check.sampleRateHz && ...
        isequal(obs.channel,check.channel), ...
        'mirror:Repeat','Use an independent repeat on the same channel and sampling rate.');
    result = bench_mirror_compare(base,obs,check,fit,folder);
    fprintf('Image reduction %.2f dB, peak main change %.3f dB, relative phase %.2f deg.\n', ...
        result.imageReductionDb,result.maxMainChangeDb,result.maxRelativePhaseDeg);
end
fprintf('MIRROR_OK %s\n',action);
end

function write_json(path,doc)
%WRITE_JSON 保存可移植的标定清单。
% 功能说明  输入为新路径和标量结构。输出为 UTF-8 JSON 文件。
writelines(string(jsonencode(doc,'PrettyPrint',true)),path,'Encoding','UTF-8');
end
