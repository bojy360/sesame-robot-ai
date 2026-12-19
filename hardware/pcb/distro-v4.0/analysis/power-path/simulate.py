#!/usr/bin/env python3
"""边充边玩平均直流模型：ngspice求解，不修改PCB/原理图/生产sim.json。
运行：python3 simulate.py。仅依赖KiCad随附Python和libngspice。
不是TI开关宏模型；效率、线路电阻均显式扫描，不是测得参数。
"""
import ctypes as ct, itertools, json, math, pathlib, csv
ROOT=pathlib.Path(__file__).resolve().parent
LIB='/Applications/KiCad/KiCad.app/Contents/PlugIns/sim/libngspice.0.dylib'
LOG=[]
SEND=ct.CFUNCTYPE(ct.c_int,ct.c_char_p,ct.c_int,ct.c_void_p)(lambda s,i,u: LOG.append(s.decode(errors='replace')) or 0)
STAT=ct.CFUNCTYPE(ct.c_int,ct.c_char_p,ct.c_int,ct.c_void_p)(lambda s,i,u:0)
EXIT=ct.CFUNCTYPE(ct.c_int,ct.c_int,ct.c_bool,ct.c_bool,ct.c_int,ct.c_void_p)(lambda a,b,c,i,u:0)
class Vec(ct.Structure):
 _fields_=[('name',ct.c_char_p),('type',ct.c_int),('flags',ct.c_short),('real',ct.POINTER(ct.c_double)),('complex',ct.c_void_p),('length',ct.c_int)]
ng=ct.CDLL(LIB);ng.ngSpice_Init(SEND,STAT,EXIT,None,None,None,None)
ng.ngSpice_Circ.argtypes=[ct.POINTER(ct.c_char_p)];ng.ngSpice_Command.argtypes=[ct.c_char_p]
ng.ngSpice_CurPlot.restype=ct.c_char_p;ng.ngSpice_AllVecs.argtypes=[ct.c_char_p];ng.ngSpice_AllVecs.restype=ct.POINTER(ct.c_char_p)
ng.ngGet_Vec_Info.argtypes=[ct.c_char_p];ng.ngGet_Vec_Info.restype=ct.POINTER(Vec)
def run(lines):
 LOG.clear();ng.ngSpice_Command(b'destroy all');ng.ngSpice_Command(b'remcirc')
 b=[x.encode() for x in lines];arr=(ct.c_char_p*(len(b)+1))(*b,None)
 if ng.ngSpice_Circ(arr)!=0:raise RuntimeError(LOG[-12:])
 ng.ngSpice_Command(b'run');plot=ng.ngSpice_CurPlot();out={}
 if plot and plot.startswith(b'op'):
  names=ng.ngSpice_AllVecs(plot);i=0
  while names[i]:
   ptr=ng.ngGet_Vec_Info(plot+b'.'+names[i])
   if ptr and ptr.contents.real and ptr.contents.length:out[names[i].decode()]=ptr.contents.real[0]
   i+=1
 if not out or not all(math.isfinite(v) for v in out.values()) or any('aborted' in x or 'doAnalyses:' in x for x in LOG):raise RuntimeError(LOG[-12:])
 return out
# 固定板上值来自AIMech当前端点查询，非按网络名猜测。
# R17:3V3->ILIM 10k 1%; R18:ILIM->GND 9.1k 1%.
# 保守±5%作为输入限流灵敏度，不能替代ILIM ADC全误差界。
def ilim(v33,r17=10000,r18=9100):return max(.1,(v33*r18/(r17+r18)-1)/.8)
def circuit(p):
 # 合理的平均控制模型：USB功率受IINDPM/VINDPM限制，优先系统；
 # 剩余功率通过BATFET充电；不足时电池经导通电阻补流。
 cap=f'max(0,{p["eta_usb"]}*v(vbus)*min({p["ilim"]},max(0,(v(vbus)-4.3)/0.05)))'
 ctl=f'max(0,min(({cap})/max(v(sys),1),20*(max(7.0,v(bat)+0.2)-v(sys))))'
 bat=f'(v(sys)>v(bat) ? min({p["ichg"]},min(max(0,(8.4-v(bat))*20),max(0,(v(sys)-v(bat))*20))) : (v(sys)-v(bat))/0.02)'
 power=p['servo_a']*5.76/p['eta_buck']+p['other_w']
 return ['AIMech 边充边玩平均直流功率路径，非厂家开关模型',
 f'Vusb usb 0 {p["usb_v"]}',f'Rusb usb vbus {p["usb_r"]}',
 f'Voc cell 0 {p["battery_v"]}',f'Rcell cell bat {p["battery_r"]}',
 f'Bcharger 0 sys I={ctl}',f'Binput vbus 0 I=v(sys)*({ctl})/({p["eta_usb"]}*max(v(vbus),0.5))',
 f'Bbat sys bat I={bat}',f'Rswitch sys vsys {p["switch_r"]}',
 f'Bload vsys 0 I={power}*max(0,v(vsys))/(max(v(vsys),6.4)*max(v(vsys),6.4))',
 f'.nodeset v(sys)={p["battery_v"]} v(vsys)={p["battery_v"]} v(bat)={p["battery_v"]}',
 '.options reltol=1e-7 abstol=1e-10 gmin=1e-10', '.op','.end']
