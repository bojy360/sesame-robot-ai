import pathlib,re,subprocess,json,gzip,math,concurrent.futures
r=pathlib.Path(__file__).resolve().parents[1];base=r/'simulation/transient-compatibility';out=r/'simulation/draft-servo-transient';out.mkdir(exist_ok=True)
py='/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/3.9/bin/python3';runner=r/'simulation/scripts/run-ngspice-transient.py'
def run(case):
 s=(base/(case+'.cir')).read_text();s=re.sub(r'^Bload .*$', 'Bload out 0 I=if(time<6m,.2,if(time<6.001m,.2+(time-6m)*1600000,if(time<8m,1.8,if(time<8.001m,1.8-(time-8m)*1600000,.2))))*min(max(v(out)/4.5,0),1)',s,flags=re.M)
 s=re.sub(r'^Blogic .*$', 'Blogic vin 0 I=(3.18*.63042+5*.5)/(.85*max(v(vin),1))*min(max(v(vin)/4.5,0),1)',s,flags=re.M)
 s=re.sub(r'^\.save .*$', '.save v(out) v(vin) i(Lout) i(Vbat) v(boot) v(ph)',s,flags=re.M);s=re.sub(r'^\.tran .*$', '.tran 200n 12m 0 100n uic',s,flags=re.M)
 (out/(case+'.cir')).write_text('* Electrical draft: servo load rise AND release, independent-camera input power budget\n'+s)
 try:
  p=subprocess.run([py,str(runner),str(out/(case+'.cir')),str(out/(case+'-raw.json.gz')),'time','out','vin','lout#branch','vbat#branch'],capture_output=True,text=True,timeout=150)
 except subprocess.TimeoutExpired as e:
  (out/(case+'-solver.log')).write_text('Timeout after 150s\n'+str(e))
  return {'case':case,'completed':False,'status':'timeout','timeout_s':150,'within_4.8_6V':False}
 (out/(case+'-solver.log')).write_text(p.stdout+p.stderr)
 d=json.load(gzip.open(out/(case+'-raw.json.gz'),'rt'));v=d['vectors'];t=v.get('time',[]);y=v.get('out',[]);complete=bool(t)and t[-1]>=.012-1e-10 and len(t)==len(y)and all(math.isfinite(x)for x in y)and not any('simulation interrupted'in x.lower()or'run simulation(s) aborted'in x.lower()for x in d['log'])
 a=[x for ti,x in zip(t,y)if ti>=.004];fall=[x for ti,x in zip(t,y)if ti>=.008];res={'case':case,'completed':complete,'end_s':t[-1]if t else None,'points':len(t),'minV':min(a)if a else None,'maxV':max(a)if a else None,'after_release_minV':min(fall)if fall else None,'after_release_maxV':max(fall)if fall else None};res['within_4.8_6V']=complete and min(a)>=4.8 and max(a)<=6
 print(json.dumps(res),flush=True);return res
with concurrent.futures.ThreadPoolExecutor(max_workers=2)as ex:results=list(ex.map(run,['upper','lower','lowesr','dropout']))
(out/'results.json').write_text(json.dumps({'scope':'TPS54531 vendor switching model compatibility port; precharged input; 0.2→1.8→0.2A,1us rise/fall; 4–12ms window; other input loads constant budget; not whole-board switching or RF/firmware/thermal validation','results':results},indent=2))
