"""Associate measured range/Doppler peaks, with no access to motor settings."""
from pathlib import Path
import argparse
import numpy as np
from scipy import io, ndimage, signal, optimize
from threadpoolctl import threadpool_limits

K = 30e9 / 299792458.0
L0 = 0.50
D = np.arange(.225, 1.151, .025)
OMEGA = 2 * np.pi


def matrix(t, h, orders):
    w = OMEGA * h * np.array(orders)
    a = t[:, None] * w
    return (np.c_[np.ones(len(t)), np.cos(a), np.sin(a)],
            np.c_[np.zeros(len(t)), -w * np.sin(a), w * np.cos(a)] * K)


def axis_fit(t, r, fd, amp):
    if np.median(amp) < 2:
        return 'N', 0., [], np.array([.865]), [0., 0., 0.]

    def initial(h):
        x = matrix(t, h, [1])[0]
        w = np.ones(len(t))
        for _ in range(4):
            res = fd - x @ np.linalg.lstsq(x*w[:, None], fd*w, rcond=None)[0]
            w = 1 / np.hypot(1, res / (1. + .12*np.std(fd)))
        return np.sum(np.hypot(1.4, res))

    grid = np.arange(.32, 2.11, .025)
    h = grid[np.argmin([initial(g) for g in grid])]
    h = optimize.minimize_scalar(initial, bounds=(h-.04, h+.04), method='bounded').x

    def robust(orders):
        x, y = matrix(t, h, orders)
        a = np.vstack((x/.010, y/1.2))
        b = np.r_[r/.010, fd/1.2]
        v = np.linalg.lstsq(a, b, rcond=None)[0]
        for _ in range(14):
            w = np.hypot(1, a @ v - b)**-1
            v = np.linalg.lstsq(a*w[:, None], b*w, rcond=None)[0]
        return v

    # A product of two rotations may have a stronger second than first harmonic.
    if h >= .65:
        lo = h/2
        X = matrix(t,lo,[1,2])[0]
        q = np.linalg.lstsq(X,fd,rcond=None)[0]
        if np.hypot(q[1],q[3]) > .55*np.hypot(q[2],q[4]):
            h = lo
    max_order = min(6, int(.46 / np.median(np.diff(t)) / h))
    if max_order < 3:
        max_order = 3
    coeff = robust(np.arange(1, max_order+1))
    strength = (np.hypot(coeff[1:4], coeff[1+max_order:4+max_order]) *
                np.arange(1, 4) * OMEGA * h * K)
    odd = strength[2] / max(.1, strength[0])
    even = strength[1] / max(.1, strength[0])
    # A constant-rate reversing sweep has odd speed harmonics. Multiplicative
    # modulation of a rotating axis introduces a strong second harmonic.
    if odd > .18 and odd > .42 * even:
        mode, orders = 'W', [1, 3, 5]
    elif even > .35:
        mode, orders = 'B', [1, 2, 4, 6]
    else:
        mode, orders = 'P', [1]
    orders = [i for i in orders if i <= max_order]
    return mode, h, orders, robust(orders), strength


def projection(t, axis):
    mode, g, orders, v, _ = axis
    x, y = matrix(t, g, orders)
    r, fd = x @ v, y @ v
    angle, shift, rate = 0., 0., 0.
    if mode in ('P', 'B'):
        first = complex(v[1], -v[1+len(orders)])
        angle = np.arcsin(min(.6, abs(first)*np.sqrt(2)/L0))
        u = OMEGA*g*t + np.angle(-first)
        z = np.cos(angle)*np.cos(u) - np.sin(angle) + 1j*np.sin(u)
        shift = np.angle(z*np.exp(-1j*u))
        rate = OMEGA*g*(np.imag((-np.cos(angle)*np.sin(u) + 1j*np.cos(u))/z) - 1.)
    c = np.clip(np.cos(angle)/np.sqrt(2) - (r-v[0])/L0, .15, .98)
    s = np.sqrt(1-c*c)
    return r, fd, c, s, shift+np.zeros_like(t), rate+np.zeros_like(t)


def locate(t, peaks, axis, keep):
    r, fd, c, s, shift, rate = projection(t, axis)
    i0 = np.searchsorted(t, peaks[:, 0])
    good = keep[i0] & (peaks[:, 3] > 2) & (abs(peaks[:, 2]) > 8)
    if good.sum() < 10:
        return []
    i = i0[good]
    pk = peaks[good]
    w = np.minimum(pk[:, 3], 7)
    dr = pk[:, 1] - r[i] - D[:, None]*c[i]
    df = pk[:, 2] - fd[i]*(1-D[:, None]/L0) - c[i]*fd[i]*dr/(L0*s[i]**2)
    grid = np.arange(.36, 3.121, .02)
    moment = np.bincount(i,weights=np.tanh(pk[:,2]/28)*np.clip(pk[:,3]-1.9,0,8)**1.5,
                         minlength=len(t))[keep]
    coherent = np.abs(np.exp(-1j*OMEGA*grid[:,None]*t[keep])@(moment-moment.mean()))
    coherent /= max(coherent.max(),1e-8)
    scores, seeds = [], []
    for h in grid:
        den = np.maximum(.9, OMEGA*h+rate[i])
        z = (dr-1j*df/(den*K))/s[i]*np.exp(-1j*(OMEGA*h*t[i]+shift[i]))
        a, b = np.rint(np.array([z.real, z.imag])/.032).astype(int)
        row, col = np.where((a*a+b*b < 65) & (a*a+b*b >= 3))
        q = np.bincount(row*361+(a[row,col]+9)*19+b[row,col]+9, weights=w[col],
                        minlength=len(D)*361).reshape(len(D),19,19)
        q = ndimage.gaussian_filter(q, (.68,.63,.63))
        # Two separated axial locations constrain the apparent rotation.
        band = q.max(axis=(1,2))
        ids = np.stack(np.unravel_index(q.reshape(len(D),-1).argmax(1), (19,19)), 1)
        points = []
        for j in np.argsort(-band):
            p = [D[j], *(ids[j]-9)*[.032,-.032]]
            if band[j] > 0 and all(abs(p[0]-v[0]) > .145 for v in points):
                points.append(p)
            if len(points) >= 5:
                break
        k = np.argmax(band)
        scores.append(band[k]+.65*max(band[np.abs(D-D[k]) > .1], default=0))
        seeds.append(points)
    scores = np.asarray(scores)*(.35+.65*coherent)
    maxima = signal.find_peaks(scores, distance=8)[0]
    return [(grid[k], scores[k], seeds[k]) for k in sorted(maxima, key=lambda j:-scores[j])[:5]]


