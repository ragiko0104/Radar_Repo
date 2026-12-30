"""Estimate the AUX-referenced descending 18 to 12 GHz crossing times across a possible PRI wrap."""
import json,csv,sys
from pathlib import Path
import numpy as np
from scipy import fft
PRI=1001.04
def estimate(name):
    name=str(name)
    data=json.loads(Path(name+'.json').read_text())
    a=next(csv.reader([data['pre']]))
    fs=1e-6/float(a[4]); t0=(float(a[5])-float(a[6])*float(a[4]))*1e6
    v=np.memmap(name+'.i16le',dtype='<i2',mode='r')
    assert len(v)==int(a[2]) and abs(fs-80000)<.01
    b=round(fs*.1);n=len(v)//b
    w=np.hanning(b).astype('f')
    t=t0+(np.arange(n)+.5)*b/fs
    P=np.empty((n,801),'f')
    for i in range(0,n,160):
        x=v[i*b:min(i+160,n)*b].reshape(-1,b)*w
        P[i:i+len(x)]=abs(fft.rfft(x,axis=1,workers=3)[:,1100:1901])**2
    P*=2*(1000*float(a[7]))**2/(b*np.sum(w*w))
    base=np.quantile(P,.5,axis=0)/np.log(2)
    k=P.argmax(axis=1).clip(1,799)
    aa,bb,cc=np.log(P[np.arange(n)[:,None],k[:,None]+np.arange(-1,2)]+1e-25).T
    f=11+.01*(k+np.clip(.5*(aa-cc)/(aa+cc-2*bb+1e-15),-.5,.5))
    sn=10*np.log10(P[np.arange(n),k]/(base[k]+1e-25))
    good=(sn>13)&(f>12.02)&(f<17.98)
    t18=(t+(f-18)/.0305621768)%PRI
    h,edges=np.histogram(t18[good],bins=5000,range=(0,PRI))
    est=edges[h.argmax()]+.1
    unwrapped=(t-est+PRI/2)%PRI-PRI/2+est
    valid=good&(abs((t18-est+PRI/2)%PRI-PRI/2)<1.2)
    for tol in [.06,.025,.014]:
        assert valid.sum()>300,'no confirmed down sweep'
        slope,org=np.polyfit(unwrapped[valid],f[valid],1)
        valid=good&(abs(f-slope*unwrapped-org)<tol)
    slope,org=np.polyfit(unwrapped[valid],f[valid],1)
    fit18,fit12=(np.array([18.,12.])-org)/slope
    print(name,'trigger origin',round(t0,5),'range',v.min(),v.max(),'usable',valid.sum(),
        'slope MHz/us',round(slope*1000,5),'AUX crossing us',round(fit18%PRI,6),round(fit12%PRI,6),
        'width',round(fit12-fit18,5),'resid MHz p95',round(np.percentile(abs(f[valid]-slope*unwrapped[valid]-org),95)*1e3,3))
    assert -.0308<slope<-.0303 and np.ptp(f[valid])>5.1 and valid.sum()>300
    return dict(t=t,f=f,sn=sn,valid=valid,power=P[:,100:700].sum(1),fit18=fit18%PRI,fit12=fit12%PRI,slope=slope)
