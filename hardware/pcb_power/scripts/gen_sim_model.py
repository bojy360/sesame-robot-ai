"""生成 AIMech 通电仿真用的模型文件 kicad/sesame-power-board.sim.json。

AIMech 读这个文件，按 PCB 上每个焊盘的网络拼出 ngspice 网表，算直流工作点，再把每个焊盘的电流放到真实铜皮上求解。
元件和连接来自 design.py；电阻、电容的值 AIMech 直接从 PCB 读，这里只写需要模型的元件、额定值和工况。

模板语法（AIMech 负责替换）：
  {1}        本元件 1 脚。AIMech 在每个脚和网络之间串一个 0V 源，量出每个焊盘的电流。
  {1,2,3}    同一网络上并联的几个脚，算出的电流平均分到这几个焊盘。
  {pad:J1.1} 工况里接到某个焊盘（电池、负载、开关线都从焊盘进出，铜皮上才有对应的电流）。
  {net:VSW}  直接接网络，不经过焊盘。
  {p:name}   工况参数。
  ext_ 开头  工况自己的内部节点。
元件的 SPICE 名字是 <类型字母><位号>_<行号>，比如 U1 的第一行是 XU1_0，子电路里的器件可以用 v.xu1_0.vusb#branch 这样的向量名去量。

芯片没有原厂 SPICE 模型，用平均模型（不含开关动作）：只能看直流电流和压降，看不出纹波、振荡和保护细节。
用 python3 运行，不需要 KiCad。
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import design  # noqa: E402

OUT = os.path.join(HERE, "../kicad/sesame-power-board.sim.json")
PARTS = {p["ref"]: p for p in design.PARTS}


def value(ref):
    v = PARTS[ref]["value"].split()[0]
    mult = {"k": 1e3, "M": 1e6}
    return float(v[:-1]) * mult[v[-1]] if v[-1] in mult else float(v)


ICHG = 90000 / value("R23")  # IP2326 充电电流 = 90000 / RISET

MODELS = [
    # 平滑的阶跃：ngspice 的 u() 是硬跳变，工作点迭代容易卡在门限附近不收敛。
    ".func sm(x) {0.5+0.5*tanh(20*x)}",
    # 和 validation/review_simulation.py 同一组通用 MOS 模型（不是原厂模型）。
    ".model QP VDMOS(pchan Vto=-1.8 Kp=25 Rd=2m Rs=2m Rb=5m Is=1e-12 ksubthres=0.01)",
    ".model QPS VDMOS(pchan Vto=-0.9 Kp=10 Rd=30m Rs=20m Is=1e-12)",
    ".model QN VDMOS(Vto=2.1 Kp=0.3 Rd=1.5 Rs=0.2 Is=1e-12)",
    ".model DSCH D(Is=1e-5 N=1.05 Rs=50m BV=40 IBV=1m)",
    ".model DLEDG D(Is=1e-20 N=2 Rs=10)",
    ".model DLEDR D(Is=1e-18 N=2 Rs=10)",
    ".model DTVS10 D(Is=1e-12 N=1 Rs=0.1 BV=11.1 IBV=1m)",
    ".model DTVS6 D(Is=1e-12 N=1 Rs=0.1 BV=6.67 IBV=1m)",
]

# 子电路的地端口叫 vss：ngspice 把名叫 gnd 的节点一律当成全局地，会绕过焊盘探针，地线电流就量不到了。
SUBCKTS = [
    # 平均模型的降压芯片：调 SW 脚的电压让 FB 等于基准；输入电流按 输出功率 / 效率 从 VIN 取。
    # EN 低于门限或输入欠压时输出为 0。没有限流，超过额定电流由 AIMech 按额定值报出来。
    # 直流工作点没有“历史”，EN 的迟滞做不出来：ven 取停止门限，相当于假定芯片已经启动、看它会不会掉电。
    """.subckt BUCK_AVG vin vss sw fb en params: vref=0.6 eta=0.9 ven=1.2 vuv=4.5 iq=1m