def evaluate(p):
 lines=circuit(p)
 try:v=run(lines)
 except Exception as e:return dict(**p,solver='failed',error=str(e))
 # B源电流由相同方程恢复；独立用电源支路电流核对守恒。
 ibat=v['voc#branch'];ibus=-v['vusb#branch'];iload=(v['sys']-v['vsys'])/p['switch_r']
 pbat=v['bat']*ibat;psys=v['vsys']*iload;pfet=(v['sys']-v['bat'])*ibat
 pcharger=v['vbus']*ibus*p['eta_usb'];residual=pcharger-pbat-pfet-v['sys']*iload
 # 0.9占空比只作降压余量压力假设，不声称其为U2保证最大占空比。
 flags=[]
 if ibat>.8+1e-5:flags.append('电池充电>0.8A')
 if ibat<-3-1e-5:flags.append('电池持续放电>3A')
 if iload>3:flags.append('外接开关>3A')
 if p['servo_a']>5:flags.append('舵机需求>U2标称5A')
 if v['vsys']<5.76/.9:flags.append('降压余量不足，模型负载已折返，未满足请求功率')
 if abs(residual)>1e-4:flags.append('功率守恒未满足')
 return dict(**p,solver='ok',sys_v=v['sys'],vsys_v=v['vsys'],battery_terminal_v=v['bat'],usb_terminal_v=v['vbus'],usb_a=ibus,battery_charge_a=ibat,system_a=iload,
  battery_resistor_w=ibat**2*p['battery_r'],switch_wire_w=iload**2*p['switch_r'],batfet_model_w=pfet,
  charger_conversion_loss_w=v['vbus']*ibus*(1-p['eta_usb']),power_residual_w=residual,
  mode='充电' if ibat>0.01 else '电池补流' if ibat<-.01 else '近似平衡',flags=flags,
  thermalStatus='未验证：电池内阻、热阻与壳内散热参数均未实测，损耗不是温度或起火判据')
