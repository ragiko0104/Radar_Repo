function delaysUs = bench_oeo_delays(startUs)
%BENCH_OEO_DELAYS 生成方案 A 的 200 µs 单根扫频时延表。
%
% 功能说明：
%   每行是一根 LFM，十个连续的 20 µs 描述符在 400 MHz 字时钟上起播。
% 输入参数：
%   startUs - 实数标量，相对子帧的绝对起点（µs），范围 0–800。
% 输出参数：
%   delaysUs - 32×10 double，每行相同，在 2.5 ns 网格上量化（µs）。
validateattributes(startUs,{'numeric'},{'real','scalar','finite','>=',0,'<=',800});
starts = round(double(startUs)*400)+(0:9)*8000;
assert(starts(end)+8000<=400000,'bench:OeoEnd','Pulse extends beyond 1 ms.');
delaysUs = repmat(starts/400,32,1);
end