Bctl swi vss V = sm(10*(v(en,vss)-ven)) * sm(10*(v(vin,vss)-vuv)) * min(max(2e4*(vref-v(fb,vss)) + vref, 0), v(vin,vss))
Vout swi sw 0
Bin vin vss I = max(v(sw,vss)*i(Vout), 0)/(eta*max(v(vin,vss), 1)) + iq*sm(v(vin,vss)-vuv)
.ends""",
    # IP2326 平均模型：USB 5V 有电、EN 为高、电池没满时，按手册的三段电流给电池充电（低于 6V 时 100mA 预充）。
    # 输入功率从 LX（经 L3 来自 USB）取；指示灯脚在充电时输出高电平。
    f""".subckt CHARGER_AVG lx vin vss bat en led params: ichg={ICHG:.4f} eta=0.85
Bon on vss V = sm(v(vin,vss)-4.4) * sm(v(en,vss)-1.5) * sm(8.4-v(bat,vss))
Ron on vss 1Meg
Bchg vss bat I = v(on,vss) * (0.1 + ({ICHG:.4f}-0.1)*(1+tanh((v(bat,vss)-6)/0.05))/2) * (1+tanh((8.4-v(bat,vss))/0.02))/2
Bin lx vss I = v(bat,vss)*v(on,vss)*(0.1 + ({ICHG:.4f}-0.1)*(1+tanh((v(bat,vss)-6)/0.05))/2)/(eta*max(v(lx,vss),1)) + 2m*sm(v(vin,vss)-4.4)
Bled ledi vss V = 3.3*v(on,vss)
Rled ledi led 20
.ends""",
    # SuperMini：板载 LDO 从 5V 脚给 3.3V，ESP32 本身按平均电流从 5V 脚取电；USB 插着时模块的 VBUS 直接接 5V 脚（无隔离）。
    # GPIO 输出由工况参数决定，在 3.3V 有电时才有效。
    """.subckt SUPERMINI v5 vss v3 gpio4 gpio2 params: iesp=0.1 usbr=1e9 usbv=5 g4=0 g2=0
