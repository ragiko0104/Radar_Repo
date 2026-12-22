function uploadInfo = hil_awg_upload_cache(awgConn,binFiles,segmentLengths,hilCfg,options)
%HIL_AWG_UPLOAD_CACHE 从磁盘分块直传已打包的双标记 M8195A 波形。
%
% 功能说明：
%   上传前打开并核对所有文件。小端 int16 原样读出，由现有上传器处理
%   512 点偏移、256 点段尾、Sequence 控制字及启停握手，不合成或量化。
%
% 输入参数：
%   awgConn - 1×1 struct，hil_awg_connect 返回的连接。
%   binFiles - 1×K string 或 cellstr，每段一个二进制文件路径。
%              紧凑库可传标量 struct，mode="compact_zero_runs"，zeroTileSamples
%              为共享零段点数，frames 为 K 元结构向量，每帧含 filePath（.cbin）
%              及 .runs.json 的 frameSamplesAwg、activeSamples、activeBytes、runs。
%   segmentLengths - 1×K 正整数向量，各段采样点数，须为 256 的倍数。
%                    紧凑库传 []，只允许 playbackMode="sequence"。
%   hilCfg - 1×1 struct，双标记 HIL 配置。
%   options - 可选标量 struct，playbackMode 默认 arb（拼接单段），可选
%             sequence；sequenceLoopMode 默认 continuous，可选 single；
%             progressFcn 默认 []，每块回调 (当前块号,总块数)。
%
% 输出参数：
%   uploadInfo - 标量 struct，格式同 hil_awg_stream_upload，含段长（点）、
%                载荷字节数、SCPI 日志、序列表及耗时（s）。紧凑库另含
%                compactZeroRuns、logicalTotalSamples 和 awgMemorySamples（点）。

if nargin < 5 || isempty(options), options = struct(); end
compact = isstruct(binFiles);
if compact
    assert(isscalar(binFiles) && strcmp(binFiles.mode,'compact_zero_runs') && isempty(segmentLengths), ...
        'hil:CacheFiles','紧凑库需提供 compact_zero_runs 描述和空段长。');
    assert(isfield(options,'playbackMode') && strcmpi(options.playbackMode,'sequence'), ...
        'hil:CacheMode','紧凑零段只能使用 playbackMode="sequence"。');
    [paths,fileBytes,lengths,fileIds,offsets,entries,logicalTotal] = compact_layout(binFiles);
    options.sequenceEntries = entries;
else
    assert(isstring(binFiles) || iscellstr(binFiles),'hil:CacheFiles','须提供文件路径向量。');
    paths = string(binFiles);
    validateattributes(paths,{'string'},{'row','nonempty'});
    validateattributes(segmentLengths,{'numeric'},{'row','real','integer','positive','finite','numel',numel(paths)});
    lengths = double(segmentLengths);
    fileBytes = 2*lengths;
    fileIds = 1:numel(paths);
    offsets = zeros(size(paths));
end
assert(all(mod(lengths,256)==0) && sum(lengths)<=flintmax/2,'hil:AwgAlignment','缓存段长须按 256 点对齐。');
assert(strcmp(hilCfg.awg.markerMode,'ch3_ch4'),'hil:CacheMarker','缓存直传要求 CH3/CH4 双标记。');
step = hilCfg.awg.binblockChunkSamples;
validateattributes(step,{'double'},{'scalar','integer','positive','finite'});
step = max(512,512*floor(step/512));
handles = zeros(size(paths));
guards = cell(size(paths));
for index = 1:numel(paths)
    [fid,msg] = fopen(paths(index),'rb','ieee-le');
    assert(fid>=0,'hil:CacheFile','无法打开 %s：%s',paths(index),msg);
    guards{index} = onCleanup(@() fclose(fid));
    assert(fseek(fid,0,'eof')==0 && ftell(fid)==fileBytes(index), ...
        'hil:CacheSize','缓存文件字节数不符：%s',paths(index));
    handles(index) = fid;
