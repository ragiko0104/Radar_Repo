function report = bench_replay_export(libraryDir,folder)
%BENCH_REPLAY_EXPORT 导出整轮 M8195A 双标记数据并回读，离线检查上传流程。
%
% 功能说明：
%   调用与 replay run 相同的生成器。逐段保存小端 MARK 字，从磁盘回读
%   走完整的模拟上传，核对实际段、序列时长、标记边沿与源段映射。无仪器连接。
% 输入参数：
%   libraryDir - 含 envelopes.mat 的目录。folder - 新建的输出目录。
% 输出参数：
%   report - 标量结构，含段数、存储量以及模拟上传的检查结果。
folder = string(folder);
assert(~isfolder(folder),'bench:ReplayExists','请使用新的输出目录。');
[stream,opts,slots] = bench_replay_stream("run",libraryDir,0);
mkdir(folder);
path = fullfile(folder,'mark.i16le');
offset = stream.plan.frames.offsetSamples;
n = diff([offset stream.plan.totalSamplesAwg]);
assert(numel(n)==545 && all(mod(n,512)==0) && sum(n)<=8e9);
fid = fopen(path,'w','ieee-le');
assert(fid>=0);
guard = onCleanup(@()fclose(fid));
peak = zeros(size(n));
sums = zeros(size(n));
for k = 1:numel(n)
    [v,start,count] = stream.getChunk(k);
    assert(start==offset(k) && count==n(k) && numel(v)==count && isa(v,'int16'));
    if k<=3
        expected = zeros(count,1,'int16');
        if k>1, expected(320001:384000) = (k==2)*512+(k==3)*768; end
        assert(isequal(v,expected));
    else
        assert(min(v)>=0 && max(v)<=255);
        peak(k) = max(abs(typecast(uint8(v),'int8')));
        assert(peak(k)>0 && peak(k)<127);
    end
    sums(k) = sum(typecast(v,'uint8'));
    assert(fwrite(fid,v,'int16')==count);
    if mod(k,50)==0 || k==numel(n), fprintf('MARK export %d/%d\n',k,numel(n)); end
end
clear guard
assert(dir(path).bytes==2*sum(n));
idx = table((1:numel(n))',offset',n',peak',sums','VariableNames', ...
    {'segId','offsetSamples','sampleCount','peakCode','byteSum'});
writetable(idx,fullfile(folder,'segments.csv'));
writetable(slots,fullfile(folder,'slots.csv'));
cfg = struct('tx',struct('fsAwgHz',64e9),'awg',struct('useMock',true,'mockSegmentByteLimit',0, ...
    'ipAddress','offline','visaAddress',"",'timeoutSec',20,'markerMode',"ch3_ch4", ...
    'amplitudeVpp',[0.5 0.8 1.0],'offsetV',[0 0.4 0.5],'binblockChunkSamples',6400000));
conn = hil_awg_connect(cfg);
assert(isfield(conn,'snapshot'));
clean = onCleanup(conn.close);
reader = fopen(path,'r','ieee-le');
assert(reader>=0);
closeReader = onCleanup(@()fclose(reader));
stream.getChunk = @read_segment;
info = hil_awg_stream_upload(conn,stream,cfg,opts);
state = conn.snapshot();
save(fullfile(folder,'mock.mat'),'state','info','cfg','opts','slots');
assert(isequal(state.sequenceTable(:),info.sequenceTable(:)) && state.functionMode=="STS" && ...
    state.continuous && state.sequenceSelected==0 && isequal(state.outputsEnabled,[false false true true]) && ...
    ~any(contains(state.scpiLog,':INIT:IMM')));
assert(isequal([state.segments.id],1:numel(n)) && isequal([state.segments.segmentSamples],n));
for k = 1:numel(n)
    b = state.segments(k).blocks;
    assert(isscalar(b) && b.offsetSamples==0 && b.numBytes==2*n(k) && b.byteSum==sums(k));
end
entries = struct2table(state.sequenceTable(:));
writetable(entries,fullfile(folder,'sequence.csv'));
ids = entries.segId;
span = n(ids).' .* entries.segLoop;
t = cumsum(span)-span;
pri = (0:575)'*64e6;
assert(isequal(t(ids==3)+320000,pri(1:32:end)+320000) && ~any(ids==2) && ...
    isequal(t(ids>3),pri+70*64000) && isequal(ids(ids>3),slots.wave+3) && ...
    all(entries.segLoop(ids~=1)==1) && sum(span)==576*64e6);
assert(info.totalBytesSent==dir(path).bytes && info.segmentCount==545 && height(entries)==1746);
report = struct('mode',"offline_mock",'segments',info.segmentCount,'blocks',info.numBinblocks, ...
    'entries',height(entries),'samples',sum(n),'capacitySamples',8e9,'bytes',info.totalBytesSent, ...
    'peakCode',max(peak),'priCount',height(slots),'durationMs',sum(span)/64e6,'markerEdges',nnz(ids==3));
writelines(string(jsonencode(report)),fullfile(folder,'mock.json'),'Encoding','UTF-8');
disp(report);
    function [data,first,len] = read_segment(j)
        first = offset(j);
        len = n(j);
        assert(ftell(reader)==2*first);
        data = fread(reader,len,'*int16');
    end
end
