"""Collect CH1 segments only. Never access the AWG or either FPGA. Restore the RTIM panel after each test."""
import sys
if __name__ != '__main__' or not __debug__ or len(sys.argv)!=7 or sys.argv[1]!='--live':
    raise SystemExit('scope_segments.py --live newtag count width_us pos_us trigger_volts')
sys.argv.pop(1)
import scope_io as d
import time,csv,datetime,zlib,json,socket
import numpy as np
from pathlib import Path
tag=sys.argv[1];N=int(sys.argv[2])
dur=float(sys.argv[3]);pos=float(sys.argv[4]);lev=float(sys.argv[5])
assert N in (32,2016) and dur==200 and lev<0 and -199.9<pos<-196
assert tag.isalnum() and 1<N<=2048 and 74<=dur<=240 and N*dur*200<99e6
assert -.2<lev<.2
target=Path(tag)
target.mkdir()
def save(name,x): (target/(name+'.json')).write_text(json.dumps(x,indent=2))
def query(cmd): return d.q(cmd)
def check():
    er=query(':SYST:ERR?')
    assert er.split(',')[0] in ('+0','0'),er
def setc(cmd):
    d.send(cmd)
    assert query('*OPC?')=='1'
    check()
    print(cmd,'ok')
def reconnect():
    try:d.f.close();d.s.close()
    except Exception:pass
    d.s=socket.create_connection(('192.168.1.4',5025),5)
    d.s.settimeout(12);d.f=d.s.makefile('rb')
    assert 'DSOZ592A,MY61380101' in query('*IDN?')
def snapshot():
    return {key:query(key) for key in [":RSTATE?",":ACQ:SRAT:ANAL?",":ACQ:SRAT:ANAL:AUTO?",":ACQ:POIN:ANAL?",":ACQ:POIN:AUTO?",":TIM:RANG?",":TIM:POS?",":TIM:REF?",":TIM:REFC?",":TRIG:EDGE:SOUR?",":TRIG:EDGE:SLOP?",":TRIG:LEV? AUX",":TRIG:SWE?",":CHAN1:DISP?",":CHAN1:RANG?",":CHAN1:OFFS?",":CHAN1:INP?",":CHAN2:DISP?",":ACQ:AVER?",":ACQ:MODE?",":FUNC1:DISP?",":FUNC2:DISP?",":FUNC1:FFT:FREQ?",":FUNC1:FFT:SPAN?",":FUNC1:FFT:WIND?",":WAV:SOUR?",":WAV:FORM?",":WAV:BYT?",":WAV:STR?",":SYST:ERR?"] if key!=':SYST:ERR?'}|{key:query(key) for key in [':TRIG:LEV? CHAN1',':TRIG:HOLD?',':SYST:ERR?']}
def restore(st):
    d.send(':STOP')
    assert query('*OPC?')=='1'
    for k in range(10):
        e=query(':SYST:ERR?')
        if e.split(',')[0] in ['0','+0']:break
        print('before restore',e)
    for cmd in (':ACQ:MODE RTIM',':TRIG:EDGE:SOUR CHAN1',':TRIG:LEV CHAN1,'+st[':TRIG:LEV? CHAN1'],
        ':TRIG:EDGE:SOUR AUX',':TRIG:EDGE:SLOP NEG',':TRIG:LEV AUX,'+st[':TRIG:LEV? AUX'],':TRIG:HOLD '+st[':TRIG:HOLD?'],
        ':CHAN2:DISP '+st[':CHAN2:DISP?'],':ACQ:SRAT:ANAL:AUTO OFF',':ACQ:SRAT:ANAL 2E8',':TIM:RANG '+st[':TIM:RANG?'],':TIM:POS '+st[':TIM:POS?']):
        d.send(cmd)
    for cmd in [':WAV:SOUR?',':WAV:FORM?',':WAV:BYT?',':WAV:STR?']:d.send(cmd[:-1]+' '+st[cmd])
    assert query('*OPC?')=='1'
    if query(':ACQ:MODE?')=='RTIM' and int(query(':ACQ:POIN:ANAL?'))==int(st[':ACQ:POIN:ANAL?']) and float(query(':ACQ:SRAT:ANAL?'))==2.e8:
        d.send(':FUNC1:DISP '+st[':FUNC1:DISP?'])
    d.send(':RUN')
    assert query('*OPC?')=='1'
    time.sleep(.3)
    a=snapshot();save('restored',a)
    delta={k:(st[k],a[k]) for k in st if a[k]!=st[k]}
    print('restored',a[':RSTATE?'],a[':ACQ:MODE?'],a[':FUNC1:DISP?'],'deltas',delta)
    assert not delta,delta
