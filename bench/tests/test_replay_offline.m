function test_replay_offline(libraryDir)
%TEST_REPLAY_OFFLINE 验证序列、校准符号和离线成像，可选实测缓存重建库。
%
% 功能说明：
%   独立构造带两个导频的模拟实数 IF。临时文件逻辑长度与 a4_r2 采集一致。
%   不连接板卡、仪器或网络。临时目录需要约 2.1 GB 可用空间。
% 输入参数：
%   libraryDir - 可选，replay prepare 生成的库。省略时构造点目标。
% 输出参数：
%   无，断言失败时抛出错误，临时文件自动回收。
root = tempname;
mkdir(root);
clean = onCleanup(@()rmdir(root,'s'));
mkdir(fullfile(root,'rx'));
if nargin<1
    libraryDir = root;
    t = (0:3071)/3072;
    env = single(0.35*exp(-2i*pi*(sin((1:540)'/10)*20).*(t+0.01)));
    meta = struct('mode',"reconstructed_100us",'rfStartUs',65,'fsAwgHz',64e9,'widthUs',100);
    save(fullfile(root,'envelopes.mat'),'env','meta');
else
    x = load(fullfile(libraryDir,'envelopes.mat'),'env');
    env = x.env;
end
[s,o] = bench_replay_stream("markers");
assert(isequal([o.sequenceEntries.segLoop],[1 3319]));
assert(all(find(s.getChunk(2))==(320001:384000)') && max(s.getChunk(2))==256);
[s,o,slots] = bench_replay_stream("run",libraryDir);
assert(height(slots)==576 && s.plan.totalSamplesAwg==3470720000);
assert(isequal(slots.segment(33:552),(1:520)') && all(slots.group(13:32)=="corner"));
items = o.sequenceEntries;
len = diff([s.plan.frames.offsetSamples s.plan.totalSamplesAwg]);
start = [0 cumsum(len([items.segId]).*[items.segLoop])];
ids = [items.segId];
assert(~any(ids==2) && max(s.getChunk(3))==768);
assert(isequal(start(find(ids==3)),(0:17)*32000*64000));
assert(isequal(start(find(ids>3)).'/64000-5,(slots.cpi-1)*32000+1000*slots.pri0+65));
for k = [4 5 6 26 545]
    [v,offset,count] = s.getChunk(k);
    assert(offset==s.plan.frames.offsetSamples(k) && count==6400000 && ...
        all(v>=0 & v<=255) && any(v~=0));
end
q = struct('leadUs',0,'cpiCount',18,'laserConfirmed',true,'modelFile','fixture','awgIp','offline','ddsIp','offline', ...
    'mode','reconstructed_100us','kind','calibrate','sid','1234','rfStartUs',65,'startUs',64.1675);
writelines("1234",fullfile(root,'RAW_PASS.txt'));
edges = (0:18)'*6400000;
writetable(table(edges,'VariableNames',{'sample_index'}),fullfile(root,'rx','events.csv'));
writetable(table(edges(1:end-1),edges(2:end),'VariableNames',{'sample_begin_0based','sample_end_exclusive'}), ...
    fullfile(root,'cpi_index.csv'));
file = fullfile(root,'rx','adc.i16le');
raf = java.io.RandomAccessFile(file,'rw');
raf.setLength(2*edges(end));
raf.close();
[~,~,pilotSlots] = bench_replay_stream("calibrate");
for mode = ["fault","calibrate","run"]
    calibration = mode~="run";
    if calibration
        plan = pilotSlots;
        hz = 53e6;
    else
        plan = slots;
        q.kind = 'run';
        q.startUs = result.nextStartUs;
        hz = 50e6;
    end
    writelines(string(jsonencode(q)),fullfile(root,'replay_plan.json'));
    writetable(plan,fullfile(root,'slots.csv'));
    fid = fopen(file,'r+','ieee-le');
    guard = onCleanup(@()fclose(fid));
    t = (0:19999)/200e6;
    for j=1:height(plan)+2*calibration
        k = mod(j-1,height(plan))+1;
        cpi = plan.cpi(k);
        if j>height(plan), cpi = q.cpiCount; end
        offset = edges(cpi)+13000+plan.pri0(k)*200000;
        a = exp(2i*pi*hz*t);
        if plan.wave(k)==2
            a = a.*exp(2i*pi*(2*(mode=="fault")-1)*6e6*t);
        elseif plan.wave(k)>2
            a = a.*conj(interpft(double(env(plan.wave(k)-2,:)),20000));
        end
        assert(fseek(fid,2*(offset+40),'bof')==0);
        assert(fwrite(fid,10000*real(a),'int16')==20000);
    end
    clear guard
    if mode=="fault"
        rejected = false;
        try
            bench_replay_eval(root,-6);
        catch err
            rejected = strcmp(err.identifier,'bench:ReplayPilot');
        end
        assert(rejected,'未拒绝镜像频率');
        continue
    end
    result = bench_replay_eval(root,-6);
    assert(result.passed && abs(result.adcOnsetUs-0.2)<0.05);
    if calibration
        assert(abs(result.nextStartUs-64.2175)<0.001 && abs(result.measuredMHz-53)<0.01);
    else
        assert(result.uav.pulses==520 && result.corner.pulses==20 && isfile(fullfile(result.folder,'uav.png')));
        assert(result.focus=="robust" && result.uav.phaseMode=="ADJACENT_PROFILE" && ...
            result.uav.window=="HAMMING" && result.uav.pairCount==2070 && result.uav.iterations==8 && ...
            isempty(result.uav.referenceBin) && result.corner.phaseMode=="CORNER_PEAK");
        state = load(fullfile(result.folder,'uav.mat'));
        pairs = readtable(fullfile(result.folder,'uav_pairs.csv'));
        assert(isequal(size(state.image),[2080 1024]) && isequal(size(state.fineImage),[2080 961]));
        assert(all(abs(abs(state.factor)-1)<1e-12) && state.factor(1)==1);
        b = state.phased(:,460:565);
        v = sum(b(2:end,:).*conj(b(1:end-1,:)),2);
        assert(max(abs(angle(v)))<1e-9,'相位补偿后内积应为正实数。');
        assert(isequal(pairs.toSegment-pairs.fromSegment,repelem((1:4)',(519:-1:516)')));
        residual = state.shift(pairs.toSegment)-state.shift(pairs.fromSegment)-pairs.deltaBins;
        assert(max(abs(residual-pairs.finalResidualBins))<1e-8);
        assert(max(abs(1./(1+(pairs.priorResidualBins/0.25).^2)-pairs.lastWeightRatio))<1e-8);
        legacy = bench_replay_focus(state.h,false,"legacy",-6);
        assert(legacy.registration.mode=="adjacent_gate" && legacy.point.mode=="VARIANCE_UNIT" && ...
            legacy.p.windowType=="NO" && isequal(size(legacy.image),[4160 1024]));
        disp(result.uav);
    end
end
disp('REPLAY_OFFLINE_PASS');
end
