"""利用静态回波估计脉内误差。只读离线 ADC 归档，保留原始脉冲时序和相位参考。"""
import numpy as np
from scipy import fft,signal,io,ndimage
from pathlib import Path
import json,sys
from echo import acquire
from threadpoolctl import threadpool_limits
threadpool_limits(3)
train=2000
width=39264
def read_raw(root):
    base=root.parent/'oeo_full_20261226_2319'/'adc'
    parent=Path(json.loads((base/'taper_extraction.json').read_text())['baseline'])
    meta=json.loads((parent/'health.json').read_text())
    x,b,coef,info=acquire('adc',Path(meta['source']),meta['origin'])
    p=io.loadmat(base/'taper'/'input.mat',simplify_cells=True)
    assert info['session']==261226200055 and info['edge_timing_ok'] and len(b)==5024 and p['refMHz']==39.065
    ix=np.rint(b).astype('i8')
    assert ix[0]>=2000 and ix[-1]+42000<=len(x)
    return x,ix,b-ix,p

def extract(root):
    x,ix,frac,p=read_raw(root)
    ref=p['ref']
    ph=np.conj(ref/abs(ref))
    # 频域移位至 40 MHz 零频，带通 35–45 MHz。脉内时间从 −10 us 开始。
    f=40+fft.fftfreq(2200,.1)
    k=np.rint(f*220).astype(int)
    g=np.fft.ifftshift(signal.windows.tukey(len(k),.20))
    b=np.empty((len(ix),2200),'c8')
    for j in range(0,len(b),64):
        a=slice(j,j+64)
        y=x[ix[a,None]+np.arange(-2000,42000)].astype('f')
        z=fft.rfft(y,axis=1,workers=4)[:,k]
        z*=g[None,:]*np.exp(2j*np.pi*frac[a,None]*f/200)*ph[a,None]
        b[a]=fft.ifft(z,axis=1,workers=4)*.1
    assert np.isfinite(b).all()
    np.save(root/'complex.npy',b)
    print('ADC',b.shape)
    np.savez(root/'static.npz',train=b[:train].mean(0,dtype='c16'),test=b[train:].mean(0,dtype='c16'),
             rms=np.std(b[:train],axis=0),t=np.arange(2200)/10-10)

def unit(x):
    return x/np.maximum(abs(x),1e-8)

def track(y,t):
    # 14 us 短窗只引导滤波器。密集的复平均数据决定实际相位。
    times=np.r_[np.arange(9,97),np.arange(116,189)]
    v=y[((times+10)*10)[:,None]+np.arange(-70,70)]*np.hanning(140)
    f=np.arange(3880,3946)*.01
    z=np.abs(fft.fft(v,1000)[:,np.rint((f-40)*100).astype(int)])
    ridge=f[z.argmax(1)]
    freq=np.interp(t,times,ndimage.gaussian_filter1d(ridge,.8))
    ph=np.exp(2j*np.pi*np.cumsum(freq-40)/10)
    return freq,ph

def isolate(y,t,ph,delta,band):
    osc=ph*np.exp(2j*np.pi*delta*t)
    out=np.zeros_like(y)
    fir=signal.firwin(321,band,fs=10,window=('kaiser',5))
    for left,right in [(2,103),(108.5,195.5)]:
        j=(t>=left)&(t<=right)
        out[j]=signal.fftconvolve(y/osc*j,fir,mode='same')[j]*osc[j]
    return out

def project(data,g,f):
    # 频率栅格与 200 MSa/s 下 160000 点 FFT 一致，移除截取起点的相位差。
    k=np.rint((f-40)*800).astype(int)
    z=np.empty((len(data),len(f)),dtype='c8')
    shift=np.exp(2j*np.pi*f*10.71)
    for i in range(0,len(data),128):
        sl=slice(i,i+128)
        z[sl]=fft.fft(data[sl]*g,8000,axis=1,workers=4)[:,k]*shift/np.abs(g).sum()
    return z

def calibrate(root):
    h=np.load(root/'static.npz')
    t=h['t']
    y=h['train']
    b=np.load(root/'complex.npy',mmap_mode='r')
    p=io.loadmat(root.parent/'oeo_full_20261226_2319'/'adc'/'taper'/'input.mat',simplify_cells=True)
    freq,ph=track(y,t)
    r=isolate(y,t,ph,0,.155)
    other=isolate(y,t,ph,.95,.14)
    a=abs(r)
    raw=np.sin(np.clip(np.minimum(t-.71,197.03-t)/9.816,0,1)*np.pi/2)**2
    def rise(x):
        return np.sin(np.clip(x,0,1)*np.pi/2)**2
    guard=raw*rise((t-2)/3)*rise((195.5-t)/3)*rise(np.maximum(103-t,t-108.5)/1.5)
    phase=np.conj(unit(r))*np.exp(2j*np.pi*(-.935)*t)
    cross=np.conj(unit(other))*np.exp(2j*np.pi*.017*t)
    # 保留参考的常数线性项，固定到 39.065 MHz。整个录波只用一条固定系数。
    # 正则逆滤波，最弱处不做无限增益的幅度反演。
    def inverse(lam):
        return 1000*a/(a*a+lam*lam)
    gains=dict(raw=raw,mask=guard,phase=guard*phase,equal=guard*phase*inverse(100),
               mild=guard*phase*inverse(220),other=guard*cross)
    params=dict(t=t,guide=freq,train=y,test=h['test'],main=r,witness=other,
                mainTest=isolate(h['test'],t,ph,0,.155),
                witnessTest=isolate(h['test'],t,ph,.95,.14),
                gain=inverse(100),phaseCorr=phase,**{'g_'+k:v for k,v in gains.items()})
    np.savez(root/'weights.npz',**params)
    f=p['fMHz']
    q=p['z']*unit(p['ref']).conj()[:,None]
    # 留出段各自统计静态峰，输出两组互相分开的窄带与宽背景。
    fw=np.arange(30720,32961)/800
    summary={'fMHz':fw}
    for key,g in gains.items():
        z=project(b,g,f)
        if key=='raw':
            v=z-q
            err=np.linalg.norm(v-v.mean(0))/np.linalg.norm(q-q.mean(0))
            assert err<.001
            print('DDC rel rms discrepancy',err)
            z=q
        print(key,'weight max',float(abs(g).max()),flush=True)
        assert np.isfinite(z).all()
        io.savemat(root/(key+'_profile.mat'),dict(z=z,fMHz=f,refMHz=p['refMHz'],priSec=p['priSec']),oned_as='column')
        summary[key]=project(h['test'][None,:],g,fw)[0]
    np.savez(root/'spectra.npz',**summary)

if __name__=='__main__':
    root=Path(sys.argv[1])
    if '--cached' not in sys.argv:
        extract(root)
    calibrate(root)