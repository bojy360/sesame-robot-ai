from pathlib import Path
import csv
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
r=Path(__file__).resolve().parents[2];ev=r/'simulation/transient-compatibility';fig,ax=plt.subplots(2,1,figsize=(10.5,7),layout='constrained');colors=['#0072B2','#009E73','#D55E00','#CC79A7','#707070','#E69F00','#111111'];names=['6.4 V nominal','8.45 V nominal','High feedback corner','Low feedback corner','High C / low ESR','6.4 V / high setpoint / 200 mOhm','Low corner / 1 us step']
for label,name,color in zip(['low','full','upper','lower','lowesr','dropout','faststep'],names,colors):
 rows=list(csv.DictReader((ev/f'{label}-plot.csv').open()));t=[float(v['time_s'])*1000 for v in rows];y=[float(v['vout_v']) for v in rows]
 ax[0].plot(t,y,label=name,color=color,lw=.8,alpha=.9);ax[1].plot(t,y,color=color,lw=.8)
for a in ax:
 a.grid(alpha=.2);a.set_ylabel('Output voltage (V)');a.set_xlabel('Time (ms)')
ax[0].set(xlim=(0,8),ylim=(0,6.1),title='Startup and load step');ax[0].legend(loc='lower right',fontsize=8,ncol=2);ax[1].set(xlim=(5.8,7.5),ylim=(4.8,6.0),title='Load step: 0.55 A to 2.30 A over 100 us (fast case: 1 us)');ax[1].axvspan(6,6.1,color='#bbbbbb',alpha=.2);ax[1].axhline(4.8,color='#777777',ls='--',lw=.7);ax[1].axhline(6,color='#777777',ls='--',lw=.7)
fig.suptitle('TPS54531 engineering model - completed transient cases',fontsize=13);fig.savefig(r/'reports/transient-compatibility.png',dpi=170);fig.savefig(r/'reports/transient-compatibility.svg');print('saved plot')
