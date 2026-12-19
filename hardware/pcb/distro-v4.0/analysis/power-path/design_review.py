#!/usr/bin/env python3
"""原板审查与候选参数计算；不修改KiCad文件。不以宏模型Pin来模拟电池压降。"""
import json,pathlib,itertools,math,html
ROOT=pathlib.Path(__file__).resolve().parent
# 正常USB5V，限流固定在原板约0.726A。功率效率为压力参数；下游损耗另计。
def operating(voc,servo,out,eta,other,rb,rw,usb):
 p=servo*out/eta+other;pu=(5-.726*.2)*.726*eta if usb else 0
 if p<=pu:
  sys=max(voc+.2,7.0);iq=p/sys;return {'batteryDischargeA':0,'systemCurrentA':iq,'vsysV':sys-iq*rw,'usbSurplusW':pu-p,'note':'只判定剩余功率，未求CC/CV充电状态'}
 def point(ib):
  sys=voc-ib*(rb+.02)
  if sys<=0:return None
  iq=ib+pu/sys;v=sys-iq*rw
  return v*iq-p,iq,v
 # 从高压分支寻找首个根，避免把塌陷低压解当工作点。
 a=0;pa=point(a)
 for j in range(1,10001):
  b=j*.002;pb=point(b)
  if pb is None:break
  if pa[0]*pb[0]<=0:
   for k in range(70):
    mid=(a+b)/2;pm=point(mid)
    if pm[0]>=0:b=mid
    else:a=mid
   ib=(a+b)/2;_,iq,v=point(ib)
   return {'batteryDischargeA':ib,'systemCurrentA':iq,'vsysV':v,'residualW':point(ib)[0]}
  a=b;pa=pb
 return None
rows=[]
for voc,servo,target,eta,rb,rw,usb in itertools.product([6.8,7.4,8.4],[1,2,3,4,5],[5.76,5.5,5.0],[.8,.9],[.1,.3],[.05,.15],[False,True]):
 r=operating(voc,servo,target,eta,1.5,rb,rw,usb)
 item=dict(batteryOCVV=voc,servoA=servo,targetV=target,efficiencyAssumption=eta,batteryR=rb,switchWireR=rw,usb=usb)
 if r:
  # TI Eq20的占空比边界；0.9为保证下限，Rds以0.15Ω压力取值，非低压全温保证。
  required=(target+servo*.033+.55)/.9+servo*.15-.55
  item.update(r,requiredBuckInputV=required,headroomV=r['vsysV']-required,batteryWithin3A=r['batteryDischargeA']<=3,switchWithin3A=r['systemCurrentA']<=3,regulatedPossible=r['vsysV']>=required)
 else:item['result']='功率预算未找到高压工作点'
 rows.append(item)
