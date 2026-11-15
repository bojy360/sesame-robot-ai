import sexpdata as sx,pathlib,json
r=pathlib.Path(__file__).resolve().parents[2];b=sorted((r/'archive').glob('before-electrical-fix-*'))[-1];p='sesame-distro-v4.1.kicad_pcb'
def tag(x):return str(x[0]) if isinstance(x,list) and x else ''
def get(x,k):return next((v[1:] for v in x if tag(v)==k),None)
def read(p):
 t=sx.loads(p.read_text());fs={}
 for f in t:
  if tag(f)!='footprint':continue
  props={str(v[1]):str(v[2]) for v in f if tag(v)=='property'};ref=props.get('Reference');fs[ref]={'at':get(f,'at'),'layer':get(f,'layer'),'value':props.get('Value'),'footprint':f[1],'pads':{str(z[1]):get(z,'net') for z in f if tag(z)=='pad'}}
 return fs,[v for v in t if tag(v).startswith('gr_') and get(v,'layer')==['Edge.Cuts']]
a,ae=read(b/p);c,ce=read(r/'kicad'/p);diff=[]
for ref in a:
 for k in a[ref]:
  if a[ref][k]!=c[ref][k]:diff.append((ref,k,str(a[ref][k]),str(c[ref][k])))
out={'sameRefs':a.keys()==c.keys(),'sameOutline':ae==ce,'changes':diff,'backup':str(b)};(r/'simulation/pcb-change-verification.json').write_text(json.dumps(out,ensure_ascii=False,indent=2));print(out)
