import socket,sys,time,json,datetime
from pathlib import Path
def connect_scope():
    global s,f
    if not __debug__: raise RuntimeError('Do not run with -O')
    s=socket.create_connection(('192.168.1.4',5025),4)
    s.settimeout(8)
    f=s.makefile('rb')
    assert 'DSOZ592A,MY61380101' in q('*IDN?')
    return s,f
def send(cmd):s.sendall((cmd+'\n').encode())
def q(cmd):
    send(cmd)
    ans=f.readline().decode().strip()
    assert ans,cmd
    return ans
def apply(cmd):
    send(cmd)
    assert q('*OPC?')=='1'
    er=q(':SYST:ERR?')
    print(cmd,er)
    assert er.split(',')[0] in ('0','+0'),cmd
def show(keys):
    out={k:q(k) for k in keys.split('|')}
    print(out)
    return out
