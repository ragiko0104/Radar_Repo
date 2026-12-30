"""Four-window ISAR comparison on identical CPIs, linear amplitudes and phase history."""
from pathlib import Path
import argparse,json
import numpy as np
from scipy.io import loadmat
from PIL import Image,ImageDraw,ImageSequence
from render import txt,legend,axes,heat,vertical,pos,rgb,lut,bg,fg,line,muted,aqua,orange,pane,yellow
def compare(root,label,roi):
    names=['full','masked','taper','rear']
    modes=['phase_only','mean_removed']
    cubes={}
    for mode in modes:
        for name in names:
            q=loadmat(root/name/(mode+'.mat'),simplify_cells=True)
            z=q['magnitude'].transpose(2,0,1)
            if not cubes:
                t=q['tSec'];fd=q['dopplerHz'];f=q['freqMHz'];rr=q['rangeM']
                pri=q['priSec'];unit=q['unit'];ref=q['refMHz'];zero=q['zeroMHz']
                use=abs(fd)<=175;dd=fd[use]
            assert all(np.array_equal(q[a],b) for a,b in [('tSec',t),('dopplerHz',fd),('freqMHz',f),('rangeM',rr),('refMHz',ref)])
            cubes[mode,name]=z[:,use,:]
    roi_ix=(f>=roi[0])&(f<=roi[1])
    assert roi_ix.sum()>=10
    stats={}
    def shape(a):return a[:,abs(dd)<=150][:,:,roi_ix].reshape(len(t),-1).astype('d')
    for mode in modes:
        m={}
        full=shape(cubes[mode,'full'])
        for name in names:
            mag=cubes[mode,name]
            v=shape(mag)
            u=v-v.mean(1,keepdims=True)
            w=full-full.mean(1,keepdims=True)
            cor=(u*w).sum(1)/np.sqrt((u*u).sum(1)*(w*w).sum(1))
            pk=v.max(1)
            contrast=20*np.log10(pk/np.maximum(np.median(v,axis=1),1e-12))
            lines=v-v.mean(0)
            lag=[]
            for k in range(1,len(t)*3//4):
                aa=lines[:-k];bb=lines[k:]
                lag.append(float((aa*bb).sum()/np.sqrt(np.sum(aa*aa)*np.sum(bb*bb))))
            pk_i=v.argmax(1)
            pk_f=f[roi_ix][pk_i%roi_ix.sum()]
            pk_d=dd[abs(dd)<=150][pk_i//roi_ix.sum()]
            np.savetxt(root/(name+'_'+mode+'.csv'),np.c_[t,pk,pk_f,pk_d,contrast,cor],delimiter=',',
              header='time_s,peak,peak_MHz,peak_Hz,peak_to_median_dB,correlation_to_full',comments='')
            m[name]=dict(maximum=float(mag.max()),roi_peak_median=float(np.median(pk)),contrast_dB=float(np.median(contrast)),
               corr_full_median=float(np.median(cor)),corr_full_p05=float(np.percentile(cor,5)),
               lag={str(k):round(lag[k-1],5) for k in (16,21,31) if k<=len(lag)})
        stats[mode]=m
    (root/'four.json').write_text(json.dumps(dict(roiMHz=list(roi),unit=unit,stats=stats),indent=2))
    print(root.name,stats)
    W,H=1740,876
    xx=[90,505,920,1335];yy=[181,547];ww=356;hh=224
    im=Image.new('RGB',(W,H),bg);d=ImageDraw.Draw(im)
    txt(d,32,33,label,23,fg,bold=True)
    txt(d,32,73,'共同校相 %.5f MHz    /    32 脉冲每帧    /    方位 Hann 窗    /    4 倍慢放    /    每格全程峰值为 0 dB'%ref,16,muted)
    legend(d,im,1452,73,172,-20,0)
    d.line([32,99,W-32,99],fill=line)
    xt=np.linspace(f[-1],f[0],5)
    for j,x in enumerate(xx):
        txt(d,x+ww/2,124,['全段  /  Hann','全段 Hann  /  屏蔽换路','全段  /  Tukey 10%','后段  /  115–189 µs'][j],19,[orange,aqua,yellow,fg][j],'mm',bold=True)
        for i,y in enumerate(yy):
            for a in np.arange(np.ceil(rr[0]/.25),np.floor(rr[-1]/.25)+1)*.25:
                if abs(a)<1.e-12:a=0.
                p=pos(x,ww,a,rr)
                d.line((p,y-5,p,y),fill=aqua,width=2)
                txt(d,p,y-19,f'{a:g}',14,aqua,'mm',mono=True)
            axes(im,d,x,y,ww,hh,f,dd,xt,[-150,-75,0,75,150],3)
            name=names[j];mode=modes[i]
            pk=stats[mode][name]['maximum']
            txt(d,x+ww/2,y+46+hh,('仅校相' if i==0 else '校相并去静态')+f'    /    0 dB = {pk:.2f} '+unit,15,fg,'mm')
    for y in yy:vertical(im,22,y+hh//2,'多普勒 (Hz)')
    d.line([32,478,W-32,478],fill=line)
    txt(d,32,847,f'上轴  相对距离 (m)    近 → 远    /    零点 {zero:g} MHz                 下轴  拍频 (MHz)                 各格标注绝对峰值，亮度用于比较形状',16,muted)
    palette=Image.new('P',(1,1))
    colors=list(lut.ravel())+im.quantize(colors=76).getpalette()[:76*3]+list(sum([rgb(c) for c in [bg,fg,line,muted,aqua,orange,pane,yellow]],()))
    palette.putpalette(bytes(colors))
    frames=[]
    for k in range(len(t)):
        can=im.copy();draw=ImageDraw.Draw(can)
        txt(draw,W-36,34,f'CPI  {k+1:03d} / {len(t)}     {t[k]:.3f} s',21,aqua,'rm',bold=True,mono=True)
        for i,mode in enumerate(modes):
            for j,name in enumerate(names):
                z=cubes[mode,name][k]
                a=20*np.log10(np.maximum(z/stats[mode][name]['maximum'],1e-6))
                can.paste(heat(a,-20,0,ww,hh),(xx[j],yy[i]))
        if k==len(t)//2:can.save(root/'four.png')
        frames.append(can.quantize(palette=palette,dither=Image.Dither.NONE))
    dur=(10*np.diff(np.rint(np.arange(len(t)+1)*pri*32*400)).astype(int)).tolist()
    gif=root/'four.gif'
    frames[0].save(gif,save_all=True,append_images=frames[1:],duration=dur,loop=0,disposal=1,optimize=False)
    with Image.open(gif) as g:
        assert g.n_frames==len(t)
        for i,fr in enumerate(ImageSequence.Iterator(g)):
            assert np.array_equal(np.asarray(fr.convert('RGB')),np.asarray(frames[i].convert('RGB')))
    print('verified',gif,len(t))
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('folder',type=Path);ap.add_argument('--label',required=True)
    ap.add_argument('--roi',type=float,nargs=2,required=True)
    args=ap.parse_args();compare(args.folder,args.label,args.roi)
