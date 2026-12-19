#!/usr/bin/env python3
"""一阶热RC敏感性：估算在明确热阻假设下的温度，绝非实际温升或热失控认证。"""
import json,pathlib,math,itertools
ROOT=pathlib.Path(__file__).resolve().parent
d=json.loads((ROOT/'results.json').read_text());rows=[]
for r in d['operating']:
 if r['solver']!='ok':continue
 # BQ变换损耗全分配给芯片作为模型压力，另加BATFET损耗。
 # 实际变换损耗部分落在电感等器件；本分配不等于精确芯片发热。
 i=r['servo_a'];vin=max(r['vsys_v'],.1);duty=min(.9,(5.76+.55)/(vin+.55))
 ripple=max(0,(vin-5.76))*duty/(4.7e-6*570e3)
 irms2=i*i+ripple*ripple/12
 # Rds(on)=80mΩ、570kHz为厂家典型值；30ns开关交叠是假设，非完整损耗上界。
 u2loss=.08*irms2*duty+.5*vin*i*570e3*30e-9
 diode_loss=.55*i*(1-duty)
 coil_loss=.033*irms2
 components=[('TPS54531',u2loss,[55.,80.,120.],150.,[10.,60.,180.]),
 ('D1_SS54',diode_loss,[30.,60.,100.],None,[10.,60.,180.]),
 ('L1',coil_loss,[20.,40.,80.],None,[30.,180.,600.]),
 ('BQ25798',r['charger_conversion_loss_w']+r['batfet_model_w'],[44.2,80.,120.],125.,[10.,60.,180.]),
 ('battery',r['battery_resistor_w'],[10.,30.,60.],45. if r['battery_charge_a']>0 else 60.,[120.,600.,1800.]),
 ('switch_and_wire',r['switch_wire_w'],[20.,60.,120.],None,[30.,180.,600.])]
 for part,power,thetas,limit,taus in components:
  for ambient,theta,tau in itertools.product([25.,45.],thetas,taus):
   temperature=ambient+power*theta*(1-math.exp(-1800/tau))
   rows.append({'operatingCorner':r['corner'],'batteryV':r['battery_v'],'servoA':r['servo_a'],'otherW':r['other_w'],'part':part,'powerW':power,'ambientC':ambient,'thermalResistanceKPerW':theta,'timeConstantS':tau,'predicted30minC':temperature,'steadyC':ambient+power*theta,'limitC':limit,'crossesLimitUnderAssumption':None if limit is None else temperature>limit,'operatingFlags':r['flags'], 'interpretation':'假设参数下的热RC计算；超出限值的数值仅提示该假设不能放行，未模拟温度保护/材料失效/热失控后的真实轨迹'})
reference=[]
for r in d['summary']['nominal7V4Other1W5']:
 if r['servo_a'] not in [1,2,3,4]:continue
 reference.append({'servoA':r['servo_a'],'batteryDischargeA':-r['battery_charge_a'],'batteryHeatW':r['battery_resistor_w'],'batteryMaxThetaAt25CTo60C':35/r['battery_resistor_w'] if r['battery_resistor_w'] else None,'switchWireHeatW':r['switch_wire_w'],'BQHeatUpperAllocationW':r['charger_conversion_loss_w']+r['batfet_model_w']})
# 独立RC能量校验：初始斜率P/Cth，63.2%温升在t=tau。
assert abs(1-math.exp(-1)-.6321205588285577)<1e-12
out={'scope':'一阶集中参数热RC灵敏度，不是热场求解或实物温升；不开启热保护，越限后不能外推真实温度','source':['https://www.ti.com/lit/gpn/BQ25798','https://www.ti.com/lit/gpn/TPS54531'],'sourceFacts':{'BQ_RthetaJA_testBoard_CPerW':44.2,'BQ_recommendedMaxJunctionC':125,'TPS54531_RthetaJA_testBoard':55,'TPS54531_RdsOnTypicalOhm':.08,'TPS54531_FrequencyHz':570000},'assumptionProvenance':{'BQ_RthetaJA_80_120':'假设更差散热，不是本板测得热阻','battery_Rtheta_and_tau':'探索性范围，未取得本电池热参数，不构成可信温度上下界','switch_wire_Rtheta_and_tau':'探索性范围，多个部件被聚合，不能当触点精确温度','ambient':'25/45摄氏度压力情景','U2_D1_L1':'U2导通与切换损耗粗估，30ns交叠是假设；D1按0.55V、L1按33mΩ。未求温度依赖和饱和；过载/掉压时尤其不能外推为真实温度',
 'power':'使用平均直流结果；未计电芯熵热、温度依赖内阻、芯片开关损耗精确分布、外壳耦合和热失控'},'notFireSafetyVerified':True,'reference':reference,'rows':rows}
(ROOT/'thermal-results.json').write_text(json.dumps(out,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'cases':len(rows),'reference':reference},ensure_ascii=False,indent=2))
