#!/usr/bin/env python3
import pathlib,json,html,csv,hashlib,math
r=pathlib.Path(__file__).resolve().parent
cases=[json.loads(p.read_text()) for p in sorted(r.glob('*_metrics.json'))]
for c in cases:
 if c['solver']=='ok':
  d=list(csv.DictReader((r/(c['case']+'.csv')).open()));c['sampledMinVIN']=min(float(x['vin']) for x in d if float(x['time'])>.006)
  c['assessment']='诊断曲线：宏模型输入功率未校准，不作为实板掉压或通过依据'
  c['qualifiedForHardwareConclusion']=False
 else:c['assessment']='数值未完成，不判电路通过或失败'
hot=json.loads((r/'usb-hotplug-results.json').read_text());heat=json.loads((r/'thermal-results.json').read_text())
reference=[]
for part,tau in [('BQ25798',60),('TPS54531',60),('battery',600)]:
 rows=[x for x in heat['rows'] if x['operatingCorner']=='nominal' and x['batteryV']==7.4 and x['servoA']==2 and x['otherW']==1.5 and x['part']==part and x['ambientC']==25 and x['timeConstantS']==tau]
 reference.append({'part':part,'powerW':rows[0]['powerW'],'minimumAssumed30minC':min(x['predicted30minC'] for x in rows),'maximumAssumed30minC':max(x['predicted30minC'] for x in rows),'meaning':'假设热参数下范围，未保证包围真实温度'})
