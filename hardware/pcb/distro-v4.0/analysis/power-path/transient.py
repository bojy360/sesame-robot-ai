#!/usr/bin/env python3
"""TI TPS54531官方模型+实板外围参数瞬态；上游电压扰动为边界激励，非BQ25798动态模型。"""
import simulate as sp
import pathlib,json,csv,time,math,sys
ROOT=pathlib.Path(__file__).resolve().parent
MODEL=ROOT/'vendor/TPS54531/TPS54531_PSPICE_TRANS/TPS54531_TRANS.LIB'
for cm in pathlib.Path('/Applications/KiCad/KiCad.app/Contents/PlugIns/sim/ngspice').glob('*.cm'):
 sp.ng.ngSpice_Command(('codemodel '+str(cm)).encode())
sp.ng.ngSpice_Command(b'set ngbehavior=ps')
def run_tran(lines, end_time=.012):
 sp.LOG.clear();sp.ng.ngSpice_Command(b'destroy all');sp.ng.ngSpice_Command(b'remcirc')
 b=[x.encode() for x in lines];a=(sp.ct.c_char_p*(len(b)+1))(*b,None)
 rc=sp.ng.ngSpice_Circ(a)
 if rc:raise RuntimeError('\n'.join(sp.LOG[-25:]))
 rc=sp.ng.ngSpice_Command(b'run');plot=sp.ng.ngSpice_CurPlot();out={}
 if not plot or not plot.startswith(b'tran') or any('aborted' in x for x in sp.LOG):raise RuntimeError('\n'.join(sp.LOG[-25:]))
 names=sp.ng.ngSpice_AllVecs(plot);i=0
 while names[i]:
  p=sp.ng.ngGet_Vec_Info(plot+b'.'+names[i]);v=p.contents
  if v.real and v.length:out[names[i].decode()]=[v.real[j] for j in range(v.length)]
  i+=1
 if not out.get('time') or out['time'][-1]<end_time*.999:raise RuntimeError('瞬态未完成')
 return out

def circuit(name,vin='PWL(0 0 100u 0 200u 7.4 12m 7.4)',load='PWL(0 0 3m 0 3.01m 1 12m 1)',cout=820e-6,esr=.02,cin=20e-6,rs=.17):
 return ['TPS54531 vendor switching transient, PCB-extracted component values',
 f'.include "{MODEL}"',f'Vsource source 0 {vin}',f'Rsource source vin {rs}',f'Cin vin 0 {cin}',
 'XU2 boot comp en 0 ph ss vin fb TPS54531_TRANS',
 'Cboot boot ph 100n','Css ss 0 10n','Ccomp comp crc 3.3n','Rcomp crc 0 33k','Chf comp 0 47p',
 'Rtop out fb 62k','Rbottom fb 0 10k','Lout ph lx 4.7u','Rdcr lx out 0.033',
 'Dfree 0 ph SS54_APPROX','.model SS54_APPROX D(Is=20u N=1.1 Rs=.035 Cjo=500p Bv=40 Ibv=100u)',
 f'Resr out cap {esr}',f'Cbulk cap 0 {cout}','Ccer out 0 22u',f'Iload out 0 {load}','Rleak out 0 100k',
 '.save v(out) v(vin) v(ss) v(comp) i(lout) i(vsource)',
 '.options reltol=.003 abstol=1n vntol=10u method=gear itl4=100', '.tran .2u 12m 0 .2u','.end']
def main():
 cases=[
 ('startup_1A',{}),
 ('startup_3A',{'load':'PWL(0 0 3m 0 3.01m 3 12m 3)'}),
 ('load_step_1_to_3A',{'vin':'PWL(0 0 100u 0 200u 7.4 12m 7.4)','load':'PWL(0 0 3m 0 3.01m 1 7m 1 7.01m 3 10m 3 10.01m 1 12m 1)'}),
 ('load_step_1_to_3A_leakage_retry',{'load':'PWL(0 0 3m 0 3.01m 1 7m 1 7.01m 3 10m 3 10.01m 1 12m 1)'}),
 ('load_step_1_to_5A',{'load':'PWL(0 0 3m 0 3.01m 1 7m 1 7.01m 5 10m 5 10.01m 1 12m 1)'}),
 ('usb_unplug_boundary',{'vin':'PWL(0 0 100u 0 200u 7.6 7m 7.6 7.01m 6.8 12m 6.8)'}),
 ('usb_plug_boundary',{'vin':'PWL(0 0 100u 0 200u 6.8 5m 6.8 5.01m 7.6 9m 7.6 9.01m 6.8 12m 6.8)'}),
 ('usb_line_boundary_7V4',{'vin':'PWL(0 0 100u 0 200u 7.4 5m 7.4 5.01m 7.6 9m 7.6 9.01m 7.2 12m 7.2)'}),
 ('low_battery_6V',{'vin':'PWL(0 0 100u 0 200u 6 12m 6)'}),
 ('load_step_worst_C_ESR',{'cout':656e-6,'esr':.08,'cin':6e-6,'rs':.47,'load':'PWL(0 0 3m 0 3.01m 1 7m 1 7.01m 3 10m 3 10.01m 1 12m 1)'})]
 results=[]
 for name,args in cases:
  if len(sys.argv)>1 and name not in sys.argv[1:]:continue
  lines=circuit(name,**args)
  if name.endswith('_leakage_retry'):lines.insert(-2,'.options rshunt=1e12 gmin=1e-10')
  (ROOT/(name+'.cir')).write_text('\n'.join(lines)+'\n')
  started=time.time()
  try:
   data=run_tran(lines)
   indexes=[i for i,t in enumerate(data['time']) if t>=.006]
   vals=[data['out'][i] for i in indexes]
   tail=[data['out'][i] for i,t in enumerate(data['time']) if t>.011]
   r={'case':name,'solver':'ok','elapsed_s':time.time()-started,'minAfter6msV':min(vals),'maxAfter6msV':max(vals),'meanLast1msV':sum(tail)/len(tail),'inductorPeakA':max(data['lout#branch']), 'parameters':args}
   # 波形抽稀保存；精确极值取全采样。
   stride=max(1,len(data['time'])//6000)
   with (ROOT/(name+'.csv')).open('w',newline='') as f:
    keys=list(data);w=csv.writer(f);w.writerow(keys)
    for i in range(0,len(data['time']),stride):w.writerow([data[k][i] for k in keys])
  except Exception as e:r={'case':name,'solver':'failed','error':str(e),'parameters':args}
  (ROOT/(name+'_metrics.json')).write_text(json.dumps(r,ensure_ascii=False,indent=2)+'\n')
  results.append(r);print(json.dumps(r,ensure_ascii=False),flush=True)
 (ROOT/'transient-results.json').write_text(json.dumps({'scope':'TI TPS54531官方2013 PSpice模型，经ngspice兼容模式运行；BQ25798动态未建模，USB插拔只验证指定上游电压边界下U2响应','assumptions':['SS54为近似二极管模型，非厂家动态模型','C1 ESR .02/.08Ω为灵敏度假设；容量820µF及-20%为BOM参数','C9按22µF名义值；最差偏压衰减未验证','上游线阻、电压边界是压力激励，不是BQ25798实测波形','TI宏模型可能不含实际温度、制造公差和全部保护行为'],'cases':results},ensure_ascii=False,indent=2)+'\n')
if __name__=='__main__':main()
