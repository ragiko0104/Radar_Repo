"""Read verified 200 MSa/s archives. Extract common 115–189 us gates without instrument I/O."""
import argparse,json,zlib
from pathlib import Path
import numpy as np
from scipy.fft import rfft
from scipy.io import savemat
from scipy.ndimage import median_filter
from scipy.signal import savgol_filter
from scipy.signal import find_peaks

PRI=.00100104
def require(condition,msg):
    if not condition:raise ValueError(msg)
def codes(path,size,crc):
    x=np.memmap(path,mode='r',dtype='<i2')
    require(x.size==size and zlib.crc32(x)==crc,'archive length/CRC')
    return x
def voltage(h):
    require(int(h[0])==2 and abs(float(h[4])-5e-9)<1e-14,'scope must use WORD at 200 MSa/s')
    return 1000*float(h[7]),1000*(float(h[8])-float(h[7])*float(h[9]))
def track_grid(x,n,origin,period,info):
    # Only ADC sample indices and RF edges enter the fit. No intermediate trigger tags.
    b=np.arange(n)*period+origin*200
    offsets=[];scores=[]
    for center in (.71,105.42):
        base=np.rint(b).astype('i8')+round(center*200)
        require(base.min()>400 and base.max()+400<len(x),'edge outside recording')
        y=x[base[:,None]+np.arange(-400,400)].astype('f')
        u=y[0]
        cc=np.fft.irfft(np.fft.rfft(y)*np.fft.rfft(u).conj())
        j=cc.argmax(1);i=np.arange(n)
        l,m,r=cc[i,j-1],cc[i,j],cc[i,(j+1)%800]
        lag=(j+400)%800-400+.5*(r-l)/(2*m-l-r+1e-12)
        scores.append(m/(np.linalg.norm(u)*np.linalg.norm(y,axis=1)+1.e-12))
        offsets.append(lag+np.rint(b)-b)
    fit=savgol_filter(median_filter(np.mean(offsets,axis=0),7,mode='nearest'),min(101,n-1),2)
    info['edge_min_correlation']=float(np.min(scores))
    info['edge_max_error_samples']=float(np.max(abs(np.asarray(offsets)-fit)))
    info['edge_timing_ok']=bool(np.min(scores)>.7 and info['edge_max_error_samples']<1.)
    if info['edge_timing_ok']:
        b+=fit
        slope,intercept=np.polyfit(np.arange(n),b,1)
        info.update(period_samples=float(slope),period_us_at_nominal_rate=float(slope/200),
                    linear_residual_max_samples=float(np.max(abs(b-(np.arange(n)*slope+intercept)))))
    else:
        info['warning']='ADC onset or seam not verified. Nominal gates for diagnostics only.'
    return b

def fixed_grid(x,origin,info):
    # Roughly 4 us template of the strong seam, with +/- 6 us margin on the grid.
    from scipy.signal import correlate
    require(0<=origin<=789,'logical delay')
    nominal=200208.
    max_start=len(x)-(origin+197.1)*200
    n0=int(np.floor(max_start/nominal))+1
    require(n0>=32,'no complete CPI')
    idx=np.unique(np.r_[np.arange(0,n0,16),n0-1])
    center=round((origin+105.42)*200)
    margin=1200
    u=x[center-400:center+400].astype('d')
    require(np.std(u)>0,'missing reference transient')
    shifts=[]
    for i in idx:
        m=center+round(nominal*i)
        a=x[m-400-margin:m+400+margin].astype('d')
        require(len(a)==800+2*margin,'no complete search interval')
        cc=correlate(a,u,mode='valid',method='fft')
        shifts.append(cc.argmax()-margin)
    shifts=np.array(shifts)
    sel=abs(shifts)<margin-2
    for _ in range(3):
        require(sel.sum()>=.85*len(idx),'lost transient anchors')
        coef=np.polyfit(idx[sel],shifts[sel],1)
        sel=abs(shifts-np.polyval(coef,idx))<4
    period=nominal+coef[0]
    require(abs(coef[0])<.22 and abs(coef[1])<5 and sel.mean()>=.95,'unreliable time base')
    pulses=int(np.floor(max_start/period))+1
    n=pulses//32*32
    info.update(complete_pulses=pulses,unused_complete_pulses=pulses-n,initial_period_samples=float(period),
                anchor_fraction=float(sel.mean()),grid_source='ADC seam and pulse onset only')
    return track_grid(x,n,origin,period,info)

