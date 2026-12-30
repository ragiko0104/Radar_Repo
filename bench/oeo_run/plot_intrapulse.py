"""对照校准段脉内误差与验证段图像，导出可复算的权重与汇总指标。"""
from pathlib import Path
import sys,csv
import numpy as np
from scipy import io,signal
import matplotlib
matplotlib.use('Agg')
from matplotlib import pyplot as plt
from render import bg,line,fg,muted,aqua,orange,yellow
root=Path(sys.argv[1])
p=np.load(root/'weights.npz')
s=np.load(root/'spectra.npz')
t=p['t'];f=s['fMHz'];r=p['main']
valid=p['g_mask']>0
sections=[(t>2)&(t<103),(t>108.5)&(t<195.5)]
u=np.full(len(t),np.nan)
res=u.copy()
for sel in sections:
    v=np.unwrap(np.angle(r[sel]*np.exp(2j*np.pi*.935*t[sel])))/(2*np.pi)
    u[sel]=v-v[0]
    res[sel]=signal.savgol_filter(v,41,2,deriv=1,delta=.1)*1000
peak=abs(r).max()
relative=20*np.log10(np.maximum(abs(r),1e-9)/peak)
coefs=dict(timeUs=t,amplitudeAdc=abs(r),relativeDb=relative,referenceMHz=39.065,
           residualPhaseCyclesBySection=u,residualFrequencyKHz=res,phaseOnly=p['g_phase'],
           regularized=p['g_mild'],stronger=p['g_equal'],baseline=p['g_raw'],mask=p['g_mask'],
           phaseFactor=p['phaseCorr'],independentPhase=p['g_other'],sampleRateMHz=10,mixerMHz=40)
io.savemat(root/'calibration.mat',coefs,oned_as='column')
np.savetxt(root/'calibration.csv',np.c_[t,abs(r),np.where(valid,relative,np.nan),u,res,p['g_mask'],
           p['g_phase'].real,p['g_phase'].imag,p['g_mild'].real,p['g_mild'].imag],
           delimiter=',',header='t_us,ref_amplitude_adc,relative_dB,phase_cycles_local,frequency_error_kHz,gate,phase_real,phase_imag,equal_real,equal_imag',comments='')
keys=['raw','mask','phase','mild','equal','other']
data={k:np.loadtxt(root/(k+'_measure.csv'),skiprows=1,delimiter=',')[250:] for k in keys}
with (root/'summary.csv').open('w',newline='') as stream:
    out=csv.writer(stream)
    out.writerow(['key','n','width_cm','q25_cm','motion_width_cm','q75_cm','motion_fd_Hz','contrast_dB','share_4cm',
                  'matched_n','paired_raw_cm','paired_new_cm','narrower_n','ref39_share','witness40_share','40_fixed_share','39.2_rel_dB'])
    for k in keys:
        a=data[k];b=data['raw']
        paired=(abs(a[:,5]-b[:,5])<=.08)&(abs(a[:,6]-b[:,6])<=10)
        power=abs(s[k])**2
        areas=[]
        for l,h in [(38.9,39.32),(39.9,40.3)]:
            band=(f>l)&(f<h)
            idx=(band*power).argmax()
            areas.append(power[idx-8:idx+9].sum()/power[band].sum())
        areas.append(power[abs(f-40.017)<=.01].sum()/power[(f>=39.9)&(f<=40.3)].sum())
        reldB=10*np.log10(power[abs(f-39.2)<.01].max()/power[abs(f-39.065)<.01].max())
        row=[k,len(a),np.median(a[:,3]),*np.percentile(a[:,7],[25,50,75]),*np.median(a[:,[8,9,11]],axis=0),
             paired.sum(),np.median(b[paired,7]),np.median(a[paired,7]),(b[paired,7]>a[paired,7]).sum(),*areas,reldB]
        out.writerow(row)
        print(row[0],np.round(row[1:],3))
plt.rcParams.update({'font.family':'Microsoft YaHei','font.size':11,'figure.facecolor':bg,
                     'axes.facecolor':bg,'axes.edgecolor':line,'axes.labelcolor':muted,
                     'text.color':fg,'xtick.color':muted,'ytick.color':muted,'axes.unicode_minus':False})
fig=plt.figure(figsize=(14,9.4),dpi=110)
fig.text(.052,.947,'脉内误差估计与距离聚焦验证',fontsize=20,weight='bold')
fig.text(.052,.902,'前 2,000 脉冲固定一组复系数    /    后 3,024 脉冲评估    /    以 39.065 MHz 为频率基准，两个有效时段分别展开相位',color=muted)
def panel(x,y,title):
    ax=fig.add_axes([x,y,.392,.25])
    ax.grid(alpha=.58,color=line,linewidth=.7)
    ax.set_axisbelow(True)
    ax.set_title(title,loc='left',fontsize=14,weight='bold',pad=14)
    return ax
a=panel(.081,.555,'静态参考的相对幅度')
b=panel(.571,.555,'扣除线性相位后的脉内变化')
c=panel(.081,.133,'交叉核对   /   另一频段的静态回波')
d=panel(.571,.133,'运动峰的距离半功率全宽   /   369 帧')
for ax in [a,b]:
    ax.set_xlim(0,200);ax.set_xlabel('脉内时间 (μs)')
    ax.axvspan(103,108.5,color=line,alpha=.5)
    ax.set_xticks(np.arange(0,201,25))
a.plot(t,np.where(valid,relative,np.nan),color=aqua,lw=1.9)
a.set_ylim(-65,4);a.set_ylabel('相对全脉内峰值 (dB)')
b.plot(t,u,color=yellow,lw=2)
b.set_ylabel('相位变化 (周)')
b.axhline(0,lw=1,color=muted,ls=':')
sel=(f>39.9)&(f<40.3)
for key,col,lab in zip(['raw','phase','mild'],[orange,aqua,yellow],['未补偿','仅校相','幅相补偿']):
    y=abs(s[key][sel])
    c.plot(f[sel],20*np.log10(np.maximum(y/y.max(),1.e-8)),label=lab,color=col,lw=1.5)
    w=data[key][:,7]
    d.plot(np.sort(w),100*np.arange(1,len(w)+1)/len(w),label=lab+'   %.2f cm'%np.median(w),color=col,lw=2.1)
    d.scatter(np.median(w),50,c=col,s=30,zorder=4)
c.set_ylim(-38,2);c.set_xlim(39.9,40.3)
c.set_xticks(np.arange(39.9,40.31,.1))
c.set_xlabel('拍频 (MHz)');c.set_ylabel('相对各自峰值 (dB)')
c.legend(loc='lower right',facecolor=bg,framealpha=.88,edgecolor=line,fontsize=10)
d.set_ylim(0,100);d.set_xlim(0,18);d.axhline(50,color=muted,lw=1,ls=':')
d.set_ylabel('累计帧数占比 (%)');d.set_xlabel('距离峰宽 (cm)')
d.legend(loc='lower right',facecolor=bg,framealpha=.9,edgecolor=line,fontsize=10)
fig.text(.052,.035,'阴影为换路屏蔽区。相位曲线的分段零点只用于显示。运动峰取多普勒绝对值 ≥ 25 Hz 的最强局部峰，峰宽不能直接等同于系统分辨率。',fontsize=11,color=muted)
fig.savefig(root/'estimate.png')
plt.close(fig)