# 无负载二阶RLC阶跃的解析峰值，100Ω负载只轻微改变阻尼；检查数量级与频率。
a=.1/(2*math.sqrt(1e-6/2e-6));peak=5.25*(1+math.exp(-math.pi*a/math.sqrt(1-a*a)))
actual=next(x['peakVBUS'] for x in hot['rows'] if x['wireR']==.1 and x['wireL']==1e-6 and x['effectiveInputC']==2e-6)
assert abs(peak-actual)/peak<.02
model=r/'vendor/TPS54531/TPS54531_PSPICE_TRANS/TPS54531_TRANS.LIB'
summary={'scope':'预打板诊断记录；旧串源电阻模型输入功率未校准，撤回其作为实板定量掉压依据；没有验证实物温升/不起火','vendorModel':{'source':'https://www.ti.com/lit/zip/SLVM872','model':'TPS54531_TRANS 2013-05-10 Final1.0','sha256':hashlib.sha256(model.read_bytes()).hexdigest(),'engine':'KiCad libngspice PSpice兼容模式，加载KiCad随附XSPICE code models','substitutions':['SS54近似模型','电容ESR灵敏度假设','上游电压和线路阻抗边界']},'transientCases':cases,'hotPlugCases':len(hot['rows']),'maxHotPlugVBUS':max(x['peakVBUS'] for x in hot['rows']),'rlcCrossCheck':{'unloadedAnalyticalPeakV':peak,'spiceLoadedPeakV':actual,'relativeDifference':abs(peak-actual)/peak},'thermalReference':reference,'unverified':['BQ25798完整启动/USB插拔接管瞬态，官方产品页未找到可下载瞬态模型','3V3转换器及整板复位/固件时序','未知热阻、线束阻抗和实际负载条件下的温升','电池温度保护缺失；未模拟电芯缺陷和热失控','未完成的PSpice兼容运行不能算电路通过'],'electricalFunctionVerified':False,'fireSafetyVerified':False}
(r/'dynamic-summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
def esc(s):return html.escape(str(s))
table=''.join('<tr>'+''.join('<td>'+esc(v)+'</td>' for v in [c['case'],c['solver'],f"{c['minAfter6msV']:.3f}–{c['maxAfter6msV']:.3f}V" if c['solver']=='ok' else '—',f"{c['inductorPeakA']:.2f}A" if c['solver']=='ok' else '—',c['assessment']])+'</tr>' for c in cases)
th=''.join(f"<tr><td>{esc(x['part'])}</td><td>{x['powerW']:.3f}W</td><td>{x['minimumAssumed30minC']:.1f}–{x['maximumAssumed30minC']:.1f}℃</td></tr>" for x in reference)
body=f'''<!doctype html><html lang="zh"><meta charset="utf-8"><title>边充边玩：瞬态与热风险</title><style>body{{font:16px/1.7 system-ui;max-width:1080px;margin:40px auto;padding:0 24px;color:#26323d}}table{{border-collapse:collapse;width:100%;font-size:14px}}td,th{{padding:10px;border-bottom:1px solid #ddd;text-align:left}}.note{{background:#fff2d4;border-left:4px solid #bf7d00;padding:16px}}img{{width:100%}}code{{overflow-wrap:anywhere}}li{{margin:8px 0}}</style><h1>边充边玩：瞬态与热风险</h1><p>2026-11-14 · 不修改原板、原理图或固件</p><p class="note">更正：复核发现TI宏模型输入功率显著偏高，串入源电阻后可能放大掉压。旧2.85V/3.01V曲线保留作诊断记录，撤回其作为实板必然故障的依据。当前应阅读后续打板前审查与模型基准校验，不能据本页放行或改板。</p>
<h2>官方开关模型</h2><p>使用TI公开未加密TPS54531瞬态模型，接入当前板上4.7µH电感（33mΩ）、820µF+22µF输出电容、62k/10k反馈、33k/3.3nF/47pF补偿、10nF软启动。负载在3ms接入，阶跃在7ms增加、10ms恢复。输入范围及参数见各.cir。SS54采用近似模型，ESR、线路阻抗为压力假设。此部分只覆盖U2舵机降压，不是BQ25798厂家瞬态模型，也未覆盖逻辑3V3启动。</p><table><tr><th>工况</th><th>求解</th><th>6ms之后输出极值</th><th>全程电感峰值</th><th>解释</th></tr>{table}</table>
<p>数值不收敛的完整错误保存在各_metrics.json。重试保留原失败记录，不能用收敛标志代替物理有效性。</p><h2>波形</h2><img src="transient-waveforms.png" alt="启动、负载阶跃与USB边界模型波形"><p>红色虚线为舵机资料的4.8–6V工作范围，启动前的零电压不据此判错。CSV为显示抽样；表中极值来自完整求解采样。</p>
<h2>USB插入/拔出</h2><p>12组线缆RLC插入边界最高VBUS约{summary['maxHotPlugVBUS']:.2f}V。线缆R=0.1/0.5Ω、L=0.3/1µH、有效输入电容2/4.72/10µF，接通边沿10ns。未加入真实源限流、接触弹跳和电容ESR，因此不能认定为实板必然峰值或完备最坏上界。解析无负载峰值与100Ω负载SPICE峰值相差{summary['rlcCrossCheck']['relativeDifference']:.2%}。</p><p>上游电压7.4→7.6→7.2V用来验证U2对电压切换的响应，不能证明BQ25798会输出这种波形或保证无缝接管。较低输入6.8V的原尝试若不收敛，列为未验证。</p>
<h2>热RC敏感性</h2><p>例：电池7.4V、舵机轨2A、其余负载折算1.5W、25℃环境。以不同假设热阻/时间常数算30分钟温度：</p><table><tr><th>部位</th><th>模型损耗</th><th>假设参数下温度</th></tr>{th}</table><p class="note">上表不是实际温升，也不是可信温度上下界。BQ/TPS最低热阻来自厂家测试板，不能直接当成本板热阻；电池热参数未知。高于限值的组合只表示对应假设不能放行，未模拟温度保护/失效后轨迹。</p><p>热计算已覆盖BQ25798、TPS54531、D1、L1、电池与开关线束。芯片切换损耗、热阻与电池内阻含假设；完整参数在thermal-results.json。TS固定常温的设计仍不能感知真实电池过热，仿真不会补上这项保护。</p>
<h2>文件与复现</h2><p><a href="transient.py">TI模型瞬态脚本</a> · <a href="usb_hotplug.py">USB插入包络脚本</a> · <a href="thermal.py">热RC脚本</a> · <a href="dynamic-summary.json">汇总数据</a> · <a href="thermal-results.json">热参数与结果</a></p><p><code>/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3 transient.py 工况名</code>；USB和热脚本同样使用Python运行。plot_results.py需matplotlib。原始TI模型：<a href="https://www.ti.com/product/TPS54531">官方模型页</a>；<a href="https://www.ti.com/lit/gpn/BQ25798">BQ25798手册</a>。</p></html>'''
(r/'dynamic-report.html').write_text(body)
print(json.dumps({'cases':[(c['case'],c['solver']) for c in cases],'report':str(r/'dynamic-report.html')},ensure_ascii=False))
