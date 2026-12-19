import sys,runpy,contextlib,io,json,math,heapq,pathlib
# Requires shapely; analyses read-only KiCad S-expressions.
from shapely.geometry import LineString,Point,Polygon
from shapely.ops import unary_union
n={}
exec('import re,pathlib,json,math\npath=pathlib.Path(\'/Users/boyu/Desktop/code/sesame-robot-ai/hardware/pcb/distro-v4.1/electrical-draft/kicad/sesame-distro-v4.1-electrical-draft.kicad_pcb\')\ntoks=re.findall(r\'\\(|\\)|"(?:\\\\.|[^"\\\\])*"|[^\\s()]+\',path.read_text());stack=[];root=[]\nfor x in toks:\n if x==\'(\':n=[]; (stack[-1] if stack else root).append(n);stack.append(n)\n elif x==\')\':stack.pop()\n else:stack[-1].append(json.loads(x) if x.startswith(\'"\') else x)\ndef child(n,key):return next((x[1:] for x in n if isinstance(x,list) and x and x[0]==key),[])\nboard=root[0];pads=[];fps={}\nfor f in board:\n if not isinstance(f,list) or not f or f[0]!=\'footprint\':continue\n props={x[1]:x[2] for x in f if isinstance(x,list) and len(x)>2 and x[0]==\'property\'};ref=props.get(\'Reference\');at=list(map(float,child(f,\'at\')));ang=at[2] if len(at)>2 else 0\n fp={\'ref\':ref,\'at\':at,\'layer\':child(f,\'layer\'),\'pads\':[]}\n for pad in f:\n  if not isinstance(pad,list)or not pad or pad[0]!=\'pad\':continue\n  pa=list(map(float,child(pad,\'at\')));x,y=pa[:2];theta=-ang*math.pi/180\n  p={\'ref\':ref,\'pin\':pad[1],\'type\':pad[2],\'shape\':pad[3],\'at\':[at[0]+x*math.cos(theta)-y*math.sin(theta),at[1]+x*math.sin(theta)+y*math.cos(theta)],\'size\':list(map(float,child(pad,\'size\'))),\'angle\':ang+(pa[2] if len(pa)>2 else 0),\'net\':child(pad,\'net\'),\'layers\':child(pad,\'layers\')}\n  fp[\'pads\'].append(p);pads.append(p)\n fps[ref]=fp\n',n)
c=n['child'];pads=n['pads'];b=n['board'];results=[]
planes={}
for layer in ['In1.Cu','In2.Cu']:
 polys=[]
 for z in b:
  if isinstance(z,list)and z and z[0]=='zone'and c(z,'net')==['GND']and c(z,'layer')==[layer]:
   for p in z:
    if isinstance(p,list)and p and p[0]=='filled_polygon':polys.append(Polygon([list(map(float,x[1:]))for x in c(p,'pts')if x[0]=='xy']).buffer(0))
 planes[layer]=unary_union(polys)
for pin,dst in [('14','A6'),('13','A7')]:
 source=next(p for p in pads if p['ref']=='U1'and p['pin']==pin);target=next(p for p in pads if p['ref']=='USBC1'and p['pin']==dst);net=source['net'];segs=[];vias=[]
 for z in b:
  if not isinstance(z,list)or not z or c(z,'net')!=net:continue
  if z[0]=='segment':segs.append((LineString([list(map(float,c(z,k)))for k in ['start','end']]),c(z,'layer')[0],float(c(z,'width')[0])))
  if z[0]=='via':vias.append(tuple(map(float,c(z,'at'))))
 nodes={};adj={}
 def node(xy,layer):
  key=(round(xy[0],6),round(xy[1],6),layer);nodes.setdefault(key,len(nodes));return nodes[key]
 def edge(i,j,d,meta):adj.setdefault(i,[]).append((j,d,meta));adj.setdefault(j,[]).append((i,d,meta))
 points=[tuple(p['at'])for p in pads if p['net']==net]+vias+[tuple(x)for g,l,w in segs for x in g.coords]
 for g,l,w in segs:
  cuts=sorted({0.,g.length}|{g.project(Point(p))for p in points if g.distance(Point(p))<1e-5})
  for lo,hi in zip(cuts,cuts[1:]):
   a=g.interpolate(lo);d=g.interpolate(hi);line=LineString([a,d]);ref={'F.Cu':'In1.Cu','B.Cu':'In2.Cu'}.get(l);gap=line.difference(planes[ref]).length if ref else None
   edge(node(a.coords[0],l),node(d.coords[0],l),hi-lo,dict(layer=l,width=w,reference=ref,referenceGapMM=gap,points=list(line.coords)))
 for at in vias:
  ids=[i for k,i in nodes.items()if math.dist(k[:2],at)<1e-5]
  for a in ids:
   for d in ids:
    if a<d:edge(a,d,0,dict(via=at))
 starts=[i for k,i in nodes.items()if math.dist(k[:2],source['at'])<1e-5];ends={i for k,i in nodes.items()if math.dist(k[:2],target['at'])<1e-5};q=[(0,i)for i in starts];dist={i:0 for i in starts};prev={};end=None
 while q:
  length,i=heapq.heappop(q)
  if length!=dist[i]:continue
  if i in ends:end=i;break
  for j,d,meta in adj.get(i,[]):
   if length+d<dist.get(j,1e100):dist[j]=length+d;prev[j]=(i,meta);heapq.heappush(q,(length+d,j))
 path=[];i=end
 if i is not None:
  while i in prev:i,m=prev[i];path.append(m)
  path.reverse()
 results.append(dict(net=net[0],source='U1.'+pin,target='USBC1.'+dst,connected=end is not None,boardCentrelineLengthMM=dist.get(end),viaTransitions=sum('via'in m for m in path),segments=path,limitations=['板级焊盘中心线最短路径，不含模块内部、连接器、线缆和电气延迟；换层孔壁长度未加计。','参考空缺仅按相邻内层现有GND铜几何投影筛查，缺制造叠层，不能代替阻抗或SI验证。']))
p=pathlib.Path(__file__).with_name('usb-board-paths.json');p.write_text(json.dumps(results,ensure_ascii=False,indent=2));print([(x['net'],x['connected'],x['boardCentrelineLengthMM'],x['viaTransitions'],sum(s.get('referenceGapMM')or 0 for s in x['segments']))for x in results])
