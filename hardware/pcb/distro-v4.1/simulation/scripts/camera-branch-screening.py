"""Replay accepted TPS54531 envelopes through D2 and a camera cable/input-cap boundary.
One-way replay, NOT a coupled regulator/module model or guaranteed ME6211 behavior.
"""
import csv,json,pathlib,subprocess,itertools,math
ROOT=pathlib.Path(__file__).resolve().parents[1]
DEST=ROOT/'camera-branch';DEST.mkdir(exist_ok=True)
PYTHON='/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/3.9/bin/python3'
rows=[]
for wave,diode,r,c in itertools.product(['faststep','upper'],['fit','vf_low','vf_high'],[0.001,.2,.5],[3e-6,30e-6]):
 name=f'{wave}_{diode}_R{r}_C{c}'
 src=list(csv.DictReader(open(ROOT/f'transient-compatibility/{wave}-plot.csv')))
 # Extrema-preserving source samples from the accepted switching run. 9mV board-copper reserve.
 pwl='\n'.join('+ %.12g %.12g'%(float(v['time_s']),max(0,float(v['vout_v'])-.009)) for v in src)
 diode_line='D2 src drv SCH19' if diode=='fit' else 'BDROP drv 0 V=max(0,v(src)-%s)'%('.2' if diode=='vf_low' else '.6')
 text=f'''Camera branch sensitivity - engineering boundaries
VS src 0 PWL(
{pwl}
+ )
{diode_line}
.model SCH19 D(Is=3u N=1.1 Rs=.08 Bv=40 Cjo=40p)
RW drv w {r}
LW w cam 1u
RESR cam cap .05
CINPUT cap 0 {c}
* Camera budget .08 -> .50A, 1us edge at 6ms. Constant-current load is meaningful after startup only; evaluate4-8ms.
ILOAD cam 0 PWL(0 .08 6m .08 6.001m .5 8m .5)
RLEAK cam 0 1e9
.tran .1u 8m 0 .1u
.options reltol=1e-5 abstol=1n
.end
'''
 cir=DEST/(name+'.cir');cir.write_text(text)
 out=DEST/(name+'.json')
 p=subprocess.run([PYTHON,str(ROOT/'scripts/run-ngspice-transient.py'),str(cir),str(out),'time','cam','src'],capture_output=True,text=True)
 d=json.loads(out.read_text());v=d['vectors'];t=v.get('time',[]);cam=v.get('cam',[])
 complete=bool(t) and t[-1]>=.008-1e-10 and all(math.isfinite(x) for x in cam) and not any('aborted' in s.lower() for s in d['log'])
 vals=[x for tt,x in zip(t,cam) if tt>=.004]
 row=dict(case=name,wave=wave,diode=diode,wireLoopOhm=r,wireInductanceH=1e-6,effectiveInputF=c,complete=complete,minV=min(vals) if vals else None,maxV=max(vals) if vals else None)
 row['engineering_4_5_to_5_5']=complete and row['minV']>=4.5 and row['maxV']<=5.5
 row['conditional_headroom_4_3_to_6']=complete and row['minV']>=4.3 and row['maxV']<=6
 rows.append(row)
 # Keep a compact replay trace; cir records the exact source, full result is diagnostic reproducible output.
 if complete:
  with open(DEST/(name+'.csv'),'w') as f:
   f.write('time_s,camera_v\n');f.writelines(f'{t[i]},{cam[i]}\n' for i in range(0,len(t),100))
 out.unlink()
result={'scope':'One-way replay, accepted lower 1us-step and upper corner TPS waveforms, subtract9mV PCB reserve. D2 fitted or .2/.6V drop sensitivity. Wire R/L and effective camera capacitance are assumptions, not measured cable/module specs. No LDO, RF, thermal or mutual feedback model. Evaluation4–8ms; startup undervoltage not judged.','ldo_limits':'ME6211C33 500mA and dropout figures are TYPICAL, not guaranteed minimum/maximum. 4.3V means Vout+1V datasheet test condition, not a guaranteed module operating minimum. 6V is LDO recommended max, not a proven full-module rating.','cases':rows}
(DEST/'results.json').write_text(json.dumps(result,indent=2,ensure_ascii=False))
print(json.dumps({'complete':sum(r['complete'] for r in rows),'total':len(rows),'strictPass':sum(r['engineering_4_5_to_5_5'] for r in rows),'conditionalPass':sum(r['conditional_headroom_4_3_to_6'] for r in rows),'minimum':min(rows,key=lambda r:r['minV']),'maximum':max(rows,key=lambda r:r['maxV'])},ensure_ascii=False,indent=2))
