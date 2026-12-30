function set_lo_live(snapshot, delayUs, candidate, gainState, live)
%SET_LO_LIVE 在当前 32 脉冲组触发下配置本振，保留 CH3，CH4 须关闭。
% 功能说明
%   只用于已核实连接、参考和电平的实机。检查原本振在运行，失败后停本振。
% 输入参数
%   snapshot 为新的 MAT 文件名，delayUs 为逻辑延时，candidate 为空时用 B。
%   gainState 为实测档位记录，live 必须显式为 true。
% 输出参数
%   无。保存生效计划、前后状态和拒绝计数。
arguments
    snapshot (1,1) string
    delayUs (1,1) double
    candidate (1,1) string
    gainState (1,1) string
    live (1,1) logical = false
end
assert(live && endsWith(snapshot,".mat") && ~isfile(snapshot) && strlength(strtrim(gainState))>0)
plan=lo_plan(delayUs,candidate,gainState);
tx=multilfm.Client('192.168.10.100','192.168.10.1');
a=hil_awg_connect(struct('awg',struct('ipAddress',"192.168.1.3",'visaAddress',"",'timeoutSec',8,'useMock',false)));
ac=onCleanup(a.close);
assert(contains(a.query('*IDN?'),"M8195A,MY55A00422"))
for k=1:4
    er=string(a.query(':SYST:ERR?')); fprintf('Previous AWG status %s\n',er)
    if startsWith(er,"0") || startsWith(er,"+0"), break, end
end
assert(a.query(':OUTP3?')=="1" && a.query(':OUTP4?')=="0" && str2double(a.query(':STAT:QUES:FREQ:COND?'))==0)
assert(str2double(a.query(':STAT:OPER:RUN:COND?'))>0 && str2double(a.query(':FREQ:RAST?'))==64e9)
assert(a.query(':ROSC:SOUR?')=="EXT" && str2double(a.query(':ROSC:FREQ?'))==1e7)
assert(str2double(a.query(':VOLT3:AMPL?'))==.8 && str2double(a.query(':VOLT3:OFFS?'))==.4)
assert(str2double(a.query(':VOLT4:AMPL?'))==1 && str2double(a.query(':VOLT4:OFFS?'))==.5)

before=tx.status();
old=tx.singleStatus();
assert(before.armed && before.rfReady && ~before.rfFault && before.singleMode)
assert(old.pulseCount==32 && old.periodWords==400416 && ~old.continuous)
pause(1.24)
cnt=double(tx.status().accepted)-double(before.accepted);
assert(cnt>=36 && cnt<=43)
tx.stop()
try
    pause(.065)
    idle=tx.status();
    assert(~idle.armed && ~idle.busy && ~idle.depth && idle.rfReady && ~idle.rfFault)
    info=tx.configureSingle(plan);
    assert(~info.shape.active && ~info.shape.wordCount && ~info.shape.crc && ~any(info.shape.header))
    tx.arm()
    pause(.08)
    b=tx.status();
    r=tx.rejects();
    pause(.32)
    c=tx.status();
    r1=tx.rejects();
    n=double(c.accepted)-double(b.accepted);
    check=tx.singleStatus();
    assert(n>=7 && n<=14 && c.armed && c.version==info.version && c.rfReady && ~c.rfFault && isequal(r,r1))
    assert(check.enabled && ~check.continuous && check.widthSamples==plan.widthSamples ...
        && check.periodWords==plan.periodWords && check.delayWords==plan.delayWords && check.pulseCount==32)
    assert(~isfile(snapshot))
    save(snapshot,'before','old','plan','info','b','c','r','r1','n','gainState','-v7')
catch err
    tx.stop()
    rethrow(err)
end
end
