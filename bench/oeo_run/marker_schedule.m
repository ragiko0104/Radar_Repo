function report = marker_schedule(singleWindow, live)
%MARKER_SCHEDULE 在 32 脉冲的 CH3 组时基下生成 CH4 单沿或逐组标记。
% 功能说明
%   默认内存模拟。live=true 将替换 AWG MARK 序列，仅从停机、输出关闭状态进入。
%   核对 B12/C14/AUX、电平并先使两板处于未布防状态。完成后仅 CH3 运行。
% 输入参数
%   singleWindow 为逻辑标量，true 时 CH4 每 192 组一次，false 时每组一次。
%   live 为逻辑标量，默认 false。
% 输出参数
%   report 为标记周期和段表摘要。模拟核验不代表实机输出合格。
if nargin<2, live=false; end
assert(islogical(live) && isscalar(live) && islogical(singleWindow) && isscalar(singleWindow))
mock=~live;
cfg=struct('tx',struct('fsAwgHz',64e9),'awg',struct('ipAddress',"192.168.1.3", ...
    'visaAddress',"",'timeoutSec',35,'useMock',mock,'markerMode',"ch3_ch4", ...
    'amplitudeVpp',[.5 .8 1],'offsetV',[0 .4 .5],'binblockChunkSamples',640000));
groups=1+191*double(singleWindow);
lengths=[706560 30720 706560];
lengths=lengths(1:2+singleWindow);
assert(706560+66713*30720==32*64066560)
ids=repmat([3 2],1,groups);
ids(1)=1;
loops=repmat([1 66713],1,groups);
entries=struct('segId',num2cell(ids),'segLoop',num2cell(loops));
plan=struct('fsAwgHz',64e9,'totalSamplesAwg',sum(lengths), ...
    'frames',struct('offsetSamples',[0 cumsum(lengths(1:end-1))]));
stream=struct('plan',plan,'numChunks',numel(lengths),'packedInt16',true,'getChunk',@samples);
opt=struct('playbackMode',"sequence",'sequenceLoopMode',"continuous", ...
    'sequenceEntries',entries,'prepareMarkersOnly',true);
a=hil_awg_connect(cfg);
guard=onCleanup(a.close);
if live
    assert(contains(a.query('*IDN?'),"M8195A,MY55A00422"))
    assert(str2double(a.query(':STAT:OPER:RUN:COND?'))==0)
    for ch=1:4
        assert(a.query(sprintf(':OUTP%d?',ch))=="0")
    end
    assert(a.query(':INST:DACM?')=="MARK" && a.query(':ROSC:SOUR?')=="EXT")
    assert(str2double(a.query(':ROSC:FREQ?'))==1e7 && a.query(':OUTP:ROSC:SOUR?')=="EXT")
    assert(str2double(a.query(':STAT:QUES:FREQ:COND?'))==0)
    tx=multilfm.Client('192.168.10.100','192.168.10.1');
    s=tx.status();
    assert(~s.armed && ~s.busy && ~s.depth)
end
try
    up=hil_awg_stream_upload(a,stream,cfg,opt);
    a.writeLine(':OUTPut4 OFF');
    assert(isequal(up.segmentLengths,lengths) && isequal([up.sequenceTable.segId],ids))
    assert(isequal([up.sequenceTable.segLoop],loops) && sum(lengths(ids).*loops)==groups*32*64066560)
    if mock
        s=a.snapshot();
        assert(isequal(s.outputsEnabled,logical([0 0 1 0])) && s.continuous)
        for k=1:numel(lengths)
            v=typecast(s.segments(k).segmentBytes,'int16');
            assert(isequal(v(:),samples(k)))
        end
        assert(nnz(ids==1)==1 && nnz(ids~=2)==groups)
    else
        check_marker_table(a,singleWindow)
        assert(a.query(':OUTP3?')=="1" && a.query(':OUTP4?')=="0")
        assert(str2double(a.query(':VOLT3:AMPL?'))==.8 && str2double(a.query(':VOLT3:OFFS?'))==.4)
        assert(str2double(a.query(':VOLT4:AMPL?'))==1 && str2double(a.query(':VOLT4:OFFS?'))==.5)
        a.writeLine(':INIT:IMM');
        assert(str2double(a.query('*OPC?'))==1)
        pause(.2)
        assert(str2double(a.query(':STAT:OPER:RUN:COND?'))>0)
        check_marker_table(a,singleWindow)
    end
catch err
    hil_awg_stop(a);
    rethrow(err)
end
report=struct('live',live,'groupCount',groups,'ch3PeriodUs',32033.28, ...
    'ch4PeriodUs',groups*32033.28,'pulseWidthUs',1,'tableRows',numel(ids));
end

function [words,offset,n]=samples(k)
lengths=[706560 30720 706560];
offset=sum(lengths(1:k-1));
n=lengths(k);
words=zeros(n,1,'int16');
if k==1
    words(320001:384000)=768;
elseif k==3
    words(320001:384000)=256;
end
end
