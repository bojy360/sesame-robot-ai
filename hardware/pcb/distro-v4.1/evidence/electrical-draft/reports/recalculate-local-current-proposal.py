import json,math,pathlib
root=pathlib.Path(__file__).resolve().parents[1]
rows=[]
for name,old,new,current,inner in [('VSYS',1.2,2.0,.9562906*((.024)*10**.44*(1.2*39.37*17.5/25.4)**.725),True),('VBAT',1.4,2.2,2.796741,False),('BAT_IN',1.4,2.2,2.796741,False),('3V3',1.0,1.5,.63042,True)]:
 def allowed(w):return(.024 if inner else .048)*10**.44*(w*39.37*(17.5 if inner else 35)/25.4)**.725
 rows.append(dict(net=name,layer='In1.Cu' if name=='VSYS' else 'In2.Cu' if name=='3V3' else 'F.Cu',oldWidthMM=old,candidateWidthMM=new,fixedCurrentA=current,oldCapacityA=allowed(old),candidateCapacityA=allowed(new),oldRatio=current/allowed(old),candidateRatio=current/allowed(new),scope='固定支路电流估算；改变铜阻后必须重新求解，尚未DRC或实施'))
(root/'reports/local-current-margin-proposal.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
print(rows)
