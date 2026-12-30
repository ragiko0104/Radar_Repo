import time, socket, json, datetime, csv
from pathlib import Path
import sys
if __name__ != '__main__': raise ImportError('Run as a script only')
if not __debug__ or len(sys.argv) not in (3,4) or sys.argv[1]!='--live':
    raise SystemExit('RF CH2, 80 GSa/s, 1 ms AUX. Usage: scope_rf.py --live file_stem [left_position_seconds]')
sys.argv.pop(1)
name=sys.argv[1]
pos=float(sys.argv[2]) if len(sys.argv)>2 else None
assert name.replace('_','').isalnum()
s = socket.create_connection(('192.168.1.4',5025),4)
s.settimeout(18)
f = s.makefile('rb')
def send(cmd):
    s.sendall((cmd+'\n').encode('ascii'))
def query(cmd):
    send(cmd)
    val=f.readline().decode('ascii','replace').strip()
    if not val:
        raise RuntimeError(cmd)
    return val
def check():
    err=query(':SYST:ERR?')
    assert int(err.split(',')[0])==0,err
def queries(seq):
    return {q:query(q) for q in seq.split('|')}
def save():
    Path(name+'.json').write_text(json.dumps(data,indent=2))
assert all(not Path(name+suffix).exists() for suffix in ['.json','.i16le','.i16le.part'])
assert 'DSOZ592A,MY61380101' in query('*IDN?')
before=queries('*IDN?|:SYST:HEAD?|:TRIG:MODE?|:TRIG:SWEEP?|:TRIG:EDGE:SOUR?|:TRIG:EDGE:SLOP?|:TRIG:LEV? AUX|:TIM:RANG?|:TIM:REF?|:TIM:POS?|:ACQ:MODE?|:ACQ:AVER?|:ACQ:SRAT:ANAL?|:ACQ:POIN:ANAL?|:CHAN1:DISP?|:CHAN1:RANG?|:CHAN1:OFFS?|:CHAN2:DISP?|:SYST:ERR?|:TIM:REFC?|:RSTATE?|:WAV:SOUR?|:WAV:FORM?|:WAV:BYT?|:WAV:STR?|:CHAN1:SCAL?|:CHAN1:INP?|:CHAN1:PROB?|:CHAN2:RANG?|:CHAN2:SCAL?|:CHAN2:OFFS?|:CHAN2:PROB?|:CHAN2:INP?')
data={'before':before}
print(name,'before',before)
save()
assert before[':SYST:HEAD?']=='0' and before[':TRIG:EDGE:SOUR?']=='AUX' and before[':TRIG:EDGE:SLOP?']=='NEG'
assert before[':TRIG:SWEEP?']=='TRIG' and before[':TIM:REFC?']=='1'
assert before[':ACQ:MODE?']=='RTIM' and before[':ACQ:AVER?']=='0' and before[':CHAN2:DISP?']=='1'
assert query(':FUNC1:DISP?')=='0' and query(':FUNC2:DISP?')=='0' and before[':SYST:ERR?']=='0'
assert before[':CHAN2:INP?']=='DC50'
assert float(before[':ACQ:SRAT:ANAL?'])==80e9 and float(before[':TIM:RANG?'])==.001
assert abs(float(before[':TRIG:LEV? AUX'])-.4)<.01
check()
try:
    send(':STOP')
    assert int(query('*OPC?'))==1

    if pos is not None:
        assert before[':TIM:REF?']=='LEFT' and query(':ACQ:POIN:AUTO?')=='0'
        assert -0.0003<pos<0.0011
        send(':ACQ:POIN:ANAL 100000000')
        send(':TIM:POS %.12g'%pos)
        check()
        assert int(query(':ACQ:POIN:ANAL?'))>=99000000
        assert float(query(':ACQ:SRAT:ANAL?'))==80e9
    send(':WAV:SOUR CHAN2')
    send(':WAV:FORM WORD')
    send(':WAV:BYT LSBF')
    send(':WAV:STR OFF')
    check()
    data['setup']=queries(':TRIG:SWE?|:TRIG:MODE?|:TRIG:EDGE:SOUR?|:TRIG:EDGE:SLOP?|:TRIG:LEV? AUX|:TIM:REFC?|:WAV:SOUR?|:WAV:FORM?|:WAV:BYT?')
    data['position']=query(':TIM:POS?')
    assert data['setup'][':TRIG:SWE?'].startswith('TRIG') and data['setup'][':WAV:SOUR?']=='CHAN2'
    assert data['setup'][':WAV:BYT?'].startswith('LSB')
    query(':ADER?')
    query(':PDER?')
    t=time.monotonic()
    data['host_start']=datetime.datetime.now().astimezone().isoformat()
    send(':SINGLE')
    assert int(query('*OPC?'))==1
    for cmd in [':ADER?',':PDER?']:
        while int(query(cmd))!=1:
            if time.monotonic()-t>15:
                raise TimeoutError(cmd)
            time.sleep(.015)
        data[cmd]=time.monotonic()-t
        print(cmd,data[cmd])
    data['host_done']=datetime.datetime.now().astimezone().isoformat()
    check()
    data['pre']=pre=query(':WAV:PRE?')
    print('Single acquired:',pre)
    save()
    a=next(csv.reader([pre]))
    n=int(float(a[2]))
    assert int(a[0])==2 and (79000000 if pos is None else 99000000)<=n<=103000000 and abs(float(a[4])*80e9-1)<1e-6
    with open(name+'.i16le.part','xb') as out:
        for i in range(0,n,4000000):
            k=min(4000000,n-i)
            send(':WAV:DATA? %d,%d'%(i+1,k))
            h=f.read(2)
            assert h[:1]==b'#' and int(h[1:2])>0,h
            size=int(f.read(int(h[1:2])))
            assert size==2*k,(size,k)
            chunk=f.read(size)
            assert len(chunk)==size
            end=f.read(1)
            if end==b'\r': end=f.read(1)
            assert end==b'\n'
            out.write(chunk)

    check()
    assert Path(name+'.i16le.part').stat().st_size==2*n
    Path(name+'.i16le.part').rename(name+'.i16le')
    data['saved_samples']=n
    print('SAVED',n,time.monotonic()-t)
finally:
    send(':STOP')
    for q in [':WAV:SOUR?',':WAV:FORM?',':WAV:BYT?',':WAV:STR?']:
        send(q[:-1]+' '+before[q])
    if pos is not None:
        send(':TIM:POS '+before[':TIM:POS?'])
        send(':ACQ:POIN:ANAL '+before[':ACQ:POIN:ANAL?'])
    if before[':RSTATE?']=='RUN':
        send(':RUN')
    time.sleep(.25)
    data['after']=queries(':RSTATE?|:TIM:POS?|:ACQ:POIN:ANAL?|:TRIG:SWE?|:TRIG:EDGE:SOUR?|:TRIG:EDGE:SLOP?|:TIM:REFC?|:TIM:RANG?|:ACQ:SRAT:ANAL?|:CHAN1:RANG?|:CHAN2:RANG?|:CHAN2:OFFS?|:CHAN2:DISP?|:CHAN1:DISP?|:SYST:ERR?')
    print('Panel:',data['after'])
    save()
    assert all(before[k]==data['after'][k] for k in data['after'] if k in before),data['after']
    f.close()
    s.close()
