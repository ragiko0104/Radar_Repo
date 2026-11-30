"""Peak matching and half-power widths on the original image grid."""
import numpy as np
from scipy import ndimage
from scipy.optimize import linear_sum_assignment
from scipy.spatial.distance import cdist

RADIUS=.08
DB_CUTOFF=-15
CM_LIMIT=5.0


def candidates(a,x,y):
    high=ndimage.maximum_filter(a,size=(5,5))
    ii,jj=np.where((a==high)&(a>=a.max()*10**(DB_CUTOFF/20)))
    order=np.argsort(-a[ii,jj],kind='stable'); hits=[]
    for k in order:
        i,j=ii[k],jj[k]
        if any(abs(x[i]-x[i0])<.065 and abs(y[j]-y[j0])<.035 for i0,j0 in hits): continue
        hits.append((i,j))
        if len(hits)==100: break
    return np.array(hits,dtype=int)


def associate(truth,centers,offset):
    dist=cdist(truth+offset,centers)
    # One dummy per truth; a lost match costs more than all allowed displacements combined.
    miss=10.; cost=np.c_[np.where(dist<=RADIUS,dist,2*miss),np.full((len(truth),len(truth)),miss)]
    rows,cols=linear_sum_assignment(cost)
    return {r:c for r,c in zip(rows,cols) if c<len(centers) and dist[r,c]<=RADIUS}


def halfwidth(axis,amp,idx):
    power=np.square(amp.astype(float)); threshold=power[idx]*0.5
    lo=np.flatnonzero(power[:idx]<threshold);hi=np.flatnonzero(power[idx+1:]<threshold)
    if not len(lo) or not len(hi):return np.nan
    l=lo[-1];r=idx+1+hi[0]
    xl=axis[l]+(axis[l+1]-axis[l])*(threshold-power[l])/(power[l+1]-power[l])
    xr=axis[r-1]+(axis[r]-axis[r-1])*(threshold-power[r-1])/(power[r]-power[r-1])
    return 100*(xr-xl)


def score(truth,centers,ij,x,y,a,shift,ids,name,mode,frame):
    pairs=associate(truth,centers,shift);records=[]
    for i in range(len(truth)):
        r={'model':name,'prior':mode,'frame':frame,'point':i+1,'component':ids[i],'matched':i in pairs,
           'x_truth_m':truth[i,0],'y_truth_m':truth[i,1],'shift_x_m':shift[0],'shift_r_m':shift[1]}
        if i in pairs:
            u,v=ij[pairs[i]]
            wx=halfwidth(x,a[:,v],u);wy=halfwidth(y,a[u,:],v)
            r.update(x_peak_m=x[u],r_peak_m=y[v],az_width_cm=wx,range_width_cm=wy,
                     relative_db=20*np.log10(a[u,v]/a.max()),loc_cm=100*np.linalg.norm(centers[pairs[i]]-truth[i]-shift),
                     both_widths_pass=bool(wx<CM_LIMIT and wy<CM_LIMIT))
        else:r.update(both_widths_pass=False)
        records.append(r)
    return records
