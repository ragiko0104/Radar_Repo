"""Render co-phased 32-pulse ISAR views and report temporal modulation without motion priors."""
import argparse,csv
import numpy as np
from pathlib import Path
from scipy.io import loadmat
from PIL import Image,ImageDraw,ImageFont,ImageSequence
from functools import lru_cache
import sys
W,H=1280,1000
bg='#091525';pane='#10263b'; fg='#f4f8fa';muted='#aec4d5';line='#34506a'
orange='#ffb075';aqua='#55e2c9';yellow='#ffdf88'
@lru_cache(None)
def font(sz,b=False,mono=False):
    name=('consolab.ttf' if b else 'consola.ttf') if mono else ('msyhbd.ttc' if b else 'msyh.ttc')
    return ImageFont.truetype('C:/Windows/Fonts/'+name,sz)
def txt(d,x,y,v,s=16,col=fg,anchor='lm',bold=False,mono=False):
    d.text((round(x),round(y)),v,font=font(s,bold,mono),fill=col,anchor=anchor)
def rgb(s):return tuple(bytes.fromhex(s[1:]))
cmap=['#07132a','#122c54','#20577e','#0c8a9b','#27bcae','#96dea0','#ffe48b','#ff9e59','#fa5442','#fff1d5']
ramp=np.array([rgb(c) for c in cmap])
lut=np.column_stack([np.interp(np.arange(172),np.linspace(0,171,len(ramp)),s) for s in ramp.T]).round().astype('uint8')
def heat(m,lo,hi,w,h):
    hmap=np.clip((m[::-1]-lo)/(hi-lo),0,1).astype('f')
    a=np.asarray(Image.fromarray(hmap).resize((w,h),Image.Resampling.BILINEAR))
    return Image.fromarray(lut[np.rint(a*171).astype(int)])
def extent(a):
    dx=(a[1]-a[0])/2
    return a[0]-dx,a[-1]+dx
def pos(x0,w,variable,a):
    low,hi=extent(a)
    return round(x0+w*(variable-low)/(hi-low))
def legend(d,im,x,y,w,lo,hi):
    im.paste(heat(np.linspace(lo,hi,172)[None,:],lo,hi,w,9),(x,y-4))
    txt(d,x-8,y,str(lo),15,muted,'rm',mono=True)
    txt(d,x+w+8,y,str(hi)+' dB',15,muted,mono=True)
def axes(im,d,x0,y0,w,h,xs,ys,xt,yt,dec=1):
    d.rectangle([x0-1,y0-1,x0+w,y0+h],outline=line)
    for x in xt:
        u=pos(x0,w,x,xs)
        d.line([u,y0+h+1,u,y0+h+5],fill=muted)
        txt(d,u,y0+h+18,f'{x:.{dec}f}',16,muted,'mm',mono=True)
    for y in yt:
        v=pos(y0+h,-h,y,ys)
        d.line([x0-5,v,x0-1,v],fill=muted)
        txt(d,x0-10,v,str(y),15,muted,'rm',mono=True)



