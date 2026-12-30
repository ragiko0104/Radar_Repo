"""Build full, seam-masked and rear gate inputs using the exact same phase reference and pulses."""
from pathlib import Path
import argparse,json
import numpy as np
from scipy.io import loadmat,savemat
from scipy.fft import rfft
from echo import acquire,require
def extract(baseline,dest,taper_only=False):
    h=json.loads((baseline/'health.json').read_text(encoding='utf8'))
    kind=h['kind']
    old=loadmat(baseline/'input.mat',simplify_cells=True)
    x,b,(gain,offset),info=acquire(kind,Path(h['source']),h['origin'])
    n=len(b)
    require(n==h['pulses']==len(old['ref']) and n%32==0 and info.get('edge_timing_ok',True),'Invalid source timing')
    ix=np.rint(b).astype('i8')
    start=142
    width=round(196.32125*200)
    require(ix.min()>=0 and ix.max()+start+width<=len(x),'truncated pulse')
    if kind=='segments':
        require(h['origin']+start+width<=len(x)/n,'segment truncation')
    f=old['fMHz']
    bins=np.rint(f*800).astype(int)
    t=(np.arange(width)+start)/200
    w=np.hanning(width)
    mask=.5-.5*np.cos(np.pi*np.clip((np.abs(t-105.42)-2.5)/1.5,0,1))
    gates={'full':w,'masked':w*mask}
    from scipy.signal.windows import tukey
    if not taper_only:gates['taper']=tukey(width,alpha=.10)
    else:gates={'taper':tukey(width,alpha=.10)}
    data={k:np.empty((n,len(f)),np.complex64) for k in gates}
    clips={k:0 for k in ['head','seam','tail','other']}
    counts={k:0 for k in clips}
    windows=[t<5,abs(t-105.42)<=2.5,t>192,(t>=5)&(t<=192)&(abs(t-105.42)>2.5)]
    for i in range(0,n,32):
        sl=slice(i,i+32)
        y=x[ix[sl,None]+start+np.arange(width)]
        sat=((y<=-32736)|(y>=30720)) if kind!='adc' else (abs(y.astype('i4'))>=32760)
        for k,sel in zip(clips,windows):
            clips[k]+=int(sat[:,sel].sum());counts[k]+=int(sat[:,sel].any(1).sum())
        y=y.astype('d')*gain+offset
        corr=np.exp(2j*np.pi*(b[sl]-ix[sl])[:,None]*f/200)
        for key,g in gates.items():
            z=rfft(y*g,n=160000,axis=1,workers=6)[:,bins]
            data[key][sl]=z*corr*(2/g.sum())
    dest.mkdir(exist_ok=taper_only,parents=True)
    for key in list(gates)+([] if taper_only else ['rear']):
        q=dest/key;q.mkdir()
        obj={k:old[k] for k in ['ref','refMHz','fMHz','tSec','priSec','unit']}
        obj['z']=old['z'] if key=='rear' else data[key]
        savemat(q/'input.mat',obj,oned_as='column')
    detail=dict(baseline=str(baseline),kind=kind,start_us=start/200,width_samples=width,unit=h['unit'],
        clipped_samples=clips,clipped_pulses=counts,pulses=n,ref_MHz=h['reference_MHz'])
    (dest/('taper_extraction.json' if taper_only else 'extraction.json')).write_text(json.dumps(detail,indent=2))
    print(detail)
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('baseline',type=Path)
    ap.add_argument('dest',type=Path)
    ap.add_argument('--taper-only',action='store_true')
    a=ap.parse_args()
    extract(a.baseline,a.dest,a.taper_only)


