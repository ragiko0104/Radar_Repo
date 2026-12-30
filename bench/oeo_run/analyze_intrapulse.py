"""量化固定校正的独立时段结果，比较实际运动像，不从图上反推补偿系数。"""
from pathlib import Path
import csv,sys,json
import numpy as np
from scipy.io import loadmat
from scipy.ndimage import maximum_filter
from render import txt,legend,axes,heat,vertical,pos,rgb,lut,bg,fg,line,muted,aqua,orange,pane,yellow
from PIL import Image,ImageDraw,ImageSequence
root=Path(sys.argv[1])
keys=['raw','mask','phase','equal','mild','other']
names=['未补偿','只屏蔽瞬态','只校脉内相位','幅相补偿','温和幅相补偿','换 40 MHz 校相']
def read(k):
    p=loadmat(root/(k+'.mat'),simplify_cells=True)
    j=p['freqMHz']<=39.315+1e-7
    p['f']=p['freqMHz'][j]
    p['r']=p['rangeM'][j]
    p['x']=np.ascontiguousarray(p.pop('mag').transpose(2,0,1)[:,:,j])
    p['peak']=p['x'].max()
    return p
allcases={k:read(k) for k in keys}
base=allcases['raw']
time=base['tSec']
f=base['f']
r=base['r']
d=base['dopplerHz']
ind=np.arange(len(time))*8
test=ind>=2000
assert test.sum()==369 and all(np.array_equal(q['tSec'],time) for q in allcases.values())
def half(v,k,step):
    level=v[k]/np.sqrt(2)
    below=np.flatnonzero(v<level)
    left=below[below<k];right=below[below>k]
    if not len(left) or not len(right):return np.nan
    a=left[-1];e=right[0]
    return abs(step)*(np.interp(level,v[e-1:e+1][::-1],[e,e-1])-np.interp(level,v[a:a+2],[a,a+1]))
def widths(m,i,j):
    return [half(m[i],j,100*(r[1]-r[0])),half(m[:,j],i,d[1]-d[0])]
def calculate():
    metrics={}
    spa=np.load(root/'spectra.npz')
    for key in keys:
        x=allcases[key]['x']
        rows=[]
        for n,m in enumerate(x):
            i,j=np.unravel_index(m.argmax(),m.shape)
            w=widths(m,i,j)
            # 在非零多普勒区内只计真正的局部极大值，不取限频边缘的人为峰。
            local=(m==maximum_filter(m,(9,7)))&(abs(d[:,None])>=25)
            local[[0,-1]]=False
            local[:,[0,-1]]=False
            assert np.any(local)
            a,b=np.unravel_index((m*local).argmax(),m.shape)
            v=widths(m,a,b)
            p=m[abs(d)>=25].astype(float)**2
            effective=(p.sum()**2)/(p*p).sum()*abs((r[1]-r[0])*(d[1]-d[0]))
            contrast=20*np.log10(m[a,b]/np.median(np.sqrt(p)))
            share=np.sum(m[a,abs(r-r[b])<=.04]**2)/np.sum(m[a]**2)
            rows.append([time[n],r[j],d[i],*w,r[b],d[a],*v,contrast,effective,share])
        ar=np.array(rows);metrics[key]=ar
        def lag(z):
            z=z.astype('f')-z.mean(0)
            a,b=z[125:],z[:-125]
            return float((a*b).sum(dtype='d')/np.sqrt((a*a).sum(dtype='d')*(b*b).sum(dtype='d')))
        print(key,'all/test median, range fd motion-r motion-fd contrast eff_area',*[np.round(np.nanmedian(v[:,[3,4,7,8,9,10,11]],axis=0),2) for v in [ar,ar[test]]],
              '1s',round(lag(x[test]),3),'valid',np.isfinite(ar[test][:,[3,7]]).sum(0))
        np.savetxt(root/(key+'_measure.csv'),ar,delimiter=',',header='t_s,r_m,fd_Hz,width_cm,width_Hz,mov_m,mov_Hz,mov_width_cm,mov_width_Hz,contrast_dB,effective_area_mHz_product,share_4cm',comments='')
    # 相同时间、相近多普勒和距离的峰进行保守配对。
    for key in keys[1:]:
        a=metrics['raw'];b=metrics[key]
        s=test&(abs(a[:,5]-b[:,5])<=.08)&(abs(a[:,6]-b[:,6])<=10)&np.isfinite(a[:,7]+b[:,7])
        print('match',key,s.sum(),np.round([np.median(a[s,7]),np.median(b[s,7]),np.mean(a[s,7]>b[s,7])],3))
    return metrics

