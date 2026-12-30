"""80 GSa/s CH2 AUX. Analyse distinct records with one or two complete RF pulses per record."""
import argparse,csv,json
from pathlib import Path
import numpy as np
from scipy.io import savemat
from rf_timing import estimate,PRI
FS=80000.0
def extract(name,t18,k,pairs):
    obj=json.loads(name.with_suffix('.json').read_text())
    h=next(csv.reader([obj['pre']]))
    x=np.memmap(name.with_suffix('.i16le'),dtype='<i2',mode='r')
    if abs(float(h[4])*80e9-1)>1.e-6 or len(x)!=int(h[2]) or int(h[0])!=2 or 'LSB' not in obj['setup'][':WAV:BYT?']:
        raise ValueError('Unexpected sample format')
    if obj['setup'][':TRIG:EDGE:SOUR?']!='AUX' or obj['setup'][':TIM:REFC?']!='1':
        raise ValueError('Expected AUX and external reference')
    t0=float(h[5])*1e6-float(h[6])/FS
    t1=t0+len(x)/FS
    starts=t18+np.arange(-2,4)*PRI
    width=6000/k
    starts=starts[(starts>=t0)&(starts+width<=t1)]
    if len(starts)!=pairs:raise ValueError((name,'complete pulses',len(starts),'record',t0,t1,'T18',t18))
    n=int(width/.05)
    z=np.empty((pairs,n),complex)
    w=np.hanning(4000)
    for m,start in enumerate(starts):
        b=(start-t0)*FS
        row=x[round(b):round(b)+n*4000].reshape(n,4000)
        if row.max()>=30720 or row.min()<=-32736:
            raise ValueError(str(name)+' saturated, adjust attenuation or scope range')
        for j in range(0,n,80):
            a=(row[j:j+80].astype(float)-float(h[9]))*float(h[7])+float(h[8])
            t=(np.arange(a.size)+j*4000+(round(b)-b)).reshape(a.shape)/FS
            carrier=np.exp((-2j*np.pi)*t*(18000-.5*k*t))
            z[m,j:j+len(a)]=2*np.sum(a*carrier*w,axis=1)/w.sum()
    return z,starts
def stats(paths,source,out,pairs=2):
    if not paths or len({str(p.resolve()).lower() for p in paths})!=len(paths):raise ValueError('distinct records required')
    res=[estimate(p) for p in paths]
    on=np.array([v['fit18'] for v in res]);on=(on-on[0]+PRI/2)%PRI-PRI/2+on[0]
    kfit=-1000*np.array([v['slope'] for v in res])
    t18=float(np.median(on)%PRI)
    k=30.5621768347919 if source=='lo' else float(np.median(kfit))
    records=[extract(p,t18,k,pairs) for p in paths]
    y=np.vstack([v[0] for v in records])
    t=(np.arange(y.shape[1])*4000+1999.5)/FS
    f=18-k*t/1000
    masks=[(f>=14.85)&(f<=17.95),(f>=12.05)&(f<=14.75)]
    db=20*np.log10(abs(y)+1e-16)
    summary=dict(kind=source,records=len(paths),pulses=len(y),T18_us=t18,T18_spread_ns=float(np.ptp(on)*1000),
                 slope_abs_MHz_us=float(np.median(kfit)),chirp_reference=k,PRI_us=PRI,files=[str(p) for p in paths],bands=[])
    for sel in masks+[masks[0]|masks[1]]:
        x=y[:,sel]
        avg=np.sqrt(np.mean(abs(x)**2,axis=0))
        result=dict(freq_GHz=[float(f[sel].min()),float(f[sel].max())],
                    ripple90_dB=float(np.ptp(np.percentile(20*np.log10(avg),[5,95]))),
                    pkpk_dB=float(np.ptp(20*np.log10(avg))),median_dBV=float(np.median(db[:,sel])))
        if pairs==2:
            u=x[1::2];v=x[::2]
            corr=np.sum(u*v.conj(),axis=1)/np.sqrt(np.sum(abs(u)**2,axis=1)*np.sum(abs(v)**2,axis=1))
            ang=np.angle(corr)
            result.update(pair_deg=np.rad2deg(ang).tolist(),pair_abs=abs(corr).tolist(),
                          pair_mean_deg=float(np.angle(np.exp(1j*ang).mean(),deg=True)),
                          pair_circular_sd_deg=float(np.rad2deg(np.sqrt(-2*np.log(min(1.,abs(np.exp(1j*ang).mean())))))))
        summary['bands'].append(result)
    # Only shape estimation removes the acquisition's global delay and carrier phase.
    # Adjacent phase, complex correlation and AUX timing above are never adjusted.
    core=masks[0]|masks[1]
    relative=np.unwrap(np.angle(y[:,core]*y[0,core].conj()),axis=1)
    fits=np.polyfit(f[core],relative.T,1).T
    summary['relative_linear_delay_ps']=(-fits[:,0]*1000/(2*np.pi)).tolist()
    aligned=y*np.exp(-1j*(fits[:,0,None]*f[None,:]+fits[:,1,None]))
    z=aligned.mean(0)
    coherent=abs(z)/np.mean(abs(y),axis=0)
    phase=np.unwrap(np.angle(z[core]))
    linear=np.polyfit(f[core],phase,1)
    residual=np.full(len(f),np.nan)
    residual[core]=phase-np.polyval(linear,f[core])
    residual[~core]=np.angle(z[~core]*np.exp(-1j*np.polyval(linear,f[~core])))
    summary.update(core_phase_rms_deg=float(np.std(np.rad2deg(residual[core]))),
                   shape_coherence_p05=float(np.percentile(coherent[core],5)))
    out.mkdir(exist_ok=False,parents=True)
    (out/'metrics.json').write_text(json.dumps(summary,indent=2),encoding='utf-8')
    np.savetxt(out/'shape.csv',np.c_[f,np.median(db,axis=0),np.rad2deg(residual),coherent],delimiter=',',header='GHz,dBV_peak,residual_deg,shape_coherence',comments='')
    savemat(out/'rf.mat',dict(freqGHz=f,pulseV=y,coherence=coherent,levelDb=np.median(db,axis=0),
                              phaseRad=residual,source=source,T18=t18,referenceK=k,slopeFit=kfit,sourceFiles=np.array(summary['files'],dtype=object)),oned_as='column')
    print(json.dumps({k:v for k,v in summary.items() if k!='files'}))
    return summary
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('kind',choices=['oeo','lo']);ap.add_argument('out',type=Path)
    ap.add_argument('files',type=Path,nargs='+',help='stems of .json and .i16le pairs')
    ap.add_argument('--single',action='store_true',help='only amplitude and timing; adjacent phase unavailable')
    a=ap.parse_args()
    if not a.single and len(a.files)!=5:
        ap.error('Calibration requires five separate records of two consecutive pulses each.')
    stats(a.files,a.kind,a.out,1 if a.single else 2)