d.connect_scope()
st=snapshot();save('original',st)
assert st[':RSTATE?']=='RUN' and st[':TIM:REF?']=='LEFT' and st[':CHAN1:DISP?']=='1'
assert st[':ACQ:SRAT:ANAL:AUTO?']=='0' and float(st[':ACQ:SRAT:ANAL?'])==2e8 and st[':ACQ:POIN:AUTO?']=='1'
assert st[':ACQ:AVER?']=='0' and st[':ACQ:MODE?']=='RTIM' and st[':TIM:REFC?']=='1'
assert st[':TRIG:EDGE:SOUR?']=='AUX' and st[':TRIG:EDGE:SLOP?']=='NEG' and st[':TRIG:SWE?']=='TRIG'
assert st[':FUNC2:DISP?']=='0' and st[':SYST:ERR?']=='0'
assert float(st[':TIM:RANG?'])==.001 and st[':CHAN1:INP?']=='DC50' and float(st[':CHAN1:RANG?'])>=.2
d.s.settimeout(12)
try:
    for cm in [':STOP',':FUNC1:DISP OFF',':CHAN2:DISP OFF',':TIM:RANG %.12g'%(dur*1e-6),':TIM:POS %.12g'%(pos*1e-6),
               ':TRIG:EDGE:SOUR CHAN1',':TRIG:EDGE:SLOP '+('NEG' if lev<0 else 'POS'),':TRIG:LEV CHAN1,%.6f'%lev,':TRIG:HOLD 3.00E-4',
               ':ACQ:MODE SEGM',':ACQ:SRAT:ANAL 200E6',':ACQ:SEGM:COUN %d'%N,':TIM:RANG %.12g'%(dur*1e-6),':TIM:POS %.12g'%(pos*1e-6),
               ':WAV:SOUR CHAN1',':WAV:FORM WORD',':WAV:BYT LSBF',':WAV:STR OFF',':WAV:SEGM:ALL OFF']:setc(cm)
    now=snapshot()
    now[':ACQ:SEGM:COUN?']=query(':ACQ:SEGM:COUN?')
    save('setup',now)
    print('setup',now)
    assert now[':ACQ:MODE?'].startswith('SEGM') and int(now[':ACQ:SEGM:COUN?'])==N
    assert float(now[':ACQ:SRAT:ANAL?'])==2.e8 and float(now[':TIM:REFC?'])==1
    assert float(now[':TIM:RANG?'])*1e6>=dur-.1 and abs(float(now[':TIM:POS?'])*1e6-pos)<.1
    assert now[':TRIG:EDGE:SOUR?']=='CHAN1' and abs(float(now[':TRIG:LEV? CHAN1'])-lev)<.01 and now[':TRIG:SWE?']=='TRIG'
    assert now[':FUNC1:DISP?']=='0' and now[':SYST:ERR?']=='0'
    query(':ADER?');query(':PDER?');t=time.perf_counter()
    begin=datetime.datetime.now().isoformat()
    d.send(':SINGLE')
    assert query('*OPC?')=='1'
    for cmd in (':ADER?',':PDER?'):
        while int(query(cmd))!=1:
            if time.perf_counter()-t>10: raise TimeoutError(cmd)
            time.sleep(.025)
    aTime=time.perf_counter()-t
    check()
    print('ACQUIRED',N,begin,aTime)
    time.sleep(.8)
    errors=[]
    def inspect(label,j):
        for k in range(6):
            er=query(':SYST:ERR?')
            if er in ['0','+0']:break
            errors.append((label,j,er))
            if len(errors)<10: print('WARNING',label,j,er)
        if j<3:print('Step',label,j,'current',len(errors))
    try:
        print('count',query(':WAV:SEGM:COUN?'))
        inspect('count',0)
        print('index',query(':ACQ:SEGM:IND?'))
        inspect('index',0)
    except (TimeoutError,OSError):
        reconnect()
        inspect('reconnected',0)
    heads=[];crc=0;ts=[];orig=[];total=0
    with (target/'word.i16le').open('xb') as out, (target/'times.csv').open('x') as timefile:
        print('segment,tag_s,t0_us,points,low,high',file=timefile)
        for j in range(1,N+1):
            d.send(':ACQ:SEGM:IND %d'%j)
            if j<=3 or j%128==0 or j==N:
                assert query('*OPC?')=='1'
                inspect('setIndex',j)
                actual=query(':ACQ:SEGM:IND?')
                print('index readback',j,actual)
                inspect('getIndex',j)
                assert int(actual)==j
            tm=float(query(':WAV:SEGM:TTAG?'))
            if j<=3:inspect('tag',j)
            h=next(csv.reader([query(':WAV:PRE?')]))
            if j<=3:inspect('preamble',j)
            n=int(h[2])
            assert int(h[0])==2 and dur*200-4<=n<=dur*200+32 and abs(float(h[4])-5e-9)<1e-14,(n,h)
            if heads: assert h[2]==heads[0][2] and h[7:10]==heads[0][7:10]
            d.send(':WAV:DATA?')
            hdr=d.f.read(2);assert hdr[:1]==b'#' and int(hdr[1:2])>0,hdr
            size=int(d.f.read(int(hdr[1:2])))
            assert size==2*n,(size,n)
            bb=d.f.read(size);assert len(bb)==size and d.f.readline().strip()==b''
            out.write(bb);crc=zlib.crc32(bb,crc);total+=n
            heads.append(h)
            if j<=3:inspect('data',j)
            if ts and tm<=ts[-1]:print('TS BAD',tm,ts[-1]);raise ValueError('Nonmonotonic tag')
            ts.append(tm)
            origin=(float(h[5])-float(h[4])*float(h[6]))*1e6
            orig.append(origin)
            u=np.frombuffer(bb,dtype='<i2')
            print('%d,%.16g,%.16g,%d,%d,%d'%(j,tm,origin,n,u.min(),u.max()),file=timefile,flush=True)
            if j<=2 or j==N or j%128==0:
                print('segment',j,n,tm,origin, 'elapsed',round(time.perf_counter()-t,3))
                inspect('block',j)
    elapsed=time.perf_counter()-t
    save('metadata',dict(errors=errors,count=N,time=begin,acqElapsed=aTime,totalElapsed=elapsed,crc=crc,samples=total,heads=heads))
    print('intervals us:',np.percentile(np.diff(ts)*1e6,[0,10,50,90,100]))
    print('data',total,crc)
    assert not errors and max(abs(np.diff(ts)-.00100104))<2.e-9
    check()
except Exception as ex:
    print('ERROR:',repr(ex))
    if isinstance(ex,(OSError,TimeoutError)): reconnect()
    raise
finally:
    try:restore(st)
    except (TimeoutError,OSError):
        reconnect();restore(st)
