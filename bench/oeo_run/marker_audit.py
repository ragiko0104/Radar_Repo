"""Offline check of Raw ADC modes 0 and 2. Separate C14 events, UDP delivery and signal statistics."""
from pathlib import Path
import argparse,csv,re,json
import numpy as np
from scipy.io import loadmat

def readlog(path):
    b=path.read_bytes()
    return b.decode('utf-16' if b.startswith(b'\xff\xfe') else 'utf-8-sig',errors='replace')
def audit(rx,folder,mat=None):
    info=json.loads((rx/'capture.json').read_text(encoding='utf-8-sig'))
    if info['mode']==0:
        end=[s for s in readlog(rx.parent/'board.log').splitlines() if s.startswith('FINISH ')][-1]
        v={k:int(z) for k,z in re.findall(r'(\w+) (\d+)',end)}
        e=np.atleast_2d(np.loadtxt(rx/'events.csv',delimiter=',',skiprows=1,dtype='i8'))
        host=re.search(r'PASS packets=(\d+)',readlog(rx.parent/'rx.out'))
        ok=bool(host and v['sid']==info['session'] and info['samples']==info['span']==v['samples']==v['span_in']
            and v['events']==v['accepted']==1 and v['mode_in']==v['delay_in']==info['delay']==0
            and v['submitted']==v['mac_frames']==1 and v['status']&0xfffff87b==0x30
            and info['packets']==int(host[1])==info['last_seq']-info['first_seq']+1 and info['readback']
            and not any(v[k] for k in ('tx_cdc_drops','tx_input_errors','tx_aborted','rejected','gaps'))
            and info['out_of_order']==0 and info['crc32']==v['crc'] and e.shape==(1,5)
            and list(e[0,[0,2,3,4]])==[0,0,1,0])
        result=dict(session=info['session'],mode=0,events=len(e),samples=info['samples'],
            board_host_consistent=ok,raw_present=(rx/'adc.i16le').is_file())
        folder.mkdir(exist_ok=False,parents=True)
        (folder/'audit.json').write_text(json.dumps(result,indent=2))
        print(result)
        return result
    if info['mode']!=2 or info['span']!=6406656:raise ValueError('32-PRI stream required')
    e=np.atleast_2d(np.loadtxt(rx/'events.csv',delimiter=',',skiprows=1,dtype='i8'))
    frames=round(info['samples']/6406656)
    if frames<3 or abs(info['samples']-frames*6406656)>10000:raise ValueError('unexpected stream length')
    ng=np.arange(frames+1)
    groups=np.rint(e[:,2]*frames/info['samples']).astype(int)
    if not (len(e)>=3 and groups[0]==0 and groups[-1]==frames and np.all(np.diff(groups)>0)):
        raise ValueError('Extra or ambiguous edges, inspect raw event table')
    missing=np.setdiff1d(ng,groups)
    # Fit a free intercept/slope to the majority of markers. A trigger can itself be late.
    dev=e[:,2]-groups*info['samples']/frames
    good=np.ones(len(e),bool)
    for i in range(4):
        ab=np.polyfit(groups[good],dev[good],1)
        err=dev-np.polyval(ab,groups)
        good=abs(err-np.median(err))<=3
        if good.sum()<max(3,.6*len(e)):raise ValueError('No dominant time base')
    residual=np.full(frames+1,np.nan)
    residual[groups]=err
    board=readlog(rx.parent/'board.log')
    finish=[s for s in board.splitlines() if s.startswith('FINISH ')][-1]
    v={k:int(z) for k,z in re.findall(r'(\w+) (\d+)',finish)}
    rxlog=readlog(rx.parent/'rx.out')
    host=re.search(r'PASS packets=(\d+)',rxlog)
    ok=bool(v['sid']==info['session'] and v['samples']==info['samples']==e[-1,2] and v['events']==len(e)
        and host and int(host[1])==info['packets']==info['last_seq']-info['first_seq']+1
        and info['readback'] and info['crc32']==v['crc'] and info['out_of_order']==0 and v['gaps']==0
        and not v['status']&0xfffff840 and v['status']&0x30==0x30
        and not (v['tx_cdc_drops'] or v['tx_input_errors'] or v['tx_aborted'])
        and np.array_equal(e[:,0],np.arange(len(e))) and np.all(e[:,1]-e[0,1]==e[:,2])
        and np.all(e[:,2]==e[:,4]) and list(e[:,3])==[1]+[4]*(len(e)-2)+[12])
    state=np.full(frames+1,'normal',dtype='<U8')
    state[missing]='missing'
    state[groups[~good]]='outlier'
    result=dict(session=info['session'],frames=frames,expected=frames+1,board=v['events'],host=len(e),
        missing=missing.tolist(),outliers=groups[~good].tolist(),time_error_ns=np.round(err[~good]*5,2).tolist(),
        board_host_consistent=ok,udp_packets=info['packets'],gaps=v['gaps'],crc32=info['crc32'],
        sample_delta=info['samples']-frames*6406656,period_samples=float(info['samples']/frames+ab[0]),
        raw_present=(rx/'adc.i16le').is_file())
    if mat:
        d=loadmat(mat,variable_names=['ref','refMHz'],simplify_cells=True)
        h=json.loads((mat.parent/'health.json').read_text('utf8'))
        if h['session']!=info['session'] or not h['edge_timing_ok']:raise ValueError('Incompatible reference')
        z=d['ref'].reshape(frames,32)
        loss=-20*np.log10(np.clip(abs(z.sum(1))/abs(z).sum(1),1.e-12,1))
        level=20*np.log10(abs(z).mean(1)/np.median(abs(z).mean(1)))
        result['refMHz']=float(d['refMHz'])
        result['by_start']={}
        for label in ['normal','missing','outlier']:
            ii=state[:-1]==label
            if ii.any():result['by_start'][label]=dict(count=int(ii.sum()),loss_median_dB=float(np.median(loss[ii])),
                loss_worst_dB=float(max(loss[ii])),level_median_dB=float(np.median(level[ii])))
    folder.mkdir(exist_ok=False,parents=True)
    (folder/'audit.json').write_text(json.dumps(result,indent=2),encoding='utf8')
    with (folder/'markers.csv').open('x',newline='') as f:
        writer=csv.writer(f);writer.writerow(['boundary','state','residual_ns'])
        for i in ng:writer.writerow([i,state[i],round(5*residual[i],3)])
    print(info['session'],frames,len(e),len(missing),sum(~good),ok)
    return result
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('rx',type=Path);p.add_argument('folder',type=Path);p.add_argument('--mat',type=Path)
    args=p.parse_args()
    r=audit(args.rx,args.folder,args.mat)
    if not r['board_host_consistent']:raise SystemExit('Transport or board consistency fault')
