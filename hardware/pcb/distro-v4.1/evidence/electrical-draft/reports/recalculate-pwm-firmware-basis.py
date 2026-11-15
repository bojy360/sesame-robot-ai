import pathlib,json,math,hashlib
root=pathlib.Path('/Users/boyu/Desktop/code/sesame-robot-ai');r=root/'hardware/pcb/distro-v4.1/electrical-draft/reports';clock=25e6;tick=122/clock
rows=[]
for i,(ch,pin)in enumerate(zip([0,2,4,6,8,10,12,14,11,15],[6,8,10,12,15,17,19,21,18,22])):
 angles=list(range(181)) if i<9 else list(range(70,116));samples=[]
 for a in angles:
  desired=500+2000*a/180
  ticks=((500+(2000*a)//180)*4096)//20000 if i<8 else math.floor(desired*4096/20000+.5)
  samples.append(dict(angleDeg=a,commandUs=desired,ticks=ticks,nominalUs=ticks*tick*1e6,errorUs=ticks*tick*1e6-desired))
 rows.append(dict(header='S'+str(i),driver='U5.'+str(pin),pcaChannel=ch,quantization='integer pulse truncation then floor ticks' if i<8 else 'lround ticks',configuredAngleRangeDeg=[angles[0],angles[-1]],nominalPulseRangeUs=[min(s['nominalUs']for s in samples),max(s['nominalUs']for s in samples)],samples=samples))
files=[root/'firmware/espidf/main/servo_controller.cpp',root/'firmware/espidf/main/servo_controller.hpp',root/'firmware/espidf/sdkconfig.n16r8'];result=dict(scope='仅固件映射和典型25MHz下计数量化；所有接收器/真实时钟条件仍未验证',sourceFiles={str(p):hashlib.sha256(p.read_bytes()).hexdigest()for p in files},nominalClockHz=clock,prescale=121,nominalPeriodS=tick*4096,nominalFrequencyHz=1/(tick*4096),calibrationFormula='oscillatorHz = 122 * 4096 / measuredPeriodS',receiverGuaranteedVih=None,receiverGuaranteedVil=None,receiverGuaranteedPulseRange=None,measuredOscillatorRange=None,channels=rows,limitations=['SetChannelTicks是private内部助手，未单独暴露任意计数控制；本证据核对对外SetAngle/SetGimbal的当前配置路径。','500us名义端点对应497.76us典型脉宽，不能承诺实际>=500us；接收保证/时钟公差未知时不得以常用50Hz判为通过。','S9实际70–115度范围比App内保守全量程包络更窄；包络未冒充各通道的实际钳位。'])
(r/'pwm-firmware-basis.json').write_text(json.dumps(result,ensure_ascii=False,indent=2));print([(x['header'],x['pcaChannel'],x['nominalPulseRangeUs'])for x in rows])
