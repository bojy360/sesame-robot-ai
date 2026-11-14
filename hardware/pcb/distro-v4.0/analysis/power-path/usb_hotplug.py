#!/usr/bin/env python3
"""USB线缆RLC热插入包络；不包含USB端口保护、连接器弹跳及完整整板路径。"""
import transient as tr,itertools,json,pathlib,csv
ROOT=pathlib.Path(__file__).resolve().parent
rows=[]
for r,l,c in itertools.product([.1,.5],[.3e-6,1e-6],[2e-6,4.72e-6,10e-6]):
 deck=['USB hot plug passive RLC sensitivity','Vplug src 0 PWL(0 0 1u 0 1.01u 5.25 200u 5.25)',f'Rwire src wire {r}',f'Lwire wire vbus {l}',f'Cinput vbus 0 {c}','Rload vbus 0 100','.save v(vbus) i(lwire)','.options method=gear reltol=.0001','.tran 10n 200u 0 10n','.end']
 d=tr.run_tran(deck,.0002);row={'wireR':r,'wireL':l,'effectiveInputC':c,'peakVBUS':max(d['vbus']),'peakCableA':max(d['lwire#branch']),'minVBUS':min(d['vbus']),'scope':'只验证给定线缆RLC及源边沿条件；浪涌峰值不能按持续额定判断，也未验证真实USB端口过流响应'};rows.append(row)
 if r==.1 and l==1e-6 and c==2e-6:
  (ROOT/'usb-hotplug.cir').write_text('\n'.join(deck)+'\n')
  with (ROOT/'usb-hotplug.csv').open('w',newline='') as f:
   w=csv.writer(f);w.writerow(['time','VBUS','cableA']);w.writerows(zip(d['time'],d['vbus'],d['lwire#branch']))
# 保守未获响应时间期间的电容供电关系，与实际控制延时明确分开。
hold=[{'stepA':a,'unsupportedIntervalUs':us,'effectiveC_uF':cap,'requiredVoltageDropV':a*us/cap,'scope':'ΔV=ΔI×Δt/C，假定该段完全无上游增量供电；延时不是厂家保证值，不是预测实际输出跌落'} for a,us,cap in itertools.product([2,4],[10,50,100,500],[656,820,984])]
(ROOT/'usb-hotplug-results.json').write_text(json.dumps({'scope':'USB插入线缆RLC包络与输出电容保持需求；非BQ25798接管瞬态验证','rows':rows,'holdUpSensitivity':hold,'assumptions':'线缆R/L与USB上升沿为显式压力参数，实际板线未提取；输入电容采用2/4.72/10µF；电容ESR未加入，不能当完备最坏上界','fireSafetyVerified':False},ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'cases':len(rows),'maxVBUS':max(r['peakVBUS'] for r in rows),'maxCablePeakA':max(r['peakCableA'] for r in rows)},ensure_ascii=False))
