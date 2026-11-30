"""Summarize the one-CPI replay, using the recorded producer and device timestamps."""
from pathlib import Path
import json
import numpy as np
import pandas as pd

here=Path(__file__).resolve().parent
run=here/'one_cpi'
from image_metrics import candidates, score

def status():
    text=(run/'status.txt').read_text(encoding='utf-8-sig').splitlines()
    if text[-1]!='PASS':
        raise ValueError('Incomplete timing run: '+text[-1])
    return dict(s.split('=',1) for s in text if '=' in s)

s=status()
c=pd.read_csv(run/'cpi.csv').iloc[0]
adc=pd.read_csv(run/'adc.csv')
b=pd.read_csv(run/'batches.csv')
hz=int(s['frequency'])
assert len(b)==120 and (b.batch==np.arange(1,121)).all()
assert len(adc)==12000 and (adc.chunk==np.arange(1,12001)).all()
assert (np.diff(adc.qpc)>0).all() and (np.diff(b.bp_end_qpc)>0).all()
assert int(s['overwritten_chunks'])==0 and int(s['produced_chunks'])==len(adc)
assert int(c.frontend_batches)==120 and int(c.bp_blocks)==120
release=adc.qpc.to_numpy()[99::100]
start=b.front_start_qpc.to_numpy()
finish=b.front_end_qpc.to_numpy()
back=b.bp_end_qpc.to_numpy()
assert (start>=release).all() and (finish>=start).all() and (back>=finish).all()
ms=lambda ticks:np.asarray(ticks,dtype=float)*1000/hz
tail_front=float(ms(finish[-1]-release[-1]));tail_bp=float(ms(back[-1]-finish[-1]))
assert abs(tail_front-c.front_tail_ms)<.01
overhead_after_bp=float(c.post_ms-tail_front-tail_bp-c.d2h_ms)
assert -.001<overhead_after_bp<1
adc_ms=12000+float(adc.late_ms.iloc[-1])
assert abs(adc_ms+c.post_ms-c.completed_wall_ms)<.01
overhead_after_bp=round(overhead_after_bp,4) if abs(overhead_after_bp)>0.00005 else 0.0
results=dict(device=s['device'],cpis=1,images=10,grid=[601,601],shape_counts={'regular':8,'service':1,'compact':1},
    rate_MB_s=4800/(adc_ms/1000),duration_to_last_ADC_ms=adc_ms,
    adc_origin_to_images_ms=float(c.completed_wall_ms),post_ms=float(c.post_ms),front_tail_ms=tail_front,
    last_front_done_to_last_bp_done_ms=tail_bp,d2h_ms=float(c.d2h_ms),tail_coordination_ms=overhead_after_bp,
    total_front_ms=float(c.front_work_ms),total_bp_including_fit_ms=float(c.bp_work_including_fit_ms),
    total_prior_fit_ms=float(c.fit_ms),total_active_ms=float(c.front_work_ms+c.bp_work_including_fit_ms+c.d2h_ms),
    adc_lateness_p95_ms=float(adc.late_ms.quantile(.95)),adc_lateness_max_ms=float(adc.late_ms.max()),
    max_start_wait_ms=float(ms(start-release).max()),front_pending_at_last_sample=int((finish>release[-1]).sum()),
    bp_pending_at_last_sample=int((back>release[-1]).sum()),
    front_batch_p50_ms=float(np.median(ms(finish-start))),front_batch_p95_ms=float(np.percentile(ms(finish-start),95)),
    bp_blocks=int(c.bp_blocks),frontend_batches=int(c.frontend_batches),adc_chunks=len(adc),overwritten_chunks=int(s['overwritten_chunks']))
rows=pd.read_csv(here/'phantom_points.csv')
x=np.arange(-300,301)*.006;y=np.arange(-300,301)*.004
im=np.fromfile(run/'image_1.bin','<c8')
assert im.size==601*601*10
im=im.reshape(10,601,601).transpose(0,2,1)
assert np.isfinite(im).all()
qy=[]
for t,img in enumerate(im,1):
    a=abs(img);assert a.max()>0
    truth=rows[rows.target==t];ij=candidates(a,x,y)
    centers=np.c_[x[ij[:,0]],y[ij[:,1]]]
    detail=pd.DataFrame(score(truth[['x_m','r_m']].to_numpy(),centers,ij,x,y,a,np.zeros(2),truth.point.to_numpy(),truth['shape'].iloc[0],'PRIOR','native'))
    matched=detail[detail.matched]
    qy.append(dict(target=t,shape=truth['shape'].iloc[0],points=len(truth),matched=int(detail.matched.sum()),both_widths_pass=int(detail.both_widths_pass.sum()),
        max_az_width_cm=float(matched.az_width_cm.max()) if len(matched) else np.nan,
        max_range_width_cm=float(matched.range_width_cm.max()) if len(matched) else np.nan))
quality=pd.DataFrame(qy)
quality.to_csv(here/'image_checks.csv',index=False,encoding='utf-8-sig')
results.update(points=int(quality.points.sum()),matched=int(quality.matched.sum()),quality_pass_points=int(quality.both_widths_pass.sum()),
               quality_pass_images=int((quality.both_widths_pass==quality.points).sum()),output_bytes=(run/'image_1.bin').stat().st_size)
(here/'timing_summary.json').write_text(json.dumps(results,indent=2,allow_nan=False),encoding='utf-8')
print(json.dumps(results,indent=2));print(quality.to_string(index=False))
