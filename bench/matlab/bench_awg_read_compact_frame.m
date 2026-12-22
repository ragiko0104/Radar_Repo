function source = bench_awg_read_compact_frame(folder,frame,library)
%BENCH_AWG_READ_COMPACT_FRAME 核对清单、紧凑帧索引和二进制载荷长度。
%
% 功能说明：
%   建库重启和缓存回放共用，按索引校验展开帧长、有效段及零段循环。
%   调用者先检查帧文件名和历元，本函数只读取索引和文件大小。
%
% 输入参数：
%   folder - 标量文本，库目录。
%   frame - 标量 struct，清单中的帧记录。
%   library - 标量 struct，提供 frameSamplesAwg、zeroTileSamples 和 minZeroRunTiles。
%
% 输出参数：
%   source - 标量 struct，含 filePath、runs、逻辑点数、零段点数、有效点数和字节数。

path = fullfile(folder,string(frame.fileName));
indexPath = regexprep(path,'\.cbin$','.runs.json');
assert(endsWith(path,'.cbin') && strcmp(indexPath,fullfile(folder,frame.runsFileName)) && ...
    isfile(path) && isfile(indexPath),'bench:CacheIncomplete','缺少紧凑帧或索引：%s',path);
source = jsondecode(fileread(indexPath,'Encoding','UTF-8'));
details = dir(path);
assert(isequal(source.frameSamplesAwg,library.frameSamplesAwg) && ...
    isequal(source.zeroTileSamples,library.zeroTileSamples) && ...
    isequal(source.activeSamples,frame.activeSamples) && isequal(source.activeBytes,2*frame.activeSamples) && ...
    isequal(source.activeBytes,frame.activeBytes,frame.bytesWritten,details.bytes), ...
    'bench:CacheIncomplete','紧凑帧长度或索引与清单不符：%s',path);
active = hil_awg_validate_runs(source.runs,source.zeroTileSamples,source.frameSamplesAwg,source.activeBytes);
assert(nnz(active)==frame.activeSegments && all([source.runs(~active).loopCount]>=library.minZeroRunTiles), ...
    'bench:CacheIncomplete','有效段数或零段循环次数异常：%s',indexPath);
source.filePath = path;
source.activeSegments = nnz(active);
end
