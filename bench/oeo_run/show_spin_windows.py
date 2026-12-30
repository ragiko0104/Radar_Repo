"""离线对照合肥与本次自旋录波，输入为 compare_spin_windows 生成的目录。"""
from pathlib import Path
import csv,sys
import numpy as np
from PIL import Image,ImageDraw,ImageSequence
from scipy.io import loadmat
from scipy.ndimage import maximum_filter
from render import txt,legend,axes,heat,vertical,pos,rgb,lut,bg,fg,line,muted,aqua,orange,pane,yellow

root=Path(sys.argv[1])
adc=['short','long','rect']
hf=['hf141','hf160','hf261']
captions=['32 脉冲   ·   Hann','80 脉冲   ·   Hann','80 脉冲   ·   矩形窗']
motion=['141    纯自旋','160    锥旋','261    锥旋、摆动与自旋']
names=adc+['hf141','hf142','hf143','hf160','hf261']
def read(key):
    h=loadmat(root/(key+'.mat'),simplify_cells=True)
    f=h['freqMHz']
    j=(f<=39.315+1e-7) if key in adc else f>0
    h['f']=f[j]
    h['r']=h['rangeM'][j]
    h['fd']=h['dopplerHz']
    m=h.pop('mag').transpose(2,0,1)[:,:,j]
    h['peak']=float(m.max())
    h['m']=np.ascontiguousarray(m)
    h['t']=h['tSec']
    return h
data={name:read(name) for name in names}
def by_time(key,t):
    return int(np.argmin(abs(data[key]['t']-t)))

def stats():
    with (root/'measures.csv').open('w',newline='') as out:
        wr=csv.writer(out)
        wr.writerow(['input','window_ms','hop_ms','frames','ref_MHz','max_amp','delta_fd_Hz','width_3dB_Hz',
                     'delay_s','corr_lag','median_peak_width_cm','median_peak_fd_width_Hz'])
        for key,h in data.items():
            x=h['m']
            dt=h['priSec']*h['hop']
            lag=round(1/dt)
            y=x-x.mean(0)
            v=y[lag:].astype(float)
            u=y[:-lag].astype(float)
            corr=(u*v).sum()/np.sqrt((u*u).sum()*(v*v).sum())
            del v,u,y
            wrange=[];wfd=[]
            for m in x:
                i,j=np.unravel_index(m.argmax(),m.shape)
                for z,k,target,step in [(m[i],j,wrange,abs(np.diff(h['r'])[0])*100),(m[:,j],i,wfd,np.diff(h['fd'])[0])]:
                    b=np.flatnonzero(z<z[k]/np.sqrt(2))
                    left=b[b<k]; right=b[b>k]
                    if not len(left) or not len(right):continue
                    a=left[-1];e=right[0]
                    w=np.interp(z[k]/np.sqrt(2),z[e-1:e+1][::-1],[e,e-1])-np.interp(z[k]/np.sqrt(2),z[a:a+2],[a,a+1])
                    target.append(w*step)
            n=h['n']
            window=np.hanning(n) if h['kind']=='HANNING' else np.ones(n)
            y=np.abs(np.fft.rfft(window,262144));k=np.flatnonzero(y<y[0]/np.sqrt(2))[0]
            width=2*np.interp(y[0]/np.sqrt(2),y[k-1:k+1][::-1],[k,k-1])/(262144*h['priSec'])
            row=[key,n*h['priSec']*1e3,dt*1e3,len(x),h['refMHz'],h['peak'],1/(n*h['priSec']),width,
                 lag*dt,corr,np.median(wrange),np.median(wfd)]
            print(*(round(float(q),5) if i else q for i,q in enumerate(row)),flush=True)
            wr.writerow(row)
    with (root/'peaks.csv').open('w',newline='') as out:
        wr=csv.writer(out)
        wr.writerow(['base_center_s','time_s','range_m','f_MHz','doppler_Hz','rel_dB'])
        h=data['long']
        for t0 in (.0475494,.65618172):
            for k in range(5):
                n=by_time('long',t0+k)
                db=20*np.log10(np.maximum(h['m'][n]/h['peak'],1e-8))
                y,x=np.where((db==maximum_filter(db,(9,9)))&(db>=-15))
                for i,j in zip(y,x):
                    wr.writerow([t0,h['t'][n],h['r'][j],h['f'][j],h['fd'][i],db[i,j]])