Bldo v3i vss V = min(3.3, max(v(v5,vss)-0.25, 0))
Vldo v3i v3 0
Bload v5 vss I = max(i(Vldo), 0) + iesp*sm(v(v5,vss)-3.6)
Vusb usbi vss {usbv}
Rusb usbi v5 {usbr}
Bg4 g4i vss V = g4*sm(v(v3,vss)-2.8)
Rg4 g4i gpio4 50
Bg2 g2i vss V = g2*sm(v(v3,vss)-2.8)
Rg2 g2i gpio2 50
.ends""",
]

# 有模型的元件。电阻、电容 AIMech 按 PCB 上的值自动建模，不用写。
SPICE = {
    "F1": ["R {1} {2} 10m"],
    # AO4407A：1~3 脚 S，4 脚 G，5~8 脚 D。
    "Q1": ["M {5,6,7,8} {4} {1,2,3} {1,2,3} QP"],
    "Q2": ["M {5,6,7,8} {4} {1,2,3} {1,2,3} QP"],
    "Q3": ["M {5,6,7,8} {4} {1,2,3} {1,2,3} QP"],
    # SOT-23 MOS：1 G，2 S，3 D。
    "Q4": ["M {3} {1} {2} {2} QN"],
    "Q5": ["M {3} {1} {2} {2} QN"],
    "Q7": ["M {3} {1} {2} {2} QN"],
    "Q6": ["M {3} {1} {2} {2} QPS"],
    # 二极管：1 脚阴极，2 脚阳极（KiCad 的约定）。
    "D1": ["D {2} {1} DSCH"],
    "D2": ["D {2} {1} DTVS10"],
    "D3": ["D {2} {1} DTVS6"],
    "D4": ["D {2} {1} DLEDG"],
    "D5": ["D {2} {1} DLEDR"],
    # 电感按直流电阻（DCR）建模，直流下就是一段导线。
    "L1": ["R {1} {2} 6m"],
    "L2": ["R {1} {2} 60m"],
    "L3": ["R {1} {2} 30m"],
    # TPS56637：8 VIN，3/9/10 GND，6 SW，2 FB，1 EN（BST 只接自举电容，直流下不参与）。
    # ven=1.055：R8/R9 分压在输入 6.0V 时的 EN 电压，也就是设计的停止点。
    "U2": ["X {8} {3,9,10} {6} {2} {1} BUCK_AVG params: vref=0.6 eta=0.9 ven=1.055 vuv=4.5"],
    # AP63200：3 VIN，4 GND，5 SW，1 FB；EN 悬空=常开，所以 EN 接 VIN。
    "U3": ["X {3} {4} {5} {1} {3} BUCK_AVG params: vref=0.8 eta=0.88 ven=1.2 vuv=3.8"],
    "U4": ["X {15,16,17} {13} {18,25} {21,22} {12} {6} CHARGER_AVG"],
    # SuperMini：1 5V，2 GND，3 3V3，15 GPIO4（SERVO_EN），13 GPIO2（BAT_SENSE_EN）。
    "U1": ["X {1} {2} {3} {15} {13} SUPERMINI params: iesp={p:esp_a} usbr={p:usb_r} usbv=5 g4={p:servo_en} g2={p:sense_en}"],
    # 测试跳线默认断开。
    "JP1": [],
}

APPROX = {
    "U2": "平均模型：输出电压按 R10/R11 分压，输入电流按 90% 效率折算；EN 按停止门限（输入约 6.0V）判断，假定已经启动；没有开关动作、限流和环路。",
    "U3": "平均模型：输出电压按 R15/R16 分压，输入电流按 88% 效率折算；没有开关动作、限流和环路。",
    "U4": "行为模型：按手册的预充 / 恒流电流给电池充电，85% 效率；不含涓流细节、超时和温度保护。",
    "U1": "行为模型：板载 LDO 输出 3.3V，ESP32 按工况的平均电流取电；USB 插着时 VBUS 直连 5V 脚。",
    "Q1": "通用 P-MOS 模型（阈值 -1.8V），不是原厂模型。",
    "Q2": "通用 P-MOS 模型（阈值 -1.8V），不是原厂模型。",
    "Q3": "通用 P-MOS 模型（阈值 -1.8V），不是原厂模型。",
}

# 额定值：current 是任一脚的最大电流 A，power 是最大耗散 W，voltage 是两脚间最大电压 V。来自各料号手册的绝对最大值或常用降额值。
RATINGS = {
    "F1": dict(current=7),
    "Q1": dict(current=12, power=3.1, voltage=30), "Q2": dict(current=12, power=3.1, voltage=30),
    "Q3": dict(current=12, power=3.1, voltage=30),
    "Q4": dict(current=0.3, power=0.3, voltage=60), "Q5": dict(current=0.3, power=0.3, voltage=60),
    "Q7": dict(current=0.3, power=0.3, voltage=60), "Q6": dict(current=4, power=1.4, voltage=30),
    "D1": dict(current=1, voltage=40), "D4": dict(current=0.02), "D5": dict(current=0.02),
    "L1": dict(current=10), "L2": dict(current=2.35), "L3": dict(current=4),
    "U2": dict(current=6), "U3": dict(current=2), "U4": dict(current=4.5),
    # SuperMini 的 5V 脚就是 USB VBUS：电脑的 USB 2.0 口最多给 0.5A。
    "U1": dict(current=0.5, note="5V 脚直连 USB VBUS，USB 2.0 口最多 0.5A"),
}
# 电阻按 0603 的 0.1W 检查。
for ref, p in PARTS.items():
    if ref.startswith("R") and p["footprint"].endswith("0603_1608Metric"):
        RATINGS[ref] = dict(power=0.1)

BATTERY = [
    "V ext_bat {pad:J1.2} {p:battery_v}",
    # 2S 电池内阻加线阻。
    "R ext_bat {pad:J1.1} 0.15",
]
SWITCH_ON = ["R {pad:TS1.1} {pad:TS2.1} 0.2"]
LOADS = [
    # 摄像头 5V，经 J4/J5。
    "R {pad:J4.1} {pad:J5.1} {p:cam_r}",
    # 屏幕和 PCA9685 的 3.3V 逻辑，经 TV1/TG1。
    "R {pad:TV1.1} {pad:TG1.1} {p:logic3v3_r}",
]
SERVO = ["R {pad:J6.1} {pad:J7.1} {p:servo_r}"]

# 不接的负载用 10k 代替（PCA9685 板上的指示灯和电容漏电量级），免得节点悬空、电压没有意义。
BASE = dict(battery_v=7.4, esp_a=0.1, usb_r=1e9, servo_en=0, sense_en=0, cam_r=1e4, logic3v3_r=1e4, servo_r=1e4)


def scenario(id, title, description, params, spice, expect):
    return dict(id=id, title=title, description=description, params={**BASE, **params}, spice=spice, expect=expect)


SCENARIOS = [
    scenario("standby", "关机待机", "电池 7.4V 插着，开关断开，没插 USB。看关机漏电：应该只有几微安。",
             {}, BATTERY,
             {"measures": {"电池电流": [-0.001, 0.0005]}, "nets": {"VSW": [0, 0.5], "+5V_LOGIC": [0, 0.2]}}),
    scenario("idle_on", "开机空载", "开关打开，舵机电源关着（SERVO_EN 低），ESP32 平均 0.1A，摄像头 0.3A，屏幕和 PCA9685 逻辑 30mA。",
             dict(cam_r=5.06 / 0.3, logic3v3_r=3.3 / 0.03), BATTERY + SWITCH_ON + LOADS + SERVO,
             {"nets": {"+5V_LOGIC": [4.9, 5.2], "3V3": [3.2, 3.4], "+5V_SERVO": [0, 0.5], "VSW": [7.0, 7.4]}}),
    scenario("servo_full", "舵机满载 3A", "开机，固件打开舵机电源（SERVO_EN 高），舵机合计 3A，其余负载同开机空载。",
             dict(cam_r=5.06 / 0.3, logic3v3_r=3.3 / 0.03, servo_en=3.3, servo_r=5.1 / 3), BATTERY + SWITCH_ON + LOADS + SERVO,
             {"nets": {"+5V_SERVO": [4.9, 5.2], "+5V_BUCK": [5.0, 5.2], "+5V_LOGIC": [4.9, 5.2]}}),
    scenario("charging", "USB 充电", "关机，USB 插着（5V），电池 7.0V 处在恒流段。充电电流应为约 0.41A，逻辑 5V 应该没电。",
             dict(battery_v=7.0, usb_r=0.15), BATTERY,
             {"measures": {"电池电流": [-0.45, -0.3]}, "nets": {"+5V_LOGIC": [0, 0.5], "5V_MCU": [4.6, 5.1]}}),
    scenario("usb_running", "开机时插着 USB", "开机运行同时插着 USB。review 指出的问题：电池经 AP63200 和 D1 向 USB 回灌，这里看 USB 是送电还是被灌电。",
             dict(cam_r=5.06 / 0.3, logic3v3_r=3.3 / 0.03, usb_r=0.15), BATTERY + SWITCH_ON + LOADS + SERVO,
             {"measures": {"USB 电流": [0, 1]}, "nets": {"+5V_LOGIC": [4.9, 5.2]}}),
]


# 界面默认选第一个：放有电流的工况，关机待机放最后。
ORDER = ["idle_on", "servo_full", "charging", "usb_running", "standby"]
SCENARIOS.sort(key=lambda sc: ORDER.index(sc["id"]))


def main():
    missing = [r for r in SPICE if r not in PARTS]
    assert not missing, missing
    parts = {}
    for ref, lines in SPICE.items():
        parts[ref] = dict(spice=lines)
        if ref in APPROX:
            parts[ref]["approx"] = APPROX[ref]
    for ref, r in RATINGS.items():
        parts.setdefault(ref, {})["rating"] = r
    model = dict(
        version=1,
        description="Sesame 电源板 rev B 的直流仿真模型。芯片是平均 / 行为模型，MOS 是通用模型：看电流路径和大小，不看纹波和瞬态。",
        copper=dict(outer_um=35, inner_um=35, plating_um=25),
        models=MODELS, subckts=SUBCKTS, parts=parts, scenarios=SCENARIOS,
        measures=[
            # pad：从这个焊盘流进铜皮的电流（正数 = 向板子供电）。
            dict(name="电池电流", pad="J1.1", unit="A", note="正数是电池放电，负数是在充电"),
            # USB 电压源在 SuperMini 子电路里，供电时 SPICE 的支路电流是负的，所以乘 -1。
            dict(name="USB 电流", vector="v.xu1_0.vusb#branch", scale=-1, unit="A", note="正数是 USB 向板子供电，负数是板子向 USB 回灌"),
        ],
    )
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(model, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("元件模型 %d 个，额定值 %d 个，工况 %d 个 -> %s" % (len(SPICE), len(RATINGS), len(SCENARIOS), os.path.relpath(OUT)))


if __name__ == "__main__":
    main()
