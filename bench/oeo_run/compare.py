"""Compare IF signatures by contrast in dB; do not compare ADC counts directly with mV."""
from pathlib import Path
import argparse,json
import numpy as np

def read(run):
    h=json.loads((run/'health.json').read_text(encoding='utf-8'))
    v=np.loadtxt(run/'spectra.csv',delimiter=',',skiprows=1)
    return h,v[:,0],v[:,1:]
def compare(scope,adc,freqs,half=.035):
    hs,f,s=read(scope)
    ha,g,a=read(adc)
    if hs['kind']!='continuous' or ha['kind']!='adc' or not np.array_equal(f,g):
        raise ValueError('expected scope and ADC with matching acquisition gates')
    if abs(hs['origin']-ha['origin'])>1.e-6:
        raise ValueError('LO delay mismatch')
    rows=[]
    for j in (0,1):
        for fc in freqs:
            if not 5<fc<95:raise ValueError('Expected 5–95 MHz')
            row={'gate_us':[12,115][j],'nominal_MHz':fc}
            for y,tag in [(s[:,j],'scope'),(a[:,j],'adc')]:
                near=np.flatnonzero(abs(f-fc)<=half)
                k=near[np.argmax(y[near])]
                floor=np.median(y[(f>=5)&(f<=95)])
                row[tag+'_MHz']=float(f[k])
                row[tag+'_over_floor_dB']=float(20*np.log10(max(y[k],1e-18)/max(floor,1e-18)))
            row['delta_kHz']=round((row['adc_MHz']-row['scope_MHz'])*1000,4)
            rows.append(row)
    return {'adc_edge_timing_ok':ha.get('edge_timing_ok'),'same_session_request':bool(hs.get('adcSid') and hs.get('adcSid')==ha.get('session')),
            'ready_file_at_scope_done':hs.get('readyAtDone'),'rows':rows}
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('scope',type=Path);ap.add_argument('adc',type=Path)
    ap.add_argument('MHz',type=float,nargs='+')
    args=ap.parse_args();print(json.dumps(compare(args.scope,args.adc,args.MHz),indent=2))