def plot_area(im,d,key,x,y,w,h,mini=False):
    q=data[key]
    hefei=key not in adc
    if hefei:
        ticks=[23,24,25,26,27]
        rt=np.arange(-.4,.41,.2)
        fd=[-80,-40,0,40,80]
    else:
        ticks=[39.30,39.26,39.22,39.18,39.14]
        rt=np.arange(0,.81,.2)
        fd=[-100,-50,0,50,100]
    axes(im,d,x,y,w,h,q['f'],q['fd'],ticks,fd,0 if hefei else 2)
    for r in rt:
        u=pos(x,w,r,q['r'])
        d.line((u,y-5,u,y-1),fill=aqua)
        txt(d,u,y-19,f'{r:.1f}',16,aqua,'mm',mono=True)
    if not mini:
        txt(d,x+w/2,y-49,'相对距离 (m)     近  →  远',16,aqua,'mm')
        txt(d,x+w/2,y+h+48,'拍频 (MHz)',16,muted,'mm')
def box(key,k,w,h):
    q=data[key]
    return heat(20*np.log10(np.maximum(q['m'][k]/q['peak'],1e-6)),-20,0,w,h)
def base(title,sub,height):
    im=Image.new('RGB',(1452,height),bg);d=ImageDraw.Draw(im)
    txt(d,36,35,title,26,fg,bold=True)
    txt(d,36,77,sub,17,muted)
    legend(d,im,1174,75,165,-20,0)
    d.line((36,103,1416,103),fill=line)
    return im,d