def design(t, h, axis):
    r, fd, c, s, shift, rate = projection(t, axis)
    u = OMEGA*h*t + shift
    a, b = s*np.cos(u), s*np.sin(u)
    w = K*(OMEGA*h+rate)
    v = c*fd/(L0*s*s)
    return np.c_[c,a,b], np.c_[-fd/L0,v*a-w*b,v*b+w*a], r, fd


def match(P, slot, model, radius=1.):
    """One measured peak per track per frame, no imputation."""
    r, d = model
    dist = ((P[:,1]-r[slot])/.027)**2 + ((P[:,2]-d[slot])/12.)**2
    order = np.argsort(dist)
    take = order[dist[order] < radius*radius]
    _, j = np.unique(slot[take], return_index=True)
    return take[j]


def associate(t, peaks, axis, keep):
    cand = locate(t, peaks, axis, keep)
    slot = np.searchsorted(t, peaks[:,0])
    P = peaks[keep[slot]]
    idx = np.searchsorted(t, P[:,0])
    options = []
    for h, score, points in cand:
        x, y, r, fd = design(t,h,axis)
        tracks = []
        for v in points:
            for width in [1.85,1.5,1.25,1.1,1.0]:
                sel = match(P, idx, (r+x@v, fd+y@v), width)
                j = idx[sel]
                if len(j) < 5:
                    break
                v = np.linalg.lstsq(np.vstack([x[j]/.022, y[j]/10]),
                    np.r_[(P[sel,1]-r[j])/.022,(P[sel,2]-fd[j])/10], rcond=None)[0]
            if (len(j) >= max(5,keep.sum()*.12) and .04 < np.linalg.norm(v[1:]) < .26
                    and .15 < v[0] < 1.21):
                weight = np.minimum(2., (P[sel,3]/4)**1.6).sum()
                tracks.append((weight, v, P[sel]))
        best = []
        for tr in sorted(tracks,key=lambda a:-a[0]):
            if all(abs(a[1][0]-tr[1][0])>.14 for a in best):
                best.append(tr)
            if len(best)==2:
                break
        if best:
            options.append((score, h, best))
    if not options:
        return 0., np.empty((0,3)), np.empty((0,5)), 0.
    options.sort(key=lambda q:-q[0])
    score, h, best = options[0]
    best.sort(key=lambda q:q[1][0])
    pairs = np.vstack([np.c_[p,np.full(len(p),k+1)] for k,(_,v,p) in enumerate(best)])
    # Drop ambiguous matches if two arcs would claim one measurement.
    _, index, count = np.unique(pairs[:,:3],axis=0,return_index=True,return_counts=True)
    pairs = pairs[np.sort(index[count==1])]
    return h, np.vstack([v for w,v,p in best]), pairs, (options[1][0]/score if len(options)>1 else 0.)


def prepare(path, dst, cutoff):
    obs = io.loadmat(path, simplify_cells=True)['observed']
    t, r, y, amp = [obs[k] for k in ['t','r','dopplerHz','amp']]
    p = np.array([[tt,*q] for tt,z in zip(t,obs['peaks']) for q in np.asarray(z).reshape(-1,3)]).reshape(-1,4)
    keep = t < cutoff
    axis = axis_fit(t[keep],r[keep],y[keep],amp[keep])
    mode, g, orders, v, harmonics = axis
    h, body, pairs, alt = associate(t,p,axis,keep)
    io.savemat(dst/path.name,dict(t=t,r=r,fd=y,amp=amp,peaks=p,train=keep,mode=mode,
        g=g,orders=np.asarray(orders,dtype=float),v=v,h=h,body=body,pairs=pairs,
        harmonics=harmonics,alt=alt,lever0=L0),oned_as='column')
    print(path.stem[-6:],mode,'%.4f %.3f'%(g,h),np.round(harmonics,1),len(pairs),
          np.round(body[:,0],3),np.round(np.linalg.norm(body[:,1:],axis=1),3),'%.2f'%alt,flush=True)


def run(folder,output,cutoff):
    folder,output=folder.resolve(),output.resolve()
    if output == folder or folder in output.parents:
        raise ValueError('Use a new directory outside the measured inputs')
    inputs=sorted(folder.glob('*.mat'))
    if not inputs:
        raise FileNotFoundError(folder)
    output.mkdir(parents=True, exist_ok=False)
    with threadpool_limits(limits=1):
        for path in inputs:
            prepare(path,output,cutoff)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--cutoff',type=float,default=np.inf)
    a=parser.parse_args()
    run(a.folder,a.output,a.cutoff)