end
starts = [0 cumsum(lengths(1:end-1))];
chunkEnds = [0 cumsum(ceil(lengths/step))];
slot = 1;
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',sum(lengths),'frames',struct('offsetSamples',starts));
stream = struct('plan',plan,'numChunks',chunkEnds(end),'packedInt16',true,'getChunk',@read_packed);
uploadInfo = hil_awg_stream_upload(awgConn,stream,hilCfg,options);
if compact
    uploadInfo.compactZeroRuns = true;
    uploadInfo.logicalTotalSamples = logicalTotal;
    uploadInfo.awgMemorySamples = plan.totalSamplesAwg;
end

    function [data,offset,count] = read_packed(chunk)
        %READ_PACKED 顺序读出单段内的一块已量化数据。
        % 功能说明：文件号零合成共享零段，其余按段首字节偏移定位并拒绝短读。
        % 输入参数：chunk 为一基正整数块号。
        % 输出参数：data 为 count×1 int16，offset、count 为 double 点数。
        if chunk>chunkEnds(slot+1), slot = slot+1; end
        position = (chunk-chunkEnds(slot)-1)*step;
        offset = starts(slot)+position;
        count = min(step,lengths(slot)-position);
        fileId = fileIds(slot);
        if fileId==0
            data = zeros(count,1,'int16');
            return
        end
        if position==0
            assert(fseek(handles(fileId),offsets(slot),'bof')==0,'hil:CacheRead','无法定位：%s',paths(fileId));
        end
        data = fread(handles(fileId),count,'*int16');
        assert(numel(data)==count,'hil:CacheRead','缓存文件短读：%s',paths(fileId));
    end
end

function [paths,fileBytes,lengths,fileIds,offsets,entries,logicalTotal] = compact_layout(source)
%COMPACT_LAYOUT 把逐帧逻辑段映射到连续编号的物理段。
% 功能说明：第 1 段为共享零段，后续每个有效段仅上传一次，按历元顺序编排引用。
% 输入参数：source 为标量紧凑库描述，含 zeroTileSamples 和 K 帧索引 frames。
% 输出参数：paths、fileBytes 为 1×K 文件路径和字节数，lengths、fileIds、offsets
%   为 1×M 物理段点数、一基文件号（0 为零段）和字节偏移，entries 为序列表项
%   结构行向量，logicalTotal 为所有帧展开后的总点数。
frames = source.frames;
validateattributes(frames,{'struct'},{'vector','nonempty'});
tile = source.zeroTileSamples;
n = sum(arrayfun(@(frame) numel(frame.runs),frames));
assert(n<=524288,'hil:AwgSequence','紧凑库序列表超过 524288 项。');
paths = strings(1,numel(frames));
fileBytes = zeros(size(paths));
ids = ones(1,n);
loops = ones(1,n);
lengths = zeros(1,n+1);
lengths(1) = tile;
fileIds = zeros(size(lengths));
offsets = zeros(size(lengths));
logicalTotal = 0;
cursor = 0;
lastId = 1;
for k = 1:numel(frames)
    frame = frames(k);
    runs = frame.runs;
    active = hil_awg_validate_runs(runs,tile,frame.frameSamplesAwg,frame.activeBytes);
    assert(frame.frameSamplesAwg>0 && isequal(2*frame.activeSamples,frame.activeBytes) && ...
        (~isfield(frame,'zeroTileSamples') || isequal(frame.zeroTileSamples,tile)), ...
        'hil:CacheSize','第 %d 帧的零段或有效点数不符。',k);
    paths(k) = string(frame.filePath);
    fileBytes(k) = frame.activeBytes;
    logicalTotal = logicalTotal+frame.frameSamplesAwg;
    rows = cursor+(1:numel(runs));
    segments = lastId+(1:nnz(active));
    loops(rows) = [runs.loopCount];
    if ~isempty(segments)
        ids(rows(active)) = segments;
        lengths(segments) = [runs(active).samples];
        fileIds(segments) = k;
        offsets(segments) = [runs(active).fileOffsetBytes];
    end
    cursor = cursor+numel(runs);
    lastId = lastId+nnz(active);
end
assert(lastId<=524288,'hil:AwgSequence','共享零段和有效段总数超过 524288。');
lengths = lengths(1:lastId);
fileIds = fileIds(1:lastId);
offsets = offsets(1:lastId);
entries = struct('segId',num2cell(ids),'segLoop',num2cell(loops));
end
