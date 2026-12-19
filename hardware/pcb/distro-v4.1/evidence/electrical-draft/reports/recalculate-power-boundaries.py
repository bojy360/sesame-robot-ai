"""Compute conditional energy/ripple bounds, never controller certification."""
import json,pathlib
root=pathlib.Path(__file__).resolve().parents[1]
result={'scope':'条件式储能与电感筛查，不模拟未知控制器闭环；预算/典型值不等于保证边界','rails':[]}
raw=json.loads((root/'reports/sim-lower-final.json').read_text())
rails={x['net']:x['voltage'] for x in raw['rails']};drops={x['net']:x['dropMV']/1000 for x in raw['nets']}
result['input']='sim-lower-final.json';result['inputSHA256']=__import__('hashlib').sha256((root/'reports/sim-lower-final.json').read_bytes()).hexdigest()
for name,vout,lower,step,load,fs,cap in [('3V3',3.18,3.0,.55042,.63042,500e3,200e-6),('/CAM_5V',5.,4.5,.42,.5,1.1e6,10e-6)]:
 vlow=rails[name];drop=drops[name];gdrop=drops['GND']
 margin=vlow-drop-gdrop-lower
 item={'rail':name,'initialStaticMarginV':margin,'minimumVoltageCriterionV':lower,'criterionBasis':'ESP32推荐3.0V' if name=='3V3' else '4.5V工程筛查，并非相机整机保证值','loadStepA':step,'nominalLocalCapacitanceF':cap,'effectiveCapacitanceGuarantee':None,'idealHoldUpAtNominalCapacitanceS':margin*cap/step,'requiredIdealCapacitanceAt50usF':step*50e-6/margin,'capacitorSensitivity':[],'inductorSensitivity':[]}
 for effective in [10e-6,20e-6,40e-6,80e-6,160e-6,200e-6]:
  item['capacitorSensitivity'].append({'assumedEffectiveCapacitanceF':effective,'maximumNoResponseTimeS':margin*effective/step,'assumedESROhm':.02,'maximumNoResponseTimeWith20mOhmESRS':max(0,margin-step*.02)*effective/step})
 for freq in [fs*.8,fs,fs*1.2]:
  ripple=vout*(1-vout/8.45)/(freq*3.76e-6)
  item['inductorSensitivity'].append({'assumedFrequencyHz':freq,'minimumInductanceH':3.76e-6,'ripplePeakToPeakA':ripple,'peakA':load+ripple/2,'assumption':'频率±20%敏感度不是厂家保证；仅连续导通条件公式，不覆盖PFM/启动/限流'})
 item['condition']='逻辑稳压器在负载阶跃后暂不补能的条件式预算' if name=='3V3' else '仅LM66100已关断且上游不能补能的隔离保持预算；不是AP63205正常负载阶跃模型'
 item['limitations']=['未含控制环恢复、芯片保证频率/时延、线缆、电容偏压温度容差、PCB/相机内部负载耦合、纹波与热。','相机LM66100上游141uF不能当作阻断后下游本地10uF；标称容量不是有效容量下限。']
 result['rails'].append(item)
(root/'reports/power-boundary-calculations.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
print([(x['rail'],x['initialStaticMarginV'],x['requiredIdealCapacitanceAt50usF'],x['idealHoldUpAtNominalCapacitanceS']) for x in result['rails']])
