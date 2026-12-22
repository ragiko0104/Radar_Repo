function active = hil_awg_validate_runs(runs,tileSamples,logicalSamples,activeBytes)
%HIL_AWG_VALIDATE_RUNS 校验双标记零段索引及连续载荷偏移。
%
% 功能说明：
%   共用于断点、完整帧和上传前检查。有效段按顺序无缝覆盖小端 int16 文件，
%   零段只引用共享段。展开长度须与逻辑点数一致，空索引仅适用于零点断点。
%
% 输入参数：
%   runs - K 元 struct 向量，含 kind、samples、loopCount 和 fileOffsetBytes。
%   tileSamples - 正整数标量，共享零段点数，至少 1280 且按 256 对齐。
%   logicalSamples - 非负整数标量，已提交的展开点数。
%   activeBytes - 非负整数标量，已提交的有效段总字节数。
%
% 输出参数：
%   active - 1×K logical，true 表示对应段从文件读出。

validateattributes(tileSamples,{'double'},{'real','scalar','integer','>=',1280,'<=',flintmax});
validateattributes(logicalSamples,{'double'},{'real','scalar','integer','nonnegative','<=',flintmax/2});
validateattributes(activeBytes,{'double'},{'real','scalar','integer','nonnegative','<=',2*logicalSamples});
assert(mod(tileSamples,256)==0 && mod(logicalSamples,tileSamples)==0, ...
    'hil:CacheRuns','共享零段或逻辑点数未对齐。');
if isempty(runs) && logicalSamples==0
    active = false(1,0);
    return
end
assert(isstruct(runs) && isvector(runs) && ~isempty(runs) && ...
    all(isfield(runs,{'kind','samples','loopCount','fileOffsetBytes'})), ...
    'hil:CacheRuns','紧凑波形段索引缺失或格式错误。');
kinds = string({runs.kind});
active = kinds=="active";
zero = kinds=="zero";
samples = [runs.samples];
loops = [runs.loopCount];
offsets = [runs.fileOffsetBytes];
for values = {samples,loops,offsets}
    validateattributes(values{1},{'double'},{'row','real','integer','nonnegative','finite','numel',numel(runs)});
end
assert(all(active | zero) && all(samples>=tileSamples & mod(samples,tileSamples)==0) && ...
    sum(samples)==logicalSamples && all(loops>=1 & loops<2^32) && all(loops(active)==1) && ...
    all(samples(zero)==tileSamples*loops(zero)) && all(offsets(zero)==0), ...
    'hil:CacheRuns','段类型、对齐、重复次数或展开点数不符。');
bytes = 2*samples(active);
assert(sum(bytes)==activeBytes && isequal(offsets(active),cumsum(bytes)-bytes), ...
    'hil:CacheRuns','有效段未连续覆盖缓存文件。');
end
