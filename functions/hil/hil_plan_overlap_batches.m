function batchTable = hil_plan_overlap_batches(epochsSec, framesPerBatch, overlapFrames, minBatchFrames)
%HIL_PLAN_OVERLAP_BATCHES 按帧数和重叠量划分严格递增的场景历元。
%
% 功能说明：
%   按 framesPerBatch-overlapFrames 步进，覆盖末历元即停止。短尾批
%   只向前补足所需帧数。循环时每批首帧为回卷帧，补齐造成的重复历元
%   也从有效集合中移除。非循环、无重叠时保留全部历元。
%
% 输入参数：
%   epochsSec      - N 元实数向量，严格递增的有限场景历元 (s)。
%   framesPerBatch - 1×1 正整数，每批最多帧数。
%   overlapFrames  - 1×1 非负整数，相邻批次预期重叠帧数，小于每批帧数。
%   minBatchFrames - 可选 1×1 正整数，有重叠默认 min(3,N)，无重叠默认 1。
%                    无重叠循环时显式指定 min(3,N)。
%
% 输出参数：
%   batchTable - B×7 table，含一基批号和首尾帧号、帧数、历元及有效历元
%                (cell 内为 double 行向量，s)、与上一批实际重叠帧数。

validateattributes(epochsSec,{'numeric'},{'vector','nonempty','real','finite','increasing'});
validateattributes(framesPerBatch,{'numeric'},{'scalar','integer','positive','<=',flintmax});
framesPerBatch = double(framesPerBatch);
validateattributes(overlapFrames,{'numeric'},{'scalar','integer','nonnegative','<',framesPerBatch});
overlapFrames = double(overlapFrames);
epochs = double(epochsSec(:).');
n = numel(epochs);
if nargin < 4 || isempty(minBatchFrames)
    minBatchFrames = 1;
    if overlapFrames > 0, minBatchFrames = min(3,n); end
end
validateattributes(minBatchFrames,{'numeric'},{'scalar','integer','positive','<=',min(framesPerBatch,n)});
stride = framesPerBatch-overlapFrames;
count = 1 + ceil(max(0,n-framesPerBatch)/stride);
batchIndex = (1:count).';
firstFrame = 1+(batchIndex-1)*stride;
lastFrame = min(n,firstFrame+framesPerBatch-1);
firstFrame(end) = min(firstFrame(end),n-double(minBatchFrames)+1);
numFrames = lastFrame-firstFrame+1;
overlapCount = zeros(count,1);
if count > 1
    overlapCount(2:end) = lastFrame(1:end-1)-firstFrame(2:end)+1;
end
cyclic = overlapFrames > 0 || minBatchFrames > 1;
epochsSec = cell(count,1);
validEpochsSec = cell(count,1);
for b = 1:count
    epochsSec{b} = epochs(firstFrame(b):lastFrame(b));
    skip = max(double(cyclic),overlapCount(b));
    validEpochsSec{b} = epochs(firstFrame(b)+skip:lastFrame(b));
end
batchTable = table(batchIndex,firstFrame,lastFrame,numFrames,epochsSec,validEpochsSec,overlapCount);
end
