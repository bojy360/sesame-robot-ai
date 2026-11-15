#!/usr/bin/env python3
"""原理审查的条件式计算，不运行仿真、不修改工程、不代替实测。Python 标准库。"""
import hashlib, json, math
from pathlib import Path
HERE = Path(__file__).resolve().parent
BASE = HERE.parent / 'kicad' / 'sesame-distro-v4.1-electrical-draft'
DROP = (28.395840 + 7.167357) / 1000

def corners(top, bottom, vref_error, resistor_error, leak=0):
    lo = .6 * (1-vref_error) * (1+top*(1-resistor_error)/(bottom*(1+resistor_error))) - leak*top
    hi = .6 * (1+vref_error) * (1+top*(1+resistor_error)/(bottom*(1-resistor_error))) + leak*top
    return dict(setpointV=.6*(1+top/bottom), regulatorMinV=lo, regulatorMaxV=hi,
                conservativeLoadMinV=lo-DROP, lowerHeadroomV=lo-DROP-3, upperHeadroomV=3.3-hi)

# η是三路合计的假设敏感度；R不是电池内阻，源电压定义为CN1负载端电压。
R = .05 + .01 + .01616
V_SERVO = 5.408
P_FIXED = 3.18*.63042 + 5*.5

def input_current(servo, vin=6.4, eta=.8):
    pin = (V_SERVO*servo+P_FIXED)/eta
    discr = vin*vin-4*R*pin
    return (vin-math.sqrt(discr))/(2*R) if discr >= 0 else None

def servo_budget(vin, eta, max_input=3):
    return (eta*(vin*max_input-R*max_input**2)-P_FIXED)/V_SERVO

old = dict(regulatorMinV=3.110785770977034, regulatorMaxV=3.2482911119975206,
           conservativeCopperAndGroundDropV=DROP,
           lowerHeadroomV=3.110785770977034-DROP-3,
           upperHeadroomV=3.3-3.2482911119975206)
# 新电阻选型要求：0.05%、各10ppm/°C；距25°C最远125K；相反方向温漂叠加。
r_error=.0005+10e-6*125
new=corners(8560,2000,.009,r_error,70e-9)
new.update(resistorTolerance=.0005, resistorTCRppmPerC=10, temperatureDeltaC=125,
           dynamicBudgetV=.050,
           loadMinAfter50mVUndershootV=new['conservativeLoadMinV']-.05,
           maxAfter50mVOvershootV=new['regulatorMaxV']+.05)
# INA226 25°C到-40/125°C最大ΔT=100K，R24同温；ADC半LSB加offset/PSRR/CMRR保守预留。
# 额外10µV包含供电/共模变化预留，不是厂家对系统的统一保证。
rerr=.01+75e-6*100
gerr=.001+50e-6*100
offset=(10+.1*100+1.25+10)*1e-6
threshold=.029
trip_min=(threshold-offset)/(.01*(1+rerr)*(1+gerr))
trip_max=(threshold+offset)/(.01*(1-rerr)*(1-gerr))
track_allowed=3/.7
area_mils2=(track_allowed/(.048*10**.44))**(1/.725)
width_mm=area_mils2/(.035/.0254)*.0254
result={
 'scope':'条件式原理预算；不代表闭环、真实舵机或保护动作实测；原判据未变',
 'existingLogic':old,
 'feedbackOnlySweep':[dict(topOhm=x,**corners(x,10000,.02,.001)) for x in [43000,43200,44200,45300]],
 'proposedLogic':new,
 'inputAssumptions':dict(sourceAt='CN1负载端，不是空载电芯',pathResistanceOhm=R, fuseOhm=.05, shuntOhm=.01, copperEstimateOhm=.01616, fixedOutputPowerW=P_FIXED, servoOutputVoltageV=V_SERVO, unknowns=['电池线缆内阻','效率真实边界','低压差降额','舵机启动/保持/堵转','相机真实最大负载']),
 'inputSensitivity':[dict(sourceV=v,efficiency=e,inputAtServo1p8A=input_current(1.8,v,e),servoContinuousBudgetAt3A=servo_budget(v,e)) for v in [6.4,7.4,8.45] for e in [.8,.85,.9]],
 'servoSensitivityNotProductRatings':[dict(assumedSingleServoPeakA=i, tenServoTotalA=10*i, inputForTenA=input_current(10*i), inputForOnePeakAndNineAt180mA=input_current(i+9*.18)) for i in [.5,.8,1,1.5]],
 'capacitorSensitivity':dict(capEffectiveF=656e-6, extraLoadA=1.2, allowedSagV=.3, idealHoldS=656e-6*.3/1.2, requiredFFor10ms=1.2*.01/.3, excludes='ESR、布线、闭环；656µF仅为820µF的80%条件假设'),
 'ina226Proposal':dict(configHex='0x4007',maskHex='0x8001',limitRegisterHex=hex(round(threshold/2.5e-6)), nominalTripA=2.9, shuntToleranceAndTemperature=rerr, gainAndTemperature=gerr, offsetBudgetV=offset, estimatedTripMinA=trip_min, estimatedTripMaxA=trip_max, servoBudgetAtEarliestTripA=servo_budget(6.4,.8,trip_min), conversionCycleMaxS=2*154e-6, actualCutoffLatencyS=None, caveat='非瞬时3A钳位，未含EN关断及电感电容能量释放；高于3A的短峰仍可能发生'),
 'copperSizingOnly':dict(warningRatio=.7,inputA=3,copperThicknessMM=.035,temperatureRiseC=10,externalEquivalentRequiredWidthMM=width_mm, initialCandidateWidthMM=2.3, caveat='IPC公式初筛，不是并联分流、过孔、回流或DRC通过证明'),
 'engineeringJumperSensitivity':dict(lengthM=.03,areaMM2=.5,resistanceAt20COhm=1.724e-8*.03/(.5e-6), currentA=3),
 'designFileHashes':{str(Path(str(BASE)+ext)):hashlib.sha256(Path(str(BASE)+ext).read_bytes()).hexdigest() for ext in ['.kicad_pcb','.kicad_sch','.kicad_pro','.sim.json','.bom.json']},
}
# 独立恒等式/数值边界校验；不把未知项标为pass。
assert abs(result['existingLogic']['lowerHeadroomV']-.075222573977034)<1e-8
assert new['loadMinAfter50mVUndershootV']>3 and new['maxAfter50mVOvershootV']<3.3
assert trip_min < 2.9 < trip_max < 3
for v in [6.4,7.4,8.45]:
    for e in [.8,.85,.9]:
        b=servo_budget(v,e)
        assert abs(input_current(b,v,e)-3)<1e-10
assert input_current(3)>3 and input_current(1.8)<3
assert 2.2<width_mm<2.3
result['calculationChecks']='passed: corner bounds, power-balance inverse, monotonic endpoints, protection estimate, IPC sizing sanity'
(HERE/'principle-review-calculations.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({k:result[k] for k in ['existingLogic','proposedLogic','inputSensitivity','servoSensitivityNotProductRatings','ina226Proposal','copperSizingOnly']},ensure_ascii=False,indent=2))
