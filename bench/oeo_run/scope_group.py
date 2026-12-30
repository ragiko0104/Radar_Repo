"""CH1 single real-time interval; never modify clock, amplitude, trigger, or source instrument."""
import sys
if __name__!='__main__' or not __debug__ or len(sys.argv) not in (2,3) or sys.argv[1]!='--live':
    raise SystemExit('In a fresh session directory: scope_group.py --live [job_number]')
from scope_io import connect_scope, Path, q, send, apply, show, time, json, datetime
job=int(sys.argv[2]) if len(sys.argv)==3 else None
go=Path(f'scope{job:02d}.go') if job else None
if job is not None:assert job>0 and not go.exists()
s,f=connect_scope()
import csv,zlib,numpy as np
s.settimeout(30)
def store(name,x):
    Path(name+'.json').write_text(json.dumps(x,indent=2))
def readstate():
    return show(':RSTATE?|:ACQ:SRAT:ANAL?|:ACQ:SRAT:ANAL:AUTO?|:ACQ:POIN:ANAL?|:ACQ:POIN:AUTO?|:TIM:RANG?|:TIM:POS?|:TIM:REF?|:TIM:REFC?|:TRIG:EDGE:SOUR?|:TRIG:EDGE:SLOP?|:TRIG:LEV? AUX|:TRIG:SWE?|:CHAN1:DISP?|:CHAN1:RANG?|:CHAN1:OFFS?|:CHAN1:INP?|:CHAN2:DISP?|:ACQ:AVER?|:ACQ:MODE?|:FUNC1:DISP?|:FUNC2:DISP?|:FUNC1:FFT:FREQ?|:FUNC1:FFT:SPAN?|:FUNC1:FFT:WIND?|:WAV:SOUR?|:WAV:FORM?|:WAV:BYT?|:WAV:STR?|:SYST:ERR?')
assert not any(Path(fn).exists() for fn in ['current.i16le','current.json','ref2_start.json','ref2_end.json','preamble2.json'])
st=readstate();store('ref2_start',st)
assert st[':RSTATE?']=='RUN' and st[':TIM:REF?']=='LEFT' and st[':CHAN1:DISP?']=='1'
assert st[':ACQ:SRAT:ANAL:AUTO?']=='0' and float(st[':ACQ:SRAT:ANAL?'])==2e8 and st[':ACQ:POIN:AUTO?']=='1'
assert st[':ACQ:AVER?']=='0' and st[':ACQ:MODE?']=='RTIM' and st[':TIM:REFC?']=='1'
assert st[':TRIG:EDGE:SOUR?']=='AUX' and st[':TRIG:EDGE:SLOP?']=='NEG' and st[':TRIG:SWE?']=='TRIG'
assert st[':FUNC2:DISP?']=='0' and st[':SYST:ERR?']=='0'
assert float(st[':TIM:POS?'])==0 and float(st[':TIM:RANG?'])==.001 and st[':CHAN1:INP?']=='DC50'
timebase=False
try:
    apply(':STOP')
    apply(':FUNC1:DISP OFF')
    assert q(':FUNC1:DISP?')=='0'
    timebase=True
    apply(':TIM:RANG 0.03203328')
    apply(':TIM:POS '+st[':TIM:POS?'])
    show(':TIM:RANG?|:ACQ:POIN:ANAL?|:ACQ:SRAT:ANAL?|:SYST:ERR?')
    assert 0.0319<=float(q(':TIM:RANG?'))<=.05
    n=int(q(':ACQ:POIN:ANAL?'))
    print('record',n)
    assert 6380000<=n<=10000003 and float(q(':ACQ:SRAT:ANAL?'))==2e8
    for c in [':WAV:SOUR CHAN1',':WAV:FORM WORD',':WAV:BYT LSBF',':WAV:STR OFF']:send(c)
    assert q('*OPC?')=='1'
    q(':ADER?');q(':PDER?')
    if go:
        print('SCOPE READY',job,flush=True)
        deadline=time.monotonic()+180
        while not go.exists() and time.monotonic()<deadline:
            step=Path(f'step{job:02d}.txt')
            if step.exists():
                request=step.read_text().split()
                if len(request)>=5 and Path('s'+request[4]+'/ended.txt').exists():
                    raise RuntimeError('ADC ended before CH1 observation. No simultaneous measurement.')
            time.sleep(.004)
        if not go.exists():raise TimeoutError('CH4 not enabled')
        sid=int(go.read_text().strip())
        assert Path(f's{sid}/ready.txt').exists()
    now=datetime.datetime.now().isoformat()
    send(':SINGLE')
    assert q('*OPC?')=='1'
    start=time.perf_counter()
    for cmd in (':ADER?',':PDER?'):
        while int(q(cmd))!=1:
            assert time.perf_counter()-start<15
            time.sleep(.005)
    done=datetime.datetime.now().isoformat()
    during=Path(f's{sid}/ready.txt').exists() if go else None
    h=next(csv.reader([q(':WAV:PRE?')]))
    print('preamble',h)
    n=int(h[2])
    assert h[0]=='2' and 6380000<=n<=10000003 and abs(float(h[4])-5.e-9)<1e-14
    store('preamble2',dict(arm=now,pre=h))
    crc=0
    with Path('current.i16le').open('xb') as out:
        for offset in range(0,n,2000000):
            count=min(2000000,n-offset)
            send(':WAV:DATA? %d,%d'%(offset+1,count))
            hdr=f.read(2)
            assert hdr[:1]==b'#' and hdr[1:2]!=b'0',hdr
            size=int(f.read(int(hdr[1:2])))
            assert size==count*2,(offset,size,count)
            dat=f.read(size);assert len(dat)==size
            assert f.readline().strip()==b''
            out.write(dat);crc=zlib.crc32(dat,crc)
            if offset%10000000==0:print('saved samples',offset+count)
    assert q(':SYST:ERR?').split(',')[0] in ['0','+0']
    store('current',dict(arm=now,done=done,adcSid=sid if go else None,readyAtDone=during,pre=h,crc=crc,N=n,rate=1/float(h[4]),duration=n*float(h[4])))
finally:
    for k in [':WAV:SOUR?',':WAV:FORM?',':WAV:BYT?',':WAV:STR?']:send(k[:-1]+' '+st[k])
    if timebase:
        send(':TIM:RANG '+st[':TIM:RANG?'])
        send(':TIM:POS '+st[':TIM:POS?'])
    assert q('*OPC?')=='1'
    if float(q(':ACQ:SRAT:ANAL?'))==2.e8 and int(q(':ACQ:POIN:ANAL?'))==int(st[':ACQ:POIN:ANAL?']):
        send(':FUNC1:DISP '+st[':FUNC1:DISP?'])
    send(':RUN')
    assert q('*OPC?')=='1'
    time.sleep(.25)
    after=readstate();store('ref2_end',after)
    print('state delta',[(k,st[k],after[k]) for k in st if st[k]!=after[k]])
assert after==st
v=np.memmap('current.i16le',mode='r',dtype='<i2')
print('ok',n,crc,'min max',v.min(),v.max())