# 仅依赖器件公式的硬边界与误差审查。
review={'scope':'基于当前PCB端点、工程BOM和厂家规格的打板前电源审查；不是改板批准或整板放行',
 'correction':'旧动态报告的2.85V/3.01V由未经输入功率校验的TI宏模型串联源电阻得出，当前撤回其作为实板掉压定量依据；保留原始数据供追溯。',
 'findings':[
 {'id':'P1','topic':'充电温度保护','evidence':'R19/R20把TS固定为常温；PC003允许充电0–45℃，现有电路无法感知电池温度。','candidate':'用接触电池的NTC接入TS，按电池允许温区重算分压与JEITA设置；不能把芯片结温检测当电池温度。','pcbImpact':'需NTC线/焊盘及TS局部电路，可能移动或增加电阻；不改接口位置、板框和安装孔作为约束'},
 {'id':'P2','topic':'保险丝与3A路径保护配合','evidence':'电池持续3A、SW101标3A；F1是5A慢断，电池20±3A保护点不能代替3A持续保护。','candidate':'确定硬件总过流门限及关断延时，计入误差与启动浪涌；固件1s采样只能做状态管理。不能只换成3A保险丝就声称解决。','pcbImpact':'若增加电子限流/断电，需要局部增件与布线；保护应覆盖H4和D4汇合后的全部负载，不能漏掉USB经D4的旁路'},
 {'id':'P3','topic':'BQ25798有效电容量裕量','evidence':'C22 PMID为10µF0603，工程记录5V典型偏压后4.72µF；最低要求4µF。C25/C26/C27在SYS的偏压后总容量裕量也需复核。','candidate':'优先补足靠近PMID/SYS的有效陶瓷容量，再验证纹波；临时容量保守应力不能当厂家保证最小值。','pcbImpact':'候选并联一颗与C22同规格电容，及一颗SYS电容；数量/封装待基于真实直流偏压和温度资料定案'},
 {'id':'P4','topic':'电容布局位置','evidence':'C21距U9中心约16.6mm；C26约15.6mm、C27约19.6mm，C25较近。中心距离不是精确回路电感，但远端容量不能直接当芯片紧邻去耦。','candidate':'保留远端储能，在U9邻近布置关键去耦；按实测铜连接复核地回流，而不是只看DRC或一律禁止换层。','pcbImpact':'局部摆放与布线，实施前确认可用空间'},
 {'id':'P5','topic':'5.76V输出与低电量输入压差','evidence':'TPS54531最大占空比有限，MOSFET/电感/线束均有压降；额定5A不能代表6.8V电池下可稳压5.76V/5A。','candidate':'比较保留5.76V并限载/欠压关断、降低到5.5V、换低压差同步降压。降低电压会同步降低D2后摄像头电压，不能直接推荐写回。','pcbImpact':'调反馈不增件；加UVLO/换芯片视最终方案需要增件或局部改版'},
 {'id':'P6','topic':'充电参数与复位默认','evidence':'固件主要读状态；BQ复位默认1A充电，PC003最大0.8A；正常输入限流可限制实际充电，但不能把默认1A当作安全设定。','candidate':'显式设置0.4A候选值（含±5%仍<0.8A），保留外部输入限流，读取回校；核对上电、MCU未启动和看门狗超时的默认状态。','pcbImpact':'正常配置可能仅改固件；若要求复位失效安全须考虑CE等硬件控制，不能仅靠启动后写寄存器'},
 {'id':'P7','topic':'补偿网络不能套用参考电路','evidence':'现板Cout约842µF，明显大于TI例子的94µF；33k/3.3nF/47pF补偿尚无可靠环路裕度证据。大电容本身不保证稳定。','candidate':'先校准宏模型兼容性，再做环路增益/相位与阶跃对照。当前不因数值不收敛就修改补偿值。','pcbImpact':'若需调整仅替换现有R14/C6/C19；目前尚未确定需改'}],
 'voltageCandidates':[{'R2_kohm':62,'nominalV':.8*(1+62/10),'status':'原方案'}, {'R2_kohm':58.7,'nominalV':.8*(1+58.7/10),'status':'约5.50V，仅候选；摄像头供电需复核'}, {'R2_kohm':52.3,'nominalV':.8*(1+52.3/10),'status':'约4.98V，仅比较；不能沿用D2后5V摄像头供电假定'}],
 'capacitorSensitivity':[{'rail':'PMID','nominalBiasTypical_uF':4.72,'factorTolerance':.9,'factorTemperature':.85,'factorAgingAssumed':.95,'scenarioEffective_uF':4.72*.9*.85*.95,'minimum_uF':4,'meaning':'典型偏压曲线+压力系数的裕量筛查，不是厂家保证最小值','parallelTwoScenario_uF':2*4.72*.9*.85*.95}],
 'powerRows':rows,'sources':['https://www.ti.com/lit/gpn/TPS54531','https://www.ti.com/lit/gpn/BQ25798','../../docs/hardware-source-audit-20261114.json'],
 'releaseConditions':['关键器件规格与连接无未解决冲突','故障保护与电池/开关额定值配合，TS/复位/过流策略落实','声明工作范围内功率、压差、额定值及容差通过；不得只检典型值','可靠模型的启动/阶跃/插拔验证及未建模范围明确','修改获批后ERC/DRC/原理图PCB一致性复检','重新导出并反查生产文件；首板仍执行实物验证'],
 'electricalFunctionVerified':False,'originalPCBModified':False}
for x in rows:
 if 'residualW' in x:assert abs(x['residualW'])<1e-7
(ROOT/'preboard-review.json').write_text(json.dumps(review,ensure_ascii=False,indent=2)+'\n')
print('rows',len(rows),'findings',len(review['findings']))
for v in [5.76,5.5,5.0]:
 x=next(x for x in rows if x['batteryOCVV']==6.8 and x['servoA']==2 and x['targetV']==v and x['efficiencyAssumption']==.9 and x['batteryR']==.1 and x['switchWireR']==.05 and x['usb'])
 print(v,x)
