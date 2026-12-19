import gzip,json,pathlib,csv,math,hashlib,shutil,gc
r=pathlib.Path(__file__).resolve().parents[2];d=r/'simulation';ev=d/'transient-compatibility';ev.mkdir(exist_ok=True);summaries=[]
for label,vin in [('low',6.4),('full',8.45),('upper',8.45),('lower',6.4),('lowesr',6.4),('dropout',6.4),('faststep',6.4)]:
 p=ev/'raw'/f'{label}.json.gz';x=json.load(gzip.open(p,'rt'));v=x['vectors'];t=v['time'];assert abs(t[-1]-.008)<1e-10 and not any('aborted' in q.lower() for q in x['log']);assert all(math.isfinite(z) for a in v.values() for z in a)
 row={'case':label,'vinAtCN1V':vin,'finalTimeS':t[-1],'samples':len(t),'complete':True,'sourceNetlistSHA256':hashlib.sha256((ev/f'{label}.cir').read_bytes()).hexdigest(),'windows':{}}
 for name,a,b in [('startup',0,.0045),('base_load',.005,.0059),('load_step',.006,.007),('settled',.0075,.008),('after_startup',.0045,.008)]:
  ids=[i for i,z in enumerate(t) if a<=z<=b];mean=lambda n:sum((t[j]-t[i])*(v[n][i]+v[n][j])/2 for i,j in zip(ids,ids[1:]))/(t[ids[-1]]-t[ids[0]])
  q={n:{'min':min(v[n][i] for i in ids),'max':max(v[n][i] for i in ids),'timeMean':mean(n)} for n in ['out','vin','lout#branch','vbat#branch']};q['inputPowerW']=-q['vbat#branch']['timeMean']*vin;q['outputRangePass']=q['out']['min']>=4.8 and q['out']['max']<=6 if name!='startup' else q['out']['max']<=6;row['windows'][name]=q
 row['servoVoltagePass']=row['windows']['startup']['out']['max']<=6 and row['windows']['after_startup']['outputRangePass'];assert row['servoVoltagePass'];summaries.append(row)
 # Preserve extrema inside each time bucket; these rows are for plotting, not ripple measurement.
 buckets={}
 for i,z in enumerate(t):
  k=min(1999,int(z/.008*2000));b=buckets.setdefault(k,[i,i,i,i])
  if v['out'][i]<v['out'][b[0]]:b[0]=i
  if v['out'][i]>v['out'][b[1]]:b[1]=i
  if v['vbat#branch'][i]<v['vbat#branch'][b[2]]:b[2]=i
  if v['vbat#branch'][i]>v['vbat#branch'][b[3]]:b[3]=i
 ids=sorted({i for b in buckets.values() for i in b})
 with (ev/f'{label}-plot.csv').open('w') as f:
  w=csv.writer(f);w.writerow(['time_s','vout_v','vin_v','battery_a','inductor_a','boot_minus_ph_v']);w.writerows([t[i],v['out'][i],v['vin'][i],-v['vbat#branch'][i],v['lout#branch'][i],v['boot'][i]-v['ph'][i]] for i in ids)
 (ev/f'{label}-solver.log').write_text('\n'.join(x['log']));del x,v,t;gc.collect()
(ev/'results.json').write_text(json.dumps({'scope':'工程移植宏模型下的TPS54531电源轨启动及0.55→2.3A负载跃变；不代表SY8120B1、相机模块、固件或全部PVT验证。','cases':summaries},ensure_ascii=False,indent=2))
print('summarized',len(summaries))
