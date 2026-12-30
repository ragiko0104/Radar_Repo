"""Infer first LO delay on the positive-slope IF branch. No instrument I/O."""
import argparse,json,math
from pathlib import Path

def estimate(tx,lo,setting,m=5,target=40,u=152,extra_ns=0):
    if tx['kind']!='oeo' or lo['kind']!='lo':
        raise ValueError('expected OEO, then LO')
    kt,kl=[v['slope_abs_MHz_us'] for v in (tx,lo)]
    if not (30<kt<31 and 30<kl<31 and 0<=setting<=789 and 0<m<100 and 5<target<95 and 0<u<196):
        raise ValueError('Unexpected sweep, geometry or IF')
    tau_us=2*m/299.792458
    offset=(lo['T18_us']-setting+500.52)%1001.04-500.52
    if abs(offset)>2:
        raise ValueError('LO measurement and entered delay disagree; verify plane')
    start=tx['T18_us']+tau_us+extra_ns/1000-offset
    delay=(start+(target+(kl-kt)*u)/kt)%1001.04
    quantized=round(delay*400)/400
    if not 0<=quantized<=789:
        raise ValueError('No in-group delay with margin. Re-phase trigger and remeasure both paths.')
    return dict(two_way_ns=tau_us*1e3,LO_offset_ns=offset*1e3,zero_us=start%1001.04,
                proposed_us=quantized,probe_us=quantized+.1 if quantized<=788.9 else quantized-.1,
                sweep_difference_MHz_per_us=kl-kt,expected_change_per_100ns_MHz=kl*.1,
                resolution_MHz=kl*.0025,extra_path_ns=extra_ns)
def refine(start,f_start,probe,f_probe,target):
    if not all(map(math.isfinite,(start,f_start,probe,f_probe,target))) or abs(start-probe)<.02:
        raise ValueError('Invalid probe')
    slope=(f_probe-f_start)/(probe-start)
    if not 29<abs(slope)<32 or not 5<target<95:raise ValueError('Peak not verified or changes branch')
    q=round(400*(start+(target-f_start)/slope))/400
    if not 0<=q<=789:raise ValueError('Group end margin')
    return dict(slope_MHz_per_us=slope,proposed_us=q,predicted_MHz=f_start+slope*(q-start))
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    sp=ap.add_subparsers(dest='cmd',required=True)
    c=sp.add_parser('coarse')
    c.add_argument('tx',type=Path);c.add_argument('lo',type=Path);c.add_argument('setting',type=float)
    c.add_argument('--metres',type=float,default=5.)
    c.add_argument('--extra-ns',type=float,default=0.)
    r=sp.add_parser('refine')
    r.add_argument('numbers',nargs=4,type=float,metavar='us1_MHz1_us2_MHz2')
    for z in [c,r]:z.add_argument('--target',type=float,default=40.)
    a=ap.parse_args()
    if a.cmd=='coarse':
        result=estimate(json.loads(a.tx.read_text()),json.loads(a.lo.read_text()),a.setting,a.metres,a.target,extra_ns=a.extra_ns)
    else:result=refine(*a.numbers,a.target)
    print(json.dumps(result,indent=2))
