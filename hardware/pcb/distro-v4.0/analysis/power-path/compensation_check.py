#!/usr/bin/env python3
"""理想电流模小信号补偿合理性筛查，不代替TI真实功率级的环路裕度验证。"""
import cmath,math,itertools,pathlib,json
root=pathlib.Path(__file__).resolve().parent
rows=[]
for current,cap,esr,gmps in itertools.product([1.,2.,3.,5.],[678e-6,842e-6,1006e-6],[.01,.02,.08],[10.,20.]):
 # Gmps=20A/V为厂家在12V测试的参数，10A/V仅灵敏度假设，非本板保证界。
 def loop(f):
  s=2j*math.pi*f;rl=5.76/current
  comp=(33000+1/(s*3.3e-9));comp=1/(1/comp+s*47e-12)
  plant=gmps*rl*(1+s*esr*cap)/(1+s*(rl+esr)*cap)
  return 92e-6*comp*plant*(.8/5.76)
 lastf=1.;last=abs(loop(lastf))-1;cross=None
 for i in range(1,2001):
  f=10**(i/2000*6);v=abs(loop(f))-1
  if last>=0 and v<0:
   lo=lastf;hi=f
   for k in range(50):
    mid=(lo+hi)/2
    if abs(loop(mid))>1:lo=mid
    else:hi=mid
   fc=(lo+hi)/2;cross={'crossoverHz':fc,'idealizedPhaseMarginDeg':180+cmath.phase(loop(fc))*180/math.pi};break
  lastf=f;last=v
 rows.append(dict(currentA=current,outputC_F=cap,ESR_ohm=esr,gmPowerAperV=gmps,**(cross or {'unresolved':True})))
out={'scope':'理想电流模RC传递函数的合理性检查，仅辅助诊断，不可用于真实环路放行','fixed':{'R14_ohm':33000,'C6_F':3.3e-9,'C19_F':47e-12,'compensatorZeroHz':1/(2*math.pi*33000*3.3e-9),'compensatorHighPoleApproxHz':1/(2*math.pi*33000*47e-12)},'source':'https://www.ti.com/lit/gpn/TPS54531','limitation':'未包含完整斜坡补偿、采样效应和低压占空比饱和。TI明确提示功率级可能偏离理想电流模，不能据此把真实相位裕度判为通过。','rows':rows,'conclusion':'当前参数不是仅凭Cout大于例程就可判错；先不修改补偿，待可靠功率级或原生PSpice基准解决后复核。'}
(root/'compensation-check.json').write_text(json.dumps(out,ensure_ascii=False,indent=2)+'\n')
print(min(x['crossoverHz'] for x in rows),max(x['crossoverHz'] for x in rows),min(x['idealizedPhaseMarginDeg'] for x in rows))