def acquire(kind,root,origin):
    info={}
    if kind=='segments':
        meta=json.loads((root/'metadata.json').read_text())
        h=meta['heads'][0];n=meta['count'];size=int(h[2])
        require(not meta.get('errors') and n%32==0 and len(meta['heads'])==n and meta['samples']==size*n,'segment count')
        require(all(z[2:5]==h[2:5] and z[6:10]==h[6:10] for z in meta['heads']),'scope settings changed')
        ts=np.loadtxt(root/'times.csv',delimiter=',',skiprows=1)
        require(len(ts)==n and np.all(ts[:,3]==size) and np.array_equal(ts[:,0],np.arange(1,n+1)),'timing rows')
        sample_time=ts[:,1]+ts[:,2]*1e-6
        delta=(sample_time-sample_time[0]-np.arange(n)*PRI)*2e8
        require(np.max(abs(np.diff(ts[:,1])-PRI))<2e-9 and max(abs(delta))<.1,'nonuniform sample grid')
        x=codes(root/'word.i16le',meta['samples'],meta['crc'])
        require(len({zlib.crc32(y) for y in x.reshape(n,size)})==n,'duplicate segment')
        require(0<=origin and origin+189*200<size,'origin is zero-based sample within segment')
        b=origin+np.arange(n)*size-delta
        coef=voltage(h)
    elif kind=='continuous':
        meta=json.loads(root.with_suffix('.json').read_text())
        h=meta['pre'];coef=voltage(h)
        x=codes(root.with_suffix('.i16le'),meta['N'],meta['crc'])
        left=(float(h[5])-float(h[4])*float(h[6]))*1e6
        start=(origin-left)*200
        require(start>=0 and start+189*200<=len(x),'no complete gate')
        n=min(32,1+int((len(x)-start-189*200)//200208))
        info.update(adcSid=meta.get("adcSid"),readyAtDone=meta.get("readyAtDone"))
        b=start+np.arange(n)*200208
    else:
        meta=json.loads((root/'capture.json').read_text(encoding='utf-8-sig'))
        x=codes(root/'adc.i16le',meta['samples'],meta['crc32'])
        require(meta['readback'] and meta['mode'] in (0,2) and meta['delay']==0 and not meta['out_of_order'] and
                meta['last_seq']-meta['first_seq']+1==meta['packets'],'UDP metadata')
        events=np.atleast_2d(np.loadtxt(root/'events.csv',skiprows=1,delimiter=',',dtype=np.int64))
        info.update(session=int(meta['session']),capture_mode=meta['mode'])
        if meta['mode']==0:
            require(meta['span']==len(x) and events.shape==(1,5) and
                    list(events[0,[0,2,3,4]])==[0,0,1,0],'expected one accepted C14 edge')
            b=fixed_grid(x,origin,info)
        else:
            require(meta['span']==6406656,'group length')
            frames=round(len(x)/6406656);n=frames*32
            require(0<=origin<=789 and frames>=1 and abs(len(x)-frames*6406656)<10000 and events[-1,2]==len(x),'span')
            require(np.all(events[:,0]==np.arange(len(events))) and np.all(events[:,1]-events[0,1]==events[:,2]) and
                    np.all(events[:,2]==events[:,4]) and list(events[:,3])==[1]+[4]*(len(events)-2)+[12],'invalid marker')
            ids=np.rint(events[:,2]*frames/len(x)).astype(int)
            require(np.all(np.diff(ids)>0) and np.max(abs(events[:,2]-ids*len(x)/frames))<45,'marker drift')
            info['session']=int(meta['session'])
            info['missing_group_tags']=np.setdiff1d(np.arange(frames+1),ids).tolist()
            b=track_grid(x,n,origin,len(x)/n,info)
        coef=(1.,0.)
    return x,b,coef,info

def process(kind,root,origin,out,low,high,reference):
    require(0<low<high<99 and high-low<=5,'choose an IF band of at most 5 MHz')
    x,b,(gain,bias),info=acquire(kind,root,origin)
    ix=np.rint(b).astype('i8')
    require(ix.min()>=0 and ix.max()+189*200<=len(x),'truncated')
    bins=np.arange(round(high*800),round(low*800)-1,-1)
    if reference is not None:require(0<reference<99,'reference')
    f=bins/800.;freq=np.arange(20001)/200
    z=np.empty((len(b),len(f)),np.complex64)
    v=np.empty(len(b),complex)
    w=np.hanning(14800)
    curves=np.zeros((2,len(freq)));rms=[];clipping=[]
    for i in range(0,len(b),32):
        h=slice(i,i+32);frac=b[h]-ix[h]
        for j,start in enumerate([12,115]):
            y=x[ix[h,None]+start*200+np.arange(14800)]
            clipping.append(np.count_nonzero((y<=-32736)|(y>=30720)) if kind!='adc' else np.count_nonzero(abs(y.astype(float))>=32760))
            u=y.astype(float)*gain+bias
            spec=rfft(u*w,n=160000,axis=1,workers=3)*(2/w.sum())
            curves[j]+=np.sum(abs(spec[:,::4])**2,axis=0)
            if j==1:
                rms.extend(np.std(u,axis=1))
                z[h]=spec[:,bins]*np.exp(2j*np.pi*frac[:,None]*f/200)
                if reference is not None:
                    v[h]=(u*w)@np.exp(-2j*np.pi*reference*np.arange(14800)/200)*2/w.sum()*np.exp(2j*np.pi*frac*reference/200)
    curves=np.sqrt(curves/len(b))
    bands=[]
    for y in curves:
        use=(freq>=low)&(freq<=high)
        bg=np.median(y[(freq>=5)&(freq<=95)])
        ii=find_peaks(y)[0];ii=ii[use[ii]]
        top=ii[np.argsort(-y[ii])[:6]]
        bands.append(dict(floor=float(bg),peaks_MHz=freq[top].tolist(),dB_above_floor=(20*np.log10(y[top]/max(bg,1e-12))).tolist()))
    info.update(source=str(root),kind=kind,origin=origin,unit='ADC' if kind=='adc' else 'mV',pulses=len(b),whole_CPI=len(b)//32,
                rms_median=float(np.median(rms)),clipped_by_gate=[int(sum(clipping[j::2])) for j in range(2)],gates=bands)
    if reference is not None:
        count=len(v)//32
        if count:
            a=v[:count*32].reshape(count,32)
            ratio=abs(a.sum(1))/np.maximum(abs(a).sum(1),1.e-18)
            loss=-20*np.log10(np.clip(ratio,1.e-12,1))
            info.update(reference_cpi_loss_median_dB=float(np.median(loss)),reference_cpi_loss_max_dB=float(np.max(loss)))
        strength=float(np.percentile(abs(v),5)/max(bands[1]['floor'],1e-12))
        info.update(reference_MHz=reference,reference_p05_floor_ratio=strength,reference_phase_step_sd_deg=float(np.angle(v[1:]*v[:-1].conj(),deg=True).std()))
    out.mkdir(exist_ok=False,parents=True)
    (out/'health.json').write_text(json.dumps(info,indent=2),encoding='utf8')
    print(json.dumps(info))
    np.savetxt(out/'spectra.csv',np.c_[freq,curves.T],delimiter=',',comments='',header='MHz,early,late')
    if reference is not None:
        require(info.get('edge_timing_ok',True),'Timing not verified. See health.json and spectra.csv.')
        require(info['clipped_by_gate'][1]==0 and strength>=3 and len(b)%32==0,'weak ref, saturation or partial CPI; diagnostics only')
        savemat(out/'input.mat',dict(z=z,ref=v,refMHz=reference,fMHz=f,tSec=np.arange(len(b))*PRI,priSec=PRI,unit=info['unit']),oned_as='column')
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('kind',choices=['segments','continuous','adc'])
    ap.add_argument('root',type=Path);ap.add_argument('out',type=Path)
    ap.add_argument('--origin',type=float,required=True,help='segments: zero-based sample. ADC / continuous: programmed LO delay in us')
    ap.add_argument('--band',nargs=2,type=float,default=[38.4,41.1]);ap.add_argument('--ref',type=float)
    a=ap.parse_args();process(a.kind,a.root,a.origin,a.out,*a.band,a.ref)
