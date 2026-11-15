import subprocess,json,pathlib,time
root=pathlib.Path(__file__).resolve().parents[2];out=root/'simulation/results-after-circuit';out.mkdir(exist_ok=True)
for id in ['idle', 'normal', 'low_supply', 'full_supply', 'rated_budget', 'upper_tolerance', 'lower_tolerance', 'battery_and_usb', 'usb_only']:
 p=subprocess.run(['python3',str(pathlib.Path(__file__).with_name('call-aimech.py')),'simulate_pcb',json.dumps({'part':'part_1','scenario':id})],capture_output=True,text=True);raw=json.loads(p.stdout);(out/(id+'.raw.json')).write_text(json.dumps(raw,ensure_ascii=False));res=raw['result']
 if res.get('isError'):print(id,'ERROR',res['content'][0]['text'][:250],flush=True);continue
 x=json.loads(res['content'][0]['text']);(out/(id+'.json')).write_text(json.dumps(x,ensure_ascii=False,indent=2));print(id,'voltages',x.get('rails'),'current',x.get('measures',[None])[0], 'copperIssues',len(x.get('copperIssues',[])),flush=True)
