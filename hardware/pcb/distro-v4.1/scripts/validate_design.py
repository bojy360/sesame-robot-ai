#!/usr/bin/env python3
"""导出真实 KiCad 网表，校核 V4.1 电路意图及 既有受保护接口及已批准相机内移位置。只读，不修改 CAD。"""
from pathlib import Path
import xml.etree.ElementTree as ET
import json,re,subprocess,hashlib
root=Path(__file__).resolve().parents[1]; pcb=root/'kicad'/'sesame-distro-v4.1.kicad_pcb';sch=pcb.with_suffix('.kicad_sch');baseline=root.parent/'distro-v4.0'/'kicad'
cli='/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli';reports=root/'reports';reports.mkdir(exist_ok=True)
subprocess.run([cli,'sch','export','netlist','--format','kicadxml','-o',str(reports/'netlist.xml'),str(sch)],check=True)
r=ET.parse(reports/'netlist.xml').getroot();nets={(n.get('ref'),n.get('pin')):net.get('name') for net in r.find('nets') for n in net}
components={c.get('ref'):c for c in r.find('components')}
removed=set('U9 L2 R16 R17 R18 R19 R20 R21 C21 C22 C24 C31 C32 C33 C34 D4 H3 H4 D2 U12 U13 C36 C37 C38 C39 C40 C41 C42'.split());assert not removed & components.keys()
assert {'U11','R24','C35'} <= components.keys()
expected={'F1.1':'BAT_IN','F1.2':'VBAT','CN1.1':'BAT_IN','CN1.2':'GND','R24.1':'VBAT','R24.2':'VSYS','U11.1':'GND','U11.2':'3V3','U11.4':'IO8','U11.5':'IO9','U11.6':'3V3','U11.7':'GND','U11.8':'VBAT','U11.9':'VSYS','U11.10':'VBAT','U2.2':'VSYS','U3.4':'VSYS','U3.5':'VSYS','CN2.1':'5V_SERVO','CN2.2':'GND','S0.2':'5V_SERVO','U1.2':'3V3','C11.1':'GND','C11.2':'3V3','C14.1':'3V3','C14.2':'GND'}
assert components['R2'].findtext('value')=='52.3k 0.1%'
assert components['R6'].findtext('value')=='45.3k 0.1%'
for endpoint,net in expected.items():assert nets[tuple(endpoint.split('.'))]==net,(endpoint,net)
usb={(ref,pin) for (ref,pin),net in nets.items() if net=='VBUS'}
assert usb=={('USBC1',p) for p in ['A4','A9','B4','B9']}|{('U10','5'),('D3','1'),('C_MUX3','2')},usb
# Small read-only S-expression parser, no pcbnew mutation or alternate DRC.
def parse(text):
 stack=[[]]
 for tok in re.findall(r'\(|\)|"(?:[^"\\]|\\.)*"|[^\s()"]+',text):
  if tok=='(':stack.append([])
  elif tok==')':n=stack.pop();stack[-1].append(n)
  else:stack[-1].append(json.loads(tok) if tok.startswith('"') else tok)
 assert len(stack)==1
 return stack[0][0]
def children(n,key):return [v for v in n if isinstance(v,list) and v and v[0]==key]
def footprints(path):
 d={}
 for f in children(parse(path.read_text()),'footprint'):
  ref=next(p[2] for p in children(f,'property') if p[1]=='Reference');at=children(f,'at')[0][1:];side=children(f,'layer')[0][1];d[ref]=(at,side)
 return d
a,b=footprints(baseline/'sesame-distro-v4.kicad_pcb'),footprints(pcb)
# CN2/JST1已按用户批准内移；其他接口、安装孔及舵机排针仍按V4.0保护。
protected=['USBC1','CN1','U6','SW1','SW2']+[f'S{i}' for i in range(10)]+[f'MH{i}' for i in range(1,5)]
for ref in protected:assert a[ref]==b[ref],(ref,a[ref],b[ref])
approved_layout={'CN2':(137.7,124.2,0.0),'JST1':(147.0,119.917,180.0)}
for ref,expected_pose in approved_layout.items():
 at,side=b[ref];actual=tuple(map(float,at[:2]))+(float(at[2]) if len(at)>2 else 0.0,)
 assert all(abs(x-y)<1e-4 for x,y in zip(actual,expected_pose)),(ref,actual,expected_pose)
assert all(side=='F.Cu' for at,side in b.values()), '所有元件必须放正面'
hashes=json.loads((root/'baseline-v4.0-sha256.json').read_text())
for name,digest in hashes.items():
 if name.endswith(('.kicad_sch','.kicad_pcb')):assert hashlib.sha256((baseline/name).read_bytes()).hexdigest()==digest,name
result={'status':'passed','componentCount':len(components),'removed':sorted(removed),'added':['U11','R24','C35'],'powerTopology':'电池输入，两路降压：舵机/相机共用5V，主控/屏幕共用3V3；全正面装配','feedbackNominalV':{'servoCamera':0.8*(1+52.3/10),'logicScreen':0.6*(1+45.3/10)},'verifiedPowerEndpoints':expected,'usbVBUSMembers':sorted([list(v) for v in usb]),'protectedLayoutRefs':protected,'approvedMovedConnectorPoses':approved_layout,'v40SchematicAndPCBUnchanged':True,'limitations':['只验证网表设计意图、接口位置和旧版未改；ERC/DRC 使用独立 KiCad 报告','瞬态、实际温升和固件/USB枚举未在实物验证']}
(reports/'design-invariants.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n');print(json.dumps(result,ensure_ascii=False,indent=2))
