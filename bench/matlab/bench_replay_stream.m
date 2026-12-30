function [stream,opts,slots] = bench_replay_stream(kind,libraryDir,leadUs)
%BENCH_REPLAY_STREAM 构造 M8195A 回放段和 33.2 ms 帧序列。
%
% 功能说明：
%   复用空白段，逐根调制 100 µs 回波，无需把每个 PRI 的静默都存入 AWG。
%   CH4 定义帧首，CH3+ 定义宽带段起点。LO 自测只用帧首 CH3+。
% 输入参数：
%   kind - markers、calibrate 或 run。libraryDir - run 所需重建波形目录。
%   leadUs - 每组前导，默认 0 µs，10 µs 步进，LO 单机自测固定 1200 µs。
% 输出参数：
%   stream、opts - 供 hil_awg_stream_upload 使用的波形流和序列表。
%   slots - 一轮的 CPI、PRI、波形编号和源文件段号。
if nargin<3, leadUs = 0; end
validateattributes(leadUs,{'numeric'},{'integer','nonnegative','scalar','<=',1200});
assert(mod(leadUs,10)==0,'bench:ReplayLead','Lead must be a multiple of 10 us');
kind = string(kind);
mustBeMember(kind,["markers","calibrate","run"]);
tile = 640000;
n = 10*tile;
env = [];
slots = table();
if kind=="markers"
    leadUs = 1200;
    lengths = [tile tile];
    entries = [2 1;1 3319];
else
    % 波形编号 1 为已知点，2 为 +6 MHz 的检向点，3..22 角反，23..542 无人机。
    ids = repmat([1 2],1,16);
    if kind=="run"
        x = load(fullfile(libraryDir,'envelopes.mat'),'env','meta');
        env = x.env;
        assert(strcmp(x.meta.mode,'reconstructed_100us') && isequal(size(env),[540 3072]) && ...
            all(isfinite(env),'all') && all(any(env~=0,2)) && x.meta.rfStartUs==65 && ...
            x.meta.fsAwgHz==64e9 && x.meta.widthUs==100,'bench:ReplayLibrary','Wrong replay library');
        ids = [ids(1:12),3:542,ids(1:24)];
    end
    lengths = [tile tile tile n*ones(1,max(ids))];
    count = numel(ids);
    j = (0:count-1)';
    group = repmat("pilot",count,1);
    group(ids==2) = "pilot_shift";
    group(ids>=3 & ids<=22) = "corner";
    group(ids>=23) = "uav";
    source = max(ids(:)-2,0);
    source(ids>=23) = source(ids>=23)-20;
    slots = table(floor(j/32)+1,mod(j,32),ids(:),group,source, ...
        'VariableNames',{'cpi','pri0','wave','group','segment'});
    entries = zeros(3*count+3*count/32,2);
    pos = 0;
    for k = 1:count
        if mod(k-1,32)==0
            if leadUs>0
                pos = pos+1; entries(pos,:) = [2 1];
                if leadUs>10
                    pos = pos+1; entries(pos,:) = [1 leadUs/10-1];
                end
            end
            entries(pos+(1:2),:) = [3 1;1 6];
            pos = pos+2;
        else
            entries(pos+1,:) = [1 7];
            pos = pos+1;
        end
        entries(pos+(1:2),:) = [3+ids(k) 1;1 83];
        pos = pos+2;
    end
    entries = entries(1:pos,:);
end
assert(lengths(entries(:,1))*entries(:,2)==max(1,height(slots)/32)*(3200+leadUs/10)*tile);
plan = struct('fsAwgHz',64e9,'totalSamplesAwg',sum(lengths), ...
    'frames',struct('offsetSamples',[0 cumsum(lengths(1:end-1))]));
stream = struct('plan',plan,'numChunks',numel(lengths),'packedInt16',true,'getChunk',@chunk);
opts = struct('playbackMode',"sequence",'sequenceLoopMode',"continuous", ...
    'sequenceEntries',struct('segId',num2cell(entries(:,1).'),'segLoop',num2cell(entries(:,2).')), ...
    'prepareMarkersOnly',true);
carrier = [];
idx = [];
frac = [];
    function [data,offset,countSamples] = chunk(k)
        offset = plan.frames.offsetSamples(k);
        countSamples = lengths(k);
        if k<=3
            data = zeros(tile,1,'int16');
            if k==2
                data(320001:384000) = int16(512-256*(kind=="markers"));
            elseif k==3
                data(320001:384000) = int16(256+512*(leadUs==0));
            end
            return
        end
        if isempty(carrier)
            t = (0:n-1)'/64e9;
            % 与 chassisPulse 的端点和 48 位频率步长相同。
            slope = fix(6e9/6.4e9*2^48/639999)*6.4e9^2/2^48;
            carrier = single(exp(2i*pi*(12e9*t+0.5*slope*t.^2)));
            idx = uint32(floor((0:n-1)'/125)+1);
            frac = single(mod((0:n-1)',125)/125);
        end
        if k==4
            rf = 0.65*real(carrier);
        elseif k==5
            rf = 0.65*real(carrier.*single(exp(2i*pi*(6e6/64e9)*(0:n-1)')));
            rf(end-6399:end) = 0;
        else
            a = interpft(env(k-5,:).',51200);
            a(end+1) = a(1);
            rf = real(carrier.*(a(idx).*(1-frac)+a(idx+1).*frac));
        end
        assert(max(abs(rf))<=1,'bench:ReplayClip','AWG amplitude overflow');
        data = int16(typecast(int8(round(127*rf)),'uint8'));
    end
end
