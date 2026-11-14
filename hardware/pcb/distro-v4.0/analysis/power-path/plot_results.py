#!/usr/bin/env python3
import matplotlib;matplotlib.use('Agg')
import matplotlib.pyplot as plt,matplotlib.font_manager as fm
from pathlib import Path
import csv,json
root=Path(__file__).resolve().parent
font=fm.FontProperties(fname='/System/Library/Fonts/STHeiti Light.ttc')
files=[('startup_1A.csv','out','TI模型：启动，1A负载'),('load_step_1_to_3A.csv','out','TI模型：1A→3A→1A'),('load_step_1_to_5A.csv','out','TI模型：1A→5A→1A'),('usb_line_boundary_7V4.csv','out','TI模型：上游7.4→7.6→7.2V'),('load_step_worst_C_ESR.csv','out','TI模型：小电容/高ESR/高线路阻抗'),('usb-hotplug.csv','VBUS','USB线缆RLC插入边界')]
files=[x for x in files if (root/x[0]).exists()]
fig,axes=plt.subplots(len(files),1,figsize=(10,2.5*len(files)),layout='constrained',squeeze=False)
for ax,(filename,ycol,title) in zip(axes[:,0],files):
 data=list(csv.DictReader((root/filename).open()));scale=1e6 if filename=='usb-hotplug.csv' else 1000
 ax.plot([float(x['time'])*scale for x in data],[float(x[ycol]) for x in data],lw=1)
 ax.set_title(title,fontproperties=font);ax.set_ylabel('电压 V',fontproperties=font);ax.set_xlabel('时间 µs' if scale==1e6 else '时间 ms',fontproperties=font);ax.grid(alpha=.25)
 if ycol=='out':ax.axhline(4.8,ls='--',c='#b53e3e',lw=.7);ax.axhline(6,ls='--',c='#b53e3e',lw=.7)
fig.savefig(root/'transient-waveforms.png',dpi=140)
