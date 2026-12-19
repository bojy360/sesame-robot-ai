#!/usr/bin/env python3
"""独立检查TI电压域模型和供电端功率；不得把功率不可信宏模型与线阻闭环。"""
import transient as tr, pathlib,json,csv,sys
ROOT=pathlib.Path(__file__).resolve().parent
load=float(sys.argv[1]) if len(sys.argv)>1 else 3.
name='vendor_stiff_'+str(int(load))+'A'
pwl=f'PWL(0 0 3m 0 3.01m 1 7m 1 7.01m {load} 10m {load} 10.01m 1 12m 1)'
lines=tr.circuit(name,load=pwl,rs=1e-6)
(ROOT/(name+'.cir')).write_text('\n'.join(lines)+'\n')
try:
 d=tr.run_tran(lines)
 def integrate(fn,start,end):
  total=duration=0.
  for i in range(1,len(d['time'])):
   a=d['time'][i-1];b=d['time'][i]
   if a<start or b>end:continue
   total+=(b-a)*(fn(i-1)+fn(i))/2;duration+=b-a
  return total/duration
 windows=[]
 for a,b,current in [(.006,.0069,1),(.008,.0099,load),(.011,.012,1)]:
  pin=integrate(lambda i:-d['vin'][i]*d['vsource#branch'][i],a,b)
  pout=integrate(lambda i:d['out'][i]*current,a,b)
  v=[d['out'][i] for i,t in enumerate(d['time']) if a<=t<=b]
  windows.append({'startS':a,'endS':b,'loadA':current,'minV':min(v),'maxV':max(v),'meanV':integrate(lambda i:d['out'][i],a,b),'inputPowerFromMacroW':pin,'outputPowerW':pout,'apparentEfficiency':pout/pin if pin else None})
 stride=max(1,len(d['time'])//6000)
 with (ROOT/(name+'.csv')).open('w',newline='') as f:
  keys=list(d);w=csv.writer(f);w.writerow(keys)
  for i in range(0,len(d['time']),stride):w.writerow([d[k][i] for k in keys])
 result={'case':name,'solver':'ok','windows':windows,'postStartupMinimumV':min(d['out'][i] for i,t in enumerate(d['time']) if t>=.006),'postStartupMaximumV':max(d['out'][i] for i,t in enumerate(d['time']) if t>=.006),'scope':'理想刚性7.4V输入下的电压域基准，不能用于输入电流或真实线阻加载验证；未等价校验原生PSpice','sampleCount':len(d['time'])}
except Exception as e:result={'case':name,'solver':'failed','error':str(e)}
(ROOT/(name+'_validation.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n');print(json.dumps(result,ensure_ascii=False),flush=True)
