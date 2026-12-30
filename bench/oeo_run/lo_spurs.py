"""Measure simultaneous up-sweeping LO images at 18 and 14.8 GHz against the main descending chirp."""
from pathlib import Path
import argparse,csv,json
import numpy as np
K=6000/196.32125
FS=80000.
SEAM=3200/K
def rf(path,t18):
    d=json.loads(path.with_suffix('.json').read_text('utf8'))
    h=next(csv.reader([d['pre']]))
    x=np.memmap(path.with_suffix('.i16le'),mode='r',dtype='<i2')
    if abs(float(h[4])*80e9-1)>1.e-6 or len(x)!=int(h[2]) or int(h[0])!=2 or 'LSB' not in d['setup'][':WAV:BYT?']:
        raise ValueError('Expected 80 GSa/s CH2 raw')
    origin=(t18-float(h[5])*1e6)*FS+float(h[6])
    origin+=np.ceil(-origin/(1001.04*FS))*(1001.04*FS)
    if origin+196.32*FS>len(x):raise ValueError('No full pulse')
    def read(t,width):
        i=round(origin+t*FS); n=2*round(width*FS/2)
        y=x[i-n//2:i+n//2]
        if len(y)!=n or y.max()>=30720 or y.min()<=-32736:raise ValueError('Truncated or clipped')
        w=np.hanning(n)
        v=(y.astype('d')-float(h[9]))*float(h[7])+float(h[8])
        return (np.arange(n)-n//2)/FS,2*(v-np.mean(v))*w/w.sum(),(i-origin)/FS
    bands=[]
    for edge,offset,center in [('start',1,18000),('before',-1,14800),('after',1,14800)]:
        for sep in [30,35,39,40,41,45,50,60,70,80,90]:
            tmid=(0 if edge=='start' else SEAM)+offset*sep/(2*K)
            t,y,ti=read(tmid,.24)
            f=18000-ti*K
            fm=2*center-f
            def c(fc,k):
                phase=(fc*t+.5*k*t**2)*(-2j*np.pi)
                return abs(y@np.exp(phase))
            a=c(f,-K)
            b=c(fm,K)
            noise=np.median([c(fm+offset*df,K) for df in (18,27,36,45)])
            bands.append([path.name,edge,sep,ti,f,fm,20*np.log10(b/a),20*np.log10(noise/a),a,b])
    trend=[]
    for pos in np.arange(-2,2.001,.01):
        t,y,ti=read(SEAM+pos,.05)
        ph=(-2j*np.pi)*((18000-ti*K)*t-.5*K*t**2)
        trend.append(abs(y@np.exp(ph)))
    return bands,np.array(trend)
def analyze(paths,t18,dest):
    results=[rf(p,t18) for p in paths]
    rows=sum((r[0] for r in results),[])
    traces=np.stack([r[1] for r in results])
    off=np.arange(-2,2.001,.01)
    rms=np.sqrt(np.mean(traces**2,axis=0))
    profile=20*np.log10(rms/np.median(rms[abs(off)>=1]))
    lo=int(np.argmin(profile))
    dip=profile<-3
    left=right=lo
    while left>0 and dip[left-1]:left-=1
    while right+1<len(dip) and dip[right+1]:right+=1
    report=dict(T18_us=t18,seam_us=SEAM,records=len(paths),min_dB=float(profile[lo]),
        min_offset_us=float(off[lo]),width_below_minus3_us=float((right-left+1)*.01 if dip[lo] else 0),
        median_dBc={})
    for k in ['start','before','after']:
        for fc in [39,40,41,50]:
            z=np.asarray([r[6:8] for r in rows if r[1]==k and r[2]==fc])
            report['median_dBc'][k+str(fc)]=dict(image=float(np.median(z[:,0])),control=float(np.median(z[:,1])))
    dest.mkdir(parents=True,exist_ok=False)
    with (dest/'images.csv').open('x',newline='') as f:
        w=csv.writer(f)
        w.writerow(['record','edge','separation_MHz','time_us','main_MHz','image_MHz','image_dBc','control_dBc','main_V','image_V'])
        w.writerows(rows)
    np.savetxt(dest/'seam.csv',np.c_[off,profile,traces.T],delimiter=',',header='offset_us,main_dB,'+','.join(p.name+'_V' for p in paths),comments='')
    (dest/'summary.json').write_text(json.dumps(report,indent=2),encoding='utf8')
    print(json.dumps(report))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('out',type=Path);p.add_argument('stems',type=Path,nargs='+')
    p.add_argument('--t18',type=float,required=True)
    a=p.parse_args()
    analyze(a.stems,a.t18,a.out)