def contact():
    im,d=base('1 Hz 纯自旋    /    同一时刻，延长相干积累时间','全脉宽 Tukey   ·   39.065 MHz 校相后减全程复均值   ·   每列固定全程峰值为 0 dB',994)
    xs=[89,563,1037];w=373;h=273
    for j,(key,x) in enumerate(zip(adc,xs)):
        txt(d,x,137,captions[j],21,[orange,aqua,fg][j],bold=True)
        txt(d,x+w,137,['32.0 ms','80.1 ms','80.1 ms'][j],17,muted,'rm',mono=True)
        for l,(y,t) in enumerate([(226,.0475494),(624,.65618172)]):
            plot_area(im,d,key,x,y,w,h,True)
            n=by_time(key,t)
            assert abs(data[key]['t'][n]-t)<1e-7
            im.paste(box(key,n,w,h),(x,y))
            txt(d,x,y-50,f'{t:.3f} s',18,yellow,mono=True,bold=True)
            txt(d,x+w,y-50,'相对距离 (m)   近 → 远',15,aqua,'rm')
            txt(d,x+w/2,y+h+46,'拍频 (MHz)',16,muted,'mm')
            if not j:vertical(im,18,y+h//2,'多普勒 (Hz)')
    d.line((36,959,1416,959),fill=line)
    txt(d,36,976,'39.291 MHz 为距离零点候选    /    仅显示实测幅度，未连接散射点',16,muted)
    txt(d,1416,976,'Raw ADC     2026-12-26     20:00',16,muted,'rm',mono=True)
    im.save(root/'compare.png')
def folded():
    im,d=base('相隔一圈，斜向亮斑能否重现？','实测单帧    /    80 脉冲 Hann  ·  每行围绕同一自旋相位选取最近窗口  ·  全程固定色标',830)
    w=220;h=206
    for l,(y,t) in enumerate([(211,.0475494),(546,.65618172)]):
        for k in range(5):
            x=85+271*k
            q=data['long'];n=by_time('long',t+k)
            axes(im,d,x,y,w,h,q['f'],q['fd'],[39.28,39.21,39.14],[-100,-50,0,50,100],2)
            for r in [0,.4,.8]:
                u=pos(x,w,r,q['r']);d.line((u,y-5,u,y-1),fill=aqua)
                txt(d,u,y-18,f'{r:.1f}',15,aqua,'mm',mono=True)
            txt(d,x+w/2,y-51,f"{q['t'][n]:.3f} s",19,yellow,'mm',True,True)
            im.paste(box('long',n,w,h),(x,y))
            if k==0:vertical(im,18,y+h//2,'多普勒 (Hz)')
        txt(d,726,y+h+54,'上轴为相对距离 (m)，左近右远       /       下轴为拍频 (MHz)，39.291 MHz 对应 0 m',16,muted,'mm')
    im.save(root/'cycles.png')

def movie(keys,preview):
    hist=keys==hf
    title='合肥实测    /    三种运动模式' if hist else '1 Hz 纯自旋    /    滑窗成像'
    sub=('每窗 16 脉冲，步长 8 脉冲   ·   方位矩形窗   ·   不同录波未同步转角，各栏取各自全程峰值为 0 dB'
          if hist else '同一组 ADC 回波   ·   方位步长 8 脉冲   ·   逐脉冲校相后减全程复均值   ·   每栏固定全程色标')
    im,d=base(title,sub,660)
    xs=[89,563,1037];w=373;h=282;y=235
    times=data[keys[1]]['t']
    prefix='hefei' if hist else 'sliding'
    for j,(x,key) in enumerate(zip(xs,keys)):
        txt(d,x,137,(motion if hist else captions)[j],21,[orange,aqua,fg][j],bold=True)
        txt(d,x+w,137,('80 ms' if hist else ['32.0 ms','80.1 ms','80.1 ms'][j]),17,muted,'rm',mono=True)
        plot_area(im,d,key,x,y,w,h)
    vertical(im,18,y+h//2,'多普勒 (Hz)')
    txt(d,36,596,('25 MHz 为相对距离零点    /    仅作形态对照，未标定绝对距离' if hist else
                  '39.291 MHz 为距离零点候选    /    全脉宽 Tukey    /    39.065 MHz 参考'),16,muted)
    txt(d,1416,596,'合肥   2025-11-07' if hist else 'Raw ADC    2026-12-26    20:00',16,muted,'rm')
    d.line((36,620,1416,620),fill=line)
    def frame(k):
        t=times[k];u=im.copy();q=ImageDraw.Draw(u)
        txt(q,1416,35,f"t = {t:.3f} s     {k+1:03d} / {len(times)}",19,aqua,'rm',True,True)
        q.line((36,620,36+1380*(k+1)/len(times),620),fill=aqua,width=3)
        txt(q,36,638,'0 s',14,muted,mono=True)
        txt(q,726,638,'4 倍慢放' if hist else '5 倍慢放',14,muted,'mm')
        txt(q,1416,638,f"{times[-1]:.3f} s",14,muted,'rm',mono=True)
        for x,key in zip(xs,keys):
            n=by_time(key,t)
            assert abs(data[key]['t'][n]-t)<1e-8
            u.paste(box(key,n,w,h),(x,y))
        return u
    example=frame(0 if hist else 1)
    example.save(root/(prefix+'.png'))
    if preview:return
    pal=Image.new('P',(1,1))
    palette=list(lut.ravel())+im.quantize(colors=76).getpalette()[:76*3]+list(sum([rgb(c) for c in [bg,fg,line,muted,aqua,orange,pane,yellow]],()))
    pal.putpalette(bytes(palette))
    file=root/(prefix+'.gif')
    def sequence():
        for k in range(len(times)):
            yield frame(k).quantize(palette=pal,dither=Image.Dither.NONE)
    frames=sequence()
    next(frames).save(file,save_all=True,append_images=frames,duration=160 if hist else 40,loop=0,disposal=1,optimize=False)
    with Image.open(file) as g:
        assert g.n_frames==len(times)
        for i in (0,len(times)//2,len(times)-1):
            g.seek(i)
            target=frame(i).quantize(palette=pal,dither=Image.Dither.NONE).convert('RGB')
            assert np.array_equal(np.asarray(g.convert('RGB')),np.asarray(target))
    print('verified',file,len(times),flush=True)

def compare_widths():
    import matplotlib
    matplotlib.use('Agg')
    from matplotlib import pyplot as plt
    from matplotlib import colors
    plt.rcParams.update({'font.family':'Microsoft YaHei','font.size':11,'figure.facecolor':bg,
                         'axes.facecolor':bg,'axes.edgecolor':line,'axes.labelcolor':muted,
                         'text.color':fg,'xtick.color':muted,'ytick.color':muted,'axes.unicode_minus':False})
    def half_width(z,k,step):
        level=z[k]/np.sqrt(2)
        below=np.flatnonzero(z<level)
        left=below[below<k];right=below[below>k]
        if not len(left) or not len(right):return np.nan
        a=left[-1];e=right[0]
        return abs(step)*(np.interp(level,z[e-1:e+1][::-1],[e,e-1])-np.interp(level,z[a:a+2],[a,a+1]))
    info={}
    with (root/'matched_widths.csv').open('w',newline='') as out:
        wr=csv.writer(out)
        wr.writerow(['key','center_s','range_m','freq_MHz','fd_Hz','range_width_cm','fd_width_Hz'])
        for key in ['rect','hf141','hf142','hf143']:
            h=data[key]
            xr=h['r']>=-.12 if key=='rect' else abs(h['r'])<.505
            yr=abs(h['fd'])<=99
            step=5 if key=='rect' else 1
            a=h['m'][::step][:,yr][:,:,xr]
            t=h['t'][::step];r=h['r'][xr];f=h['f'][xr];y=h['fd'][yr]
            assert len(a)==124 and (r[-1]-r[0])>0.99
            widths=[]
            for ts,m in zip(t,a):
                i,j=np.unravel_index(m.argmax(),m.shape)
                dr=half_width(m[i],j,100*(r[1]-r[0]))
                df=half_width(m[:,j],i,y[1]-y[0])
                widths.append((dr,df))
                wr.writerow([key,ts,r[j],f[j],y[i],dr,df])
            u=np.array(widths)
            info[key]=a,t,r,f,y,u
            print(key,'complete',np.isfinite(u).sum(0),'IQR',np.round(np.nanpercentile(u,[25,50,75],axis=0),2),flush=True)
    fig=plt.figure(figsize=(13,8.25),dpi=120)
    fig.text(.052,.947,'相同的 80 ms 矩形窗，亮斑在距离方向仍有差异',fontsize=20,weight='bold')
    fig.text(.052,.899,'纯自旋 1 Hz    /    每约 40 ms 取一帧，共 124 帧    /    两场实验的自旋起始角不同，示例帧按峰宽接近各自中位数选取',color=muted)
    cmap=colors.ListedColormap(lut/255.)
    for col,(key,caption,c) in enumerate([('rect','本次 OEO   ·   Raw ADC',orange),('hf141','合肥 141   ·   示波器',aqua)]):
        a,t,r,f,y,u=info[key];x0=.077+.482*col
        med=np.nanmedian(u,axis=0)
        score=np.sum(((u-med)/med)**2,axis=1)
        k=np.nanargmin(score)
        ax=fig.add_axes([x0,.49,.393,.267])
        dx=(r[1]-r[0])/2;dy=(y[1]-y[0])/2
        im=ax.imshow(20*np.log10(np.maximum(a[k]/data[key]['peak'],1e-7)),origin='lower',
                     extent=[r[0]-dx,r[-1]+dx,y[0]-dy,y[-1]+dy],vmin=-20,vmax=0,cmap=cmap,aspect='auto',interpolation='bilinear')
        ax.set_yticks([-80,-40,0,40,80]);ax.set_ylabel('多普勒 (Hz)')
        ax.xaxis.tick_top();ax.tick_params(axis='x',colors=aqua)
        ax.set_xticks([0,.2,.4,.6,.8] if not col else [-.4,-.2,0,.2,.4])
        scale=(f[-1]-f[0])/(r[-1]-r[0])
        ax2=ax.secondary_xaxis('bottom',functions=(lambda v,s=scale,b=f[0],x=r[0]:b+(v-x)*s,
                                               lambda v,s=scale,b=f[0],x=r[0]:x+(v-b)/s))
        ax2.set_xticks([39.30,39.26,39.22,39.18,39.14] if not col else [23,24,25,26,27])
        ax2.set_xlabel('拍频 (MHz)')
        fig.text(x0,.84,caption,color=c,fontsize=15,weight='bold')
        fig.text(x0+.393,.84,f'{t[k]:.3f} s',ha='right',color=muted,fontsize=13)
        fig.text(x0+.196,.805,'相对距离 (m)    近 → 远',ha='center',color=aqua)
        ax=fig.add_axes([x0,.147,.393,.178])
        ax.set_xlim(0,5);ax.set_ylim(0,21);ax.set_yticks([0,5,10,15,20])
        ax.grid(color=line,alpha=.6,linewidth=.7);ax.set_axisbelow(True)
        ax.scatter(t,u[:,0],color=c,s=10,alpha=.85)
        ax.axhline(med[0],color=c,lw=1.4,linestyle='--')
        ax.set_xlabel('慢时间 (s)');ax.set_ylabel('距离峰宽 (cm)')
        fig.text(x0,.353,f'距离峰宽中位数   {med[0]:.1f} cm',fontsize=13,color=c,weight='bold')
        fig.text(x0+.393,.353,f'多普勒峰宽   {med[1]:.1f} Hz',ha='right',color=fg)
        print(key,'example',k,t[k],'max',np.nanmax(u[:,0]))
    fig.text(.05,.045,'上图每组以全程峰值为 0 dB 显示，色标 −20 至 0 dB。下图取每帧最强峰沿距离的半功率全宽，虚线为中位数。',color=muted,fontsize=10.5)
    fig.savefig(root/'width.png')
    plt.close(fig)

compare_widths()
if '--width-only' in sys.argv:
    sys.exit(0)

stats()
contact()
folded()
for keys in [hf,adc]:
    movie(keys,'--preview' in sys.argv)