metrics=calculate()
cols=['raw','phase','mild']
caps=['未做脉内补偿','仅补偿脉内相位','脉内幅相补偿']
colors=[orange,aqua,yellow]
def screen(height,title):
    im=Image.new('RGB',(1452,height),bg)
    q=ImageDraw.Draw(im)
    txt(q,35,36,title,26,fg,bold=True)
    txt(q,35,77,'1 Hz 纯自旋    /    80 脉冲 Hann 窗，步长 8 脉冲    /    各栏均已减全程复均值，固定各自全程峰值为 0 dB',17,muted)
    legend(q,im,1174,75,165,-20,0)
    q.line((35,103,1417,103),fill=line)
    for j,x in enumerate(xs):
        txt(q,x,138,caps[j],21,colors[j],bold=True)
        val=np.median(metrics[cols[j]][test,7])
        txt(q,x+w,139,f'{val:.2f} cm',19,colors[j],'rm',True,True)
    return im,q
xs=[92,566,1040]
w=369
def pane_axes(im,q,y,h):
    for x in xs:
        axes(im,q,x,y,w,h,f,d,[39.30,39.26,39.22,39.18,39.14],[-100,-50,0,50,100],2)
        for v in np.arange(0,.81,.2):
            u=pos(x,w,v,r);q.line((u,y-5,u,y-1),fill=aqua)
            txt(q,u,y-19,f'{v:.1f}',16,aqua,'mm',mono=True)
        txt(q,x+w,y-48,'相对距离 (m)   近 → 远',16,aqua,'rm')
        txt(q,x+w/2,y+h+45,'拍频 (MHz)',16,muted,'mm')
    vertical(im,20,y+h//2,'多普勒 (Hz)')
def fill(im,k,y,h):
    for x,key in zip(xs,cols):
        a=allcases[key]
        v=20*np.log10(np.maximum(a['x'][k]/a['peak'],1e-7))
        im.paste(heat(v,-20,0,w,h),(x,y))
def note(q,y):
    q.line((35,y-23,1417,y-23),fill=line)
    txt(q,35,y,'栏标题右侧为验证段运动峰宽中位数    /    39.291 MHz 暂作距离零点，未标定绝对距离',16,muted)
    txt(q,1417,y,'Raw ADC    2026-12-26    20:00',16,muted,'rm',mono=True)
def render():
    im,q=screen(1003,'距离聚焦对照    /    未参与误差估计的两帧回波')
    for y,t in [(228,2.048),(627,2.656)]:
        pane_axes(im,q,y,269)
        k=np.argmin(abs(time-t))
        assert test[k]
        for x in xs:txt(q,x,y-48,f'{time[k]:.3f} s',19,yellow,mono=True,bold=True)
        fill(im,k,y,269)
    note(q,981)
    im.save(root/'focus.png')
    if '--preview' in sys.argv:return
    im,q=screen(696,'静态回波校准    /    滑窗 ISAR')
    pane_axes(im,q,233,294)
    note(q,613)
    def frame(k):
        u=im.copy();q=ImageDraw.Draw(u)
        txt(q,1417,36,f"t = {time[k]:.3f} s     {k+1:03d} / {len(time)}",19,aqua,'rm',True,True)
        state='估计段' if ind[k]+80<=2000 else ('验证段' if test[k] else '跨段窗')
        for x in xs:txt(q,x,185,state,17,yellow)
        q.line((35,647,1417,647),fill=line)
        q.line((35,647,35+1382*(k+1)/len(time),647),fill=aqua,width=3)
        q.line((35+1382*250/len(time),641,35+1382*250/len(time),653),fill=fg,width=2)
        txt(q,35,672,'0 s',14,muted,mono=True)
        txt(q,726,672,'5 倍慢放',14,muted,'mm')
        txt(q,1417,672,f"{time[-1]:.3f} s",14,muted,'rm',mono=True)
        fill(u,k,233,294)
        return u
    pal=Image.new('P',(1,1))
    palette=list(lut.ravel())+im.quantize(colors=76).getpalette()[:76*3]+list(sum([rgb(c) for c in [bg,fg,line,muted,aqua,orange,pane,yellow]],()))
    pal.putpalette(bytes(palette))
    file=root/'focus.gif'
    def sequence():
        for k in range(len(time)):
            yield frame(k).quantize(palette=pal,dither=Image.Dither.NONE)
    frames=sequence()
    next(frames).save(file,save_all=True,append_images=frames,duration=40,loop=0,disposal=1,optimize=False)
    with Image.open(file) as g:
        assert g.n_frames==len(time)
        for i in (0,len(time)//2,len(time)-1):
            g.seek(i)
            target=frame(i).quantize(palette=pal,dither=Image.Dither.NONE).convert('RGB')
            assert np.array_equal(np.asarray(g.convert('RGB')),np.asarray(target))
    print('verified',file,len(time),flush=True)


render()