def main():
 base=dict(usb_v=5.,usb_r=.2,battery_v=7.4,battery_r=.1,switch_r=.05,eta_usb=.9,eta_buck=.9,ichg=1.,ilim=ilim(3.318),other_w=1.5,servo_a=0.)
 rows=[]
 # 其他功率含逻辑/外设折算到VSYS的压力值，未作为真实耗电声明。
 for bv,sa,other,loss in itertools.product([6.,6.8,7.4,8.4],[0,.5,1,2,3,4,5,9.46],[.5,1.5,3.],['nominal','lossy']):
  p=dict(base,battery_v=bv,servo_a=sa,other_w=other)
  if loss=='lossy':p.update(usb_v=4.75,usb_r=.5,battery_r=.3,switch_r=.15,eta_usb=.8,eta_buck=.8)
  p['corner']=loss;rows.append(evaluate(p))
 # 按真实分压及阻值误差扫描无负载充电上界，另含输入限流失效压力。
 charging=[]
 for bv,uv,v33,a,b in itertools.product([5.8,6.,6.8,7.4,8.4],[4.75,5.25],[3.25,3.318,3.40],[.99,1.01],[.99,1.01]):
  for accuracy in [.95,1.05]:
   p=dict(base,battery_v=bv,usb_v=uv,ilim=ilim(v33,10000*a,9100*b)*accuracy,servo_a=0,other_w=0,usb_r=.05,battery_r=.02,eta_usb=1.0)
   p['corner']='充电分压灵敏度，USB转换效率按100%作上界压力';charging.append(evaluate(p))
 fault=evaluate(dict(base,battery_v=6.,ilim=3.,other_w=0,servo_a=0,corner='输入限流失效/配置被改，非正常工况'))
 passed=[x for x in rows+charging if x['solver']=='ok']
 assert len(passed)>0
 assert max(abs(x['power_residual_w']) for x in passed)<1e-4
 # 变化方向验证：负载增大时应从充电转为补流，不是两个理想电源并联。
 nominal=[x for x in rows if x['solver']=='ok' and x['battery_v']==7.4 and x['other_w']==1.5 and x['corner']=='nominal']
 assert nominal[0]['battery_charge_a']>0
 assert next(x for x in nominal if x['servo_a']==2)['battery_charge_a']<0
 # 独立解析校验：USB断开时，电池串联电阻驱动恒功率负载的高压根。
 check=dict(base,usb_v=0.,servo_a=.5,other_w=1.5)
 analytical_power=check['servo_a']*5.76/check['eta_buck']+check['other_w']
 resistance=check['battery_r']+.02+check['switch_r']
 expected=(check['battery_v']+math.sqrt(check['battery_v']**2-4*resistance*analytical_power))/2
 actual=evaluate(check)
 assert actual['solver']=='ok' and abs(actual['vsys_v']-expected)<1e-5
 summary={'scope':'ngspice平均直流功率路径压力扫描，不是TI开关级宏模型或整板功能放行',
 'sources':['https://www.ti.com/lit/gpn/BQ25798','../../docs/hardware-source-audit-20261114.json'],
 'fixedTopology':{'U9':'BQ25798','R16_ohm':6040,'R17_ohm':10000,'R18_ohm':9100,'ILIMPullup':'3V3','TS':'REGN分压固定常温，无电池NTC','switch':'SYS到VSYS外接开关'},
 'assumptions':{'battery_series_r_ohm':[.1,.3],'switch_and_wire_r_ohm':[.05,.15],'charger_efficiency':[.8,.9],'buck_efficiency':[.8,.9],'other_load_w':[.5,1.5,3.],'batfet_r_ohm':.02,'loadFoldback':'VSYS低于6.4V后用电阻型折返保证数值有界；此时请求功率未满足，判为不可用，非实际U2欠压动态','sys_regulation_rule':'max(7.0V,VBAT+0.2V)，平均近似，不代表精确寄存器和全部模式','excluded':['开关纹波和环路稳定性','启动/USB插拔/舵机负载瞬态','电感饱和及有效电容','充电计时和完整CC/CV状态机','温升/热失控/电芯缺陷','PCB铜皮电流分布','外设真实最大电流','USB无电池/开关关闭模式的D4旁路，此报告仅USB+电池+开关闭合']},
 'operatingCases':len(rows),'chargingCases':len(charging),'solverFailed':sum(x['solver']!='ok' for x in rows+charging),
 'independentBatteryOnlyCheck':{'analyticalV':expected,'spiceV':actual['vsys_v'],'differenceV':actual['vsys_v']-expected},
 'maxEnergyResidualW':max(abs(x['power_residual_w']) for x in passed),
 'maxChargingAUnderScannedCorners':max(x['battery_charge_a'] for x in charging if x['solver']=='ok'),
 'chargingCasesOver08A':sum('电池充电>0.8A' in x.get('flags',[]) for x in charging),
 'nominal7V4Other1W5':nominal,'limitFailureStress':fault,
 'notFireSafetyVerified':True,'electricalFunctionVerified':False}
 (ROOT/'results.json').write_text(json.dumps(dict(summary=summary,operating=rows,charging=charging),ensure_ascii=False,indent=2)+'\n')
 (ROOT/'nominal.cir').write_text('\n'.join(circuit(base))+'\n')
 with (ROOT/'operating.csv').open('w',newline='') as f:
  keys=list(dict.fromkeys(k for r in rows for k in r));w=csv.DictWriter(f,fieldnames=keys);w.writeheader();w.writerows(rows)
 print(json.dumps(summary,ensure_ascii=False,indent=2))
if __name__=='__main__':main()