def compute(z):
    z=z.reshape(len(t),-1)
    z=z-z.mean(0)
    kernel=z@z.T
    # space-time normalized correlation. Subtract temporal mean at each pixel first.
    r=np.array([np.trace(kernel,offset=i)/np.sqrt(np.trace(kernel[:len(t)-i,:len(t)-i])*np.trace(kernel[i:,i:])) for i in range(max(1,len(t)*3//4))])
    amp=np.fft.rfft(z,axis=0)/len(t)
    pct=2*(np.abs(amp)**2).sum(1)/(np.trace(kernel)/len(t))
    return r,pct

W,H=1320,926
xx=[90,733];ww=544;hh=350;row=194;bh=147;y0=667

fac=4.90463195112982
def vertical(im,x,y,label):
    chip=Image.new("RGB",(220,28),bg)
    txt(ImageDraw.Draw(chip),110,14,label,17,muted,"mm")
    im.paste(chip.transpose(Image.Transpose.ROTATE_90),(x-14,y-110))
def dbval(z):
    return 20*np.log10(np.maximum(z/z.max(),1e-6))
def draw():
    label="comparison"
    i=f>0
    j=abs(fd)<=args.doppler
    ff=f[i];dd=fd[j]
    isar=[z[:,j][:,:,i] for z in (raw,a)]
    dmax=[z.max() for z in isar]
    cubes=[dbval(z) for z in isar]
    spectra=[z[:,abs(fd)<=160][:,:,(f>=roi[0])&(f<=roi[1])].max(2).T for z in (raw,a)]
    vmax=[z.max() for z in spectra]
    print(label,ff[0],ff[-1],dd[0],dd[-1],dmax,vmax)
    im=Image.new('RGB',(W,H),bg);d=ImageDraw.Draw(im)
    txt(d,34,36,'回波    /    距离与多普勒',24,fg,bold=True)
    txt(d,481,37,'对照',17,aqua,bold=True)
    txt(d,585,37,args.label,17,muted)
    d.line([34,68,W-34,68],fill=line)
    for m,x in enumerate(xx):
        txt(d,x,98,['未去静态','去静态   /   减全程复均值'][m],20,[orange,aqua][m],bold=True)
        legend(d,im,x+350,99,140,-20,0)
        txt(d,x,135,'近',16,aqua)
        txt(d,x+ww/2,135,f'相对距离 (m)     /     {zero:g} MHz 为零点',16,aqua,'mm')
        txt(d,x+ww,135,'远',16,aqua,'rm')
        step=.1 if np.ptp(ff)<.23 else (.25 if np.ptp(ff)<.47 else .5)
        for rr in np.arange(np.ceil((zero-ff[0])*fac/step),np.floor((zero-ff[-1])*fac/step)+1)*step:
            px=pos(x,ww,zero-rr/fac,ff)
            c=yellow if abs(rr)<1e-6 else aqua
            d.line((px,row-6,px,row),fill=c,width=2)
            txt(d,px,row-20,f'{rr:g}',16,c,'mm',mono=True)
        xt=np.linspace(ff[-1],ff[0],7)
        yt=np.arange(-int(args.doppler/50)*50,int(args.doppler/50)*50+1,50 if args.doppler<210 else 100).tolist()
        axes(im,d,x,row,ww,hh,ff,dd,xt,yt,3)
        txt(d,x+ww//2,row+hh+48,'拍频 (MHz)',16,muted,'mm')
        txt(d,x,634,f'{roi[0]:g}–{roi[1]:g} MHz    /    各多普勒频率上的最强回波',16,fg,bold=True)
        axes(im,d,x,y0,ww,bh,t,fd[abs(fd)<=160],np.linspace(0,t[-1]+pri*16,7),[-100,0,100],2)
        im.paste(heat(dbval(spectra[m]),-20,0,ww,bh),(x,y0))
        txt(d,x+ww//2,y0+bh+47,'采集时间 (s)',16,muted,'mm')
    vertical(im,21,row+hh//2,'多普勒 (Hz)')
    vertical(im,21,y0+bh//2,'多普勒 (Hz)')
    d.line([34,880,W-34,880],fill=line)
    txt(d,33,902,f'两图均用 {ref:.5f} MHz 校相    /    双 Hann 窗    /    32 脉冲    /    4 倍慢放',16,muted)
    txt(d,W-33,902,'各图全程固定    /    上排 0 dB    左 %.2f    右 %.2f %s'%(dmax[0],dmax[1],unit),16,muted,'rm')
    def frame(idx):
        canvas=im.copy();q=ImageDraw.Draw(canvas)
        txt(q,W-40,37,f'CPI  {idx+1:02d} / {len(t)}    {t[idx]:5.3f} s',21,aqua,'rm',bold=True,mono=True)
        for m,x in enumerate(xx):
            canvas.paste(heat(cubes[m][idx],-20,0,ww,hh),(x,row))
            for freq in roi:
                px=pos(x,ww,freq,ff)
                for y in range(row+3,row+hh,13):q.line((px,y,px,y+4),fill=yellow,width=1)
            z=pos(x,ww,t[idx],t);q.line((z,y0,z,y0+bh),fill=fg,width=2);q.polygon([(z-6,y0-8),(z+6,y0-8),(z,y0-1)],fill=fg)
        return canvas
    example=frame(len(t)//2)
    example.save(folder/(label+'.png'))
    if args.preview:return
    pal=Image.new('P',(1,1))
    palette=list(lut.ravel())+im.quantize(colors=76).getpalette()[:76*3]+list(sum([rgb(c) for c in [bg,fg,line,muted,aqua,orange,pane,yellow]],()))
    pal.putpalette(bytes(palette))
    ffm=[frame(k).quantize(palette=pal,dither=Image.Dither.NONE) for k in range(len(t))]
    dur=(10*np.diff(np.rint(np.arange(len(t)+1)*pri*32*400)).astype(int)).tolist()
    name=folder/(label+'.gif');ffm[0].save(name,save_all=True,append_images=ffm[1:],duration=dur,loop=0,disposal=1,optimize=False)
    with Image.open(name) as g:
        assert g.n_frames==len(t)
        ms=0
        for k,u in enumerate(ImageSequence.Iterator(g)):
            ms+=u.info['duration']
            assert np.array_equal(np.asarray(u.convert('RGB')),np.asarray(ffm[k].convert('RGB')))
        assert ms==sum(dur)
    print('verified',name,ms)

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('folder',type=Path)
    ap.add_argument('--roi',type=float,nargs=2,required=True)
    ap.add_argument('--label',default='静态背景处理对照')
    ap.add_argument('--doppler',type=float,default=175)
    ap.add_argument('--preview',action='store_true')
    args=ap.parse_args();folder=args.folder;roi=args.roi
    z=loadmat(folder/'phase_only.mat',simplify_cells=True)
    z2=loadmat(folder/'mean_removed.mat',simplify_cells=True)
    f,fd,t,pri,zero,ref,unit=[z[k] for k in ['freqMHz','dopplerHz','tSec','priSec','zeroMHz','refMHz','unit']]
    for key in ['freqMHz','dopplerHz','tSec','refMHz','unit']:assert np.array_equal(z[key],z2[key])
    raw,a=[v['magnitude'].transpose(2,0,1) for v in (z,z2)]
    assert len(t)>=4 and 150<=args.doppler<=495 and f.min()<=roi[0]<roi[1]<=f.max()
    assert font(17).getlength(args.label)<=350 and not (folder/'comparison.gif').exists()
    draw()
    j=(f>=roi[0])&(f<=roi[1])
    for name,stack in [('phase',raw),('removed',a)]:
        lag,frac=compute(stack[:,abs(fd)<=150][:,:,j].astype('d'))
        np.savetxt(folder/(name+'_lags.csv'),np.c_[np.arange(len(lag))*32*pri,lag],delimiter=',',header='lag_s,correlation',comments='')
        np.savetxt(folder/(name+'_modulation.csv'),np.c_[np.arange(len(frac))/(32*pri*len(t)),frac],delimiter=',',header='freq_Hz,power_fraction',comments='')


