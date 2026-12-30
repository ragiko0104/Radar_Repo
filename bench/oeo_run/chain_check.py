"""Compare pulse envelope trends for the 18:40 RF surveys and subsequent CH1 IF."""
import argparse
from pathlib import Path
import numpy as np
from scipy.fft import rfft
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

def main(root, out):
    out.mkdir(exist_ok=False,parents=True)
    u=np.arange(2.5,194,1.)
    def rf(source,shift):
        curves=[]
        for k in range(1,6):
            z=np.load(root/f"{source}{k:02}_timing.npz")
            t=(z['t']-z['fit18']+300)%1001.04-300
            use=(t>0)&(t<196)
            y=z['power']
            base=np.median(y[~use])
            curves.append([np.mean(y[abs(t-x-shift)<.5])-base for x in u])
        return 10*np.log10(np.maximum(1.e-12,np.mean(curves,0)))
    z=np.load(root/'alignC.npz')
    assert abs(z['delay']-13.8225)<1.e-6
    # Three-microsecond blocks; align each shot by AUX, not by the observed peak.
    start=np.rint((float(z['delay'])-z['t0'])*200).astype(int)
    frames=z['mv'][np.arange(len(start))[:,None,None],start[:,None,None]+np.round(u*200).astype(int)[None,:,None]+np.arange(-300,300)]
    w=np.hanning(600)
    power=(abs(rfft(frames*w,n=2000,axis=-1))**2).mean(0)
    lo=rf('lo',-.145825)
    tx=rf('oeo',1.205235-10/299.792458)
    narrow=10*np.log10(power[:,380:421].sum(1))
    wide=10*np.log10(power[:,50:951].sum(1))
    curves=np.column_stack((tx,lo,tx+lo,narrow,wide))
    first=(u>8)&(u<97)
    last=(u>115)&(u<189)
    mask=first|last
    curves-=np.median(curves[mask],axis=0)
    np.savetxt(out/'envelope.csv',np.c_[u,curves],delimiter=',',header='time_us,tx_dB,lo_dB,sum_dB,IF38_42_dB,IF5_95_dB',comments='')
    names=['OEO 发射取样','本振取样','两路幅度乘积（预测）','CH1 实测 38–42 MHz','CH1 实测 5–95 MHz']
    result=[]
    for i,name in enumerate(names):
        y=curves[:,i]
        result.append([np.median(y[last])-np.median(y[first]),*[np.ptp(np.percentile(y[m],[5,95])) for m in (first,last)],*[np.corrcoef(curves[m,2],y[m])[0,1] for m in (first,last)]])
        print(name,np.round(result[-1],3))
    np.savetxt(out/'comparison.csv',result,delimiter=',',header='late_minus_early_dB,P95_P05_early_dB,P95_P05_late_dB,rho_early,rho_late',comments='')
    plt.rcParams.update({'font.family':'Microsoft YaHei','axes.unicode_minus':False,'font.size':11,'axes.spines.top':False,'axes.spines.right':False,'axes.edgecolor':'#9db6c7','text.color':'#14314a','axes.labelcolor':'#14314a'})
    fig,axs=plt.subplots(2,1,figsize=(12,7),sharex=True)
    fig.subplots_adjust(top=.81,bottom=.165,hspace=.18,left=.088,right=.96)
    fig.text(.085,.923,'拍频包络与两路射频幅度的关系',fontsize=19,weight='bold')
    fig.text(.085,.86,'12 月 26 日   |   18:40 发射、18:43 本振分时取样，随后 CH1 在同一延时下取 10 帧   |   各曲线相对自身有效区中位数',color='#456076')
    for ax,ix,colors in [(axs[0],[0,1],['#006cac','#bc5b19']),(axs[1],[2,3,4],['#6f469f','#007e72','#ba4d19'])]:
        for j,c in zip(ix,colors):
            ax.plot(u,curves[:,j],c=c,label=names[j],lw=1.6)
        ax.set_ylabel('相对电平 (dB)')
        ax.set_xlim(0,197)
        ax.axvspan(97,115,color='#edeff2',alpha=.7)
        ax.grid(alpha=.17)
        ax.legend(frameon=False,ncol=3,loc='upper left',fontsize=10)
        lo0,hi0=np.percentile(curves[mask][:,ix],[0,100]);ax.set_ylim(lo0-1,hi0+max(2,.34*(hi0-lo0)))
    axs[1].set_xlabel('相对本振逻辑起点的时间 (μs)')
    fig.text(.087,.038,'灰区含 14.8 GHz 换路，统计排除该区和两端。发射端取样未经过目标和接收支路。乘积预测未包含混频器、滤波器及多径。',fontsize=10,color='#456076')
    fig.savefig(out/'envelope.png',dpi=132)
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('root',type=Path);ap.add_argument('out',type=Path)
    a=ap.parse_args();main(a.root,a.out)
