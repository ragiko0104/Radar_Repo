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
%   segmentLengths - 1×K 正整数向量，各段采样点数，须为 256 的倍数。
%   hilCfg - 1×1 struct，双标记 HIL 配置。
%   options - 可选标量 struct，playbackMode 默认 arb（拼接单段），可选
%             sequence；sequenceLoopMode 默认 continuous，可选 single；
%             progressFcn 默认 []，每块回调 (当前块号,总块数)。
%
% 输出参数：
%   uploadInfo - 标量 struct，格式同 hil_awg_stream_upload，含段长（点）、
%                载荷字节数、SCPI 日志、序列表及耗时（s）。

if nargin < 5 || isempty(options), options = struct(); end
assert(isstring(binFiles) || iscellstr(binFiles),'hil:CacheFiles','须提供文件路径向量。');
binFiles = string(binFiles);
validateattributes(binFiles,{'string'},{'row','nonempty'});
validateattributes(segmentLengths,{'numeric'},{'row','real','integer','positive','finite','numel',numel(binFiles)});
lengths = double(segmentLengths);
assert(all(mod(lengths,256)==0) && sum(lengths)<=flintmax/2,'hil:AwgAlignment','缓存段长须按 256 点对齐。');
assert(strcmp(hilCfg.awg.markerMode,'ch3_ch4'),'hil:CacheMarker','缓存直传要求 CH3/CH4 双标记。');
step = hilCfg.awg.binblockChunkSamples;
validateattributes(step,{'double'},{'scalar','integer','positive','finite'});
step = max(512,512*floor(step/512));
handles = zeros(size(lengths));
guards = cell(size(lengths));
for index = 1:numel(lengths)
    [fid,msg] = fopen(binFiles(index),'rb','ieee-le');
    assert(fid>=0,'hil:CacheFile','无法打开 %s：%s',binFiles(index),msg);
    guards{index} = onCleanup(@() fclose(fid));
    assert(fseek(fid,0,'eof')==0 && ftell(fid)==2*lengths(index) && fseek(fid,0,'bof')==0, ...
        'hil:CacheSize','缓存文件字节数不符：%s',binFiles(index));
    handles(index) = fid;
end
starts = [0 cumsum(lengths(1:end-1))];
chunkEnds = cumsum(ceil(lengths/step));
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',sum(lengths),'frames',struct('offsetSamples',starts));
stream = struct('plan',plan,'numChunks',chunkEnds(end),'packedInt16',true,'getChunk',@read_packed);
uploadInfo = hil_awg_stream_upload(awgConn,stream,hilCfg,options);

    function [data,offset,count] = read_packed(chunk)
        %READ_PACKED 顺序读出单个文件内的一块已量化数据。
        % 功能说明：以文件位置计算全局点偏移并拒绝短读。
        % 输入参数：chunk 为一基正整数块号。
        % 输出参数：data 为 count×1 int16，offset、count 为 double 点数。
        slot = find(chunk<=chunkEnds,1);
        position = ftell(handles(slot))/2;
        offset = starts(slot)+position;
        count = min(step,lengths(slot)-position);
        data = fread(handles(slot),count,'*int16');
        assert(numel(data)==count,'hil:CacheRead','缓存文件短读：%s',binFiles(slot));
    end
end
