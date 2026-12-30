function listen_adc(job, snapshot, frames, singleWindow)
%LISTEN_ADC 保持当前本振及 CH3 连续输出并同步启动回波记录。
%
% 功能说明：
%   核对本振及触发状态，仅在 Raw ADC 就绪时使能 CH4，采满后关闭 CH4。
% 输入参数：
%   job - 正整数标量，接收控制器的请求序号。
% 输出参数：
%   无返回值。保存触发计数及板卡回读到独立文件。
%   snapshot 为本次本振配置回读文件，frames 为 6 或 157 个 CPI。
if nargin<4, singleWindow=false; end
assert(isscalar(singleWindow) && islogical(singleWindow) && isfile(snapshot))
assert(ismember(frames,[6 157]) || (singleWindow && frames==156))
mode=2*double(~singleWindow);
samples=6406656*frames;
if frames==156, samples=1e9; end
validateattributes(job,{'numeric'},{'scalar','integer','positive'})
tx=multilfm.Client('192.168.10.100','192.168.10.1');
a=hil_awg_connect(struct('awg',struct('ipAddress',"192.168.1.3",'visaAddress',"",'timeoutSec',8,'useMock',false)));
ac=onCleanup(a.close);
assert(contains(a.query('*IDN?'),"M8195A,MY55A00422"))
s=tx.status();
m=load(snapshot,'plan','c');
info=tx.singleStatus();
disp(jsonencode(info))
assert(info.enabled && info.delayWords==m.plan.delayWords && info.widthSamples==1256456 ...
    && info.periodWords==400416 && info.pulseCount==32 && ~info.continuous && info.version==s.version)
assert(a.query(':ROSC:SOUR?')=="EXT" && str2double(a.query(':ROSC:FREQ?'))==1e7)
assert(str2double(a.query(':VOLT3:AMPL?'))==.8 && str2double(a.query(':VOLT3:OFFS?'))==.4)
assert(s.armed && s.version==m.c.version && s.rfReady && ~s.rfFault && s.singleMode)
assert(a.query(':OUTP3?')=="1" && a.query(':OUTP4?')=="0" && str2double(a.query(':STAT:QUES:FREQ:COND?'))==0)
fprintf('AWG prev status %s\n',a.query(':SYST:ERR?'))
assert(str2double(a.query(':STAT:OPER:RUN:COND?'))>0 && str2double(a.query(':FREQ:RAST?'))==64e9)
b0=tx.status(); pause(1.24)
n=double(tx.status().accepted)-double(b0.accepted);
fprintf('edges in 1.24s %d\n',n)
assert(n>=36 && n<=43)
assert(str2double(a.query(':VOLT4:AMPL?'))==1 && str2double(a.query(':VOLT4:OFFS?'))==.5)
if singleWindow
    check_marker_table(a,true)
else
    check_marker_table(a,false)
end
name=sprintf('step%02d.txt',job);
goFile=sprintf('scope%02d.go',job);
assert(~isfile(name) && ~isfile(goFile) && ~isfile(goFile+".tmp") && ~isfile(sprintf('check%02d.mat',job)))
fprintf('READY LIVE %d accepted=%d\n',job,s.accepted)
t=tic;
while ~isfile(name) && toc(t)<240
    pause(.05)
end
assert(isfile(name))
q=sscanf(fileread(name),'%f');
assert(numel(q)==8 && q(7)==mode && q(8)==samples && abs(q(1)-double(m.plan.delayWords)/400)<1e-6 && q(4)==1001.04 && q(2)==32 && q(6)==frames && q(3)==196.32125)
sid=q(5);
armFile=sprintf('s%.0f/ready.txt',sid);
assert(isfile(armFile) && str2double(strip(fileread(armFile)))==sid)
before=tx.status();b=tx.rejects();
assert(before.armed && before.accepted>s.accepted && before.version==m.c.version)
c=onCleanup(@()a.writeLine(':OUTP4 OFF'));
a.writeLine(':OUTP4 ON')
assert(a.query(':OUTP4?')=="1")
t=tic;
startedFile=sprintf('s%.0f/started.txt',sid);
signaled=false;
while isfile(armFile) && toc(t)<20
    if ~signaled && (~singleWindow || isfile(startedFile))
        if singleWindow
            assert(str2double(strip(fileread(startedFile)))==sid)
            a.writeLine(':OUTP4 OFF')
            assert(a.query(':OUTP4?')=="0")
        end
        fid=fopen(goFile+".tmp",'w');
        assert(fid>=0)
        fprintf(fid,'%.0f\n',sid);
        fclose(fid);
        movefile(goFile+".tmp",goFile)
        signaled=true;
    end
    pause(.005)
end
clear c
pause(.2)
final=tx.status();
rej=tx.rejects();
assert(a.query(':OUTP3?')=="1" && a.query(':OUTP4?')=="0")
assert(~isfile(armFile) && isequal(b,rej) && final.armed && final.rfReady && ~final.rfFault)
fprintf('RX complete %d, armed, CH3 live, CH4 off. accepted delta %d\n',job,double(final.accepted)-double(before.accepted))
assert(final.version==info.version && double(final.accepted)-double(before.accepted)>=frames)
assert(str2double(a.query(':STAT:QUES:FREQ:COND?'))==0)
if ~signaled
    fprintf('No live scope handshake before capture completion. Verify ADC only.\n')
end
save(sprintf('check%02d.mat',job),'info','before','final','sid','b','rej','mode','samples','signaled','-v7')
end
