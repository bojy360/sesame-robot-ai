import math,cmath,json,itertools,pathlib
rows=[]
for cb,esr,cc,load,gm in itertools.product([656e-6,820e-6,984e-6],[.006,.02,.05],[4.4e-6,22e-6],[.5,1,2.3],[14,20,26]):
 beta=1/(1+57600/10000);rl=5.408/load;last=None;cross=[]
 for k in range(1200):
  f=10**(0+k*5/1199);s=2j*math.pi*f
  zcomp=1/(1/(33000+1/(s*3.3e-9))+s*47e-12+1/(800/92e-6))
  zout=1/(1/rl+1/(esr+1/(s*cb))+1/(.005+1/(s*cc)))
  loop=92e-6*zcomp*gm*zout*beta/(1+s/(2*math.pi*57000))
  mag=abs(loop)
  if last and last[1]>=1 and mag<1:
   phase=cmath.phase(loop)*180/math.pi;cross.append((f,180+phase))
  last=(f,mag)
 rows.append(dict(Cbulk=cb,ESR=esr,Ccer=cc,loadA=load,gmPS=gm,crossings=cross))
valid=[(r['crossings'][0][1],r) for r in rows if r['crossings']];worst=min(valid,key=lambda x:x[0]);print('min phase margin',worst);print('cases',len(rows))
root=pathlib.Path(__file__).resolve().parents[1];(root/'control-loop-screening.json').write_text(json.dumps({'method':'datasheet gm=92uS, gmPS nominal20A/V with±30% assumption, current-mode low-frequency plant plus inner pole at57kHz; this is averaged screening, not measured loop gain','worst':worst,'cases':rows},indent=2))
