"""电源板的单一数据源：元件、封装、每个引脚的网络和摆放位置。

gen_schematic.py 和 gen_board.py 都从这里读取，保证原理图和 PCB 一致。改连接只改这个文件。
充电模块和两个降压模块是成品，用短线接到板上的孔，所以原理图里画的是这些孔。
"""
PARTS = []
NC = None

RV = "Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P2.54mm_Vertical"
WIRE = "sesame_power:Wire_D1.0"
BIG = "sesame_power:Wire_D1.4"
HOLE = "Connector:TestPoint"

ROW = 3.6            # 上沿线孔那一排的 y
PIN_X = 6.0          # SuperMini 5V 脚的 x（让开前端的安装孔）
ROW_A = 6.2          # SuperMini 靠上一排（5V、GND、3V3、13……8）
BOT = 27.4           # 下沿线孔那一排的 y


def col(i):
    return PIN_X + 2.54 * i


def part(ref, lib_id, value, fp, x, y, rot, pins, group, note=""):
    PARTS.append(dict(ref=ref, lib_id=lib_id, value=value, footprint=fp, x=x, y=y, rot=rot,
                      pins=pins, group=group, note=note, lcsc=""))


def hole(ref, value, fp, x, y, net, group):
    part(ref, HOLE, value, fp, x, y, 0, {"1": net}, group)


# ---- 电池、保险丝、防反接、开关、电压检测
G = "power_in"
part("J1", "Connector_Generic:Conn_01x02", "BAT 2S 7.4V", "Connector_JST:JST_XH_B2B-XH-A_1x02_P2.50mm_Vertical",
     56.0, 3.0, 0, {"1": "BAT_RAW", "2": "GND"}, G, "1 脚正极，接线前用万用表确认电池插头极性")
part("F1", "Device:Fuse", "7A", "Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P10.16mm_Horizontal",
     41.0, 7.4, 0, {"1": "BAT_RAW", "2": "BAT_F"}, G)
part("Q1", "sesame_power:AO4407A", "AO4407A", "Package_SO:SOIC-8_3.9x4.9mm_P1.27mm", 44.0, 3.0, 0,
     {"1": "VBAT", "2": "VBAT", "3": "VBAT", "4": "Q1_G",
      "5": "BAT_F", "6": "BAT_F", "7": "BAT_F", "8": "BAT_F"}, G, "P-MOS 防反接：电池接反时关断")
part("R3", "Device:R", "10k", RV, 49.3, 2.2, 0, {"1": "Q1_G", "2": "GND"}, G)
hole("J2", "SW1", BIG, 49.6, BOT, "VBAT", G)
hole("J3", "SW2", BIG, 53.0, BOT, "VSW", G)
# 8.4V -> 2.08V，开关之后取电，关机时不耗电
part("R1", "Device:R", "100k", RV, 5.6, 24.9, 0, {"1": "VSW", "2": "VBAT_ADC"}, G)
part("R2", "Device:R", "33k", RV, 11.2, 24.9, 0, {"1": "VBAT_ADC", "2": "GND"}, G)
part("C2", "Device:C", "100nF", "Capacitor_THT:C_Disc_D5.0mm_W2.5mm_P2.50mm", 16.8, 24.9, 0,
     {"1": "VBAT_ADC", "2": "GND"}, G)

# ---- 充电模块（接在开关之前，关机也能充）
G = "charge"
hole("TC1", "CHG+", WIRE, 42.0, BOT, "VBAT", G)
hole("TC2", "CHG-", WIRE, 44.6, BOT, "GND", G)

# ---- 舵机 5V
G = "servo"
hole("TB1", "SERVO IN+", WIRE, 58.0, 21.0, "VSW", G)
hole("TB2", "SERVO IN-", WIRE, 60.6, 21.0, "GND", G)
hole("TB3", "SERVO OUT+", BIG, 34.6, 22.8, "+5V_SERVO", G)
hole("TB4", "SERVO OUT-", BIG, 38.0, 22.8, "GND", G)
part("C1", "Device:C_Polarized", "1000uF 10V", "Capacitor_THT:CP_Radial_D10.0mm_P5.00mm", 30.9, 9.7, 0,
     {"1": "+5V_SERVO", "2": "GND"}, G, "舵机 5V 储能")
hole("J6", "V+", BIG, 23.8, BOT, "+5V_SERVO", G)
hole("J7", "V-", BIG, 27.9, BOT, "GND", G)

# ---- 逻辑 5V：SuperMini 和 ESP32-CAM
G = "logic"
hole("TA1", "LOGIC OUT+", WIRE, col(0), ROW, "+5V_LOGIC", G)
hole("TA2", "LOGIC IN-", WIRE, 7.0, BOT, "GND", G)
hole("TA3", "LOGIC IN+", WIRE, 9.6, BOT, "VSW", G)
part("C3", "Device:C_Polarized", "220uF 10V", "Capacitor_THT:CP_Radial_D6.3mm_P2.50mm", 31.0, 18.6, 0,
     {"1": "+5V_LOGIC", "2": "GND"}, G)
# SuperMini 的 5V 脚直连 USB VBUS（见其原理图），D1 防止插 USB 时倒灌进电源板
part("D1", "Device:D_Schottky", "1N5819", "Diode_THT:D_DO-41_SOD81_P10.16mm_Horizontal", 2.4, 6.0, 270,
     {"1": "5V_MCU", "2": "+5V_LOGIC"}, G)
part("C5", "Device:C_Polarized", "47uF 10V", "Capacitor_THT:CP_Radial_D4.0mm_P1.50mm", 1.85, 20.9, 0,
     {"1": "5V_MCU", "2": "GND"}, G, "二极管之后的储能，应付 Wi-Fi 发射电流")
hole("J4", "CAM+", WIRE, 36.9, 18.6, "+5V_LOGIC", G)
hole("J5", "CAM-", WIRE, 33.6, BOT, "GND", G)

# ---- SuperMini：1~9 是 5V 那一排，10~18 是 TX 那一排，都从 USB 一端数起
G = "mcu"
row_a = ["5V_MCU", "GND", "3V3", "GP13", "GP12", "GP11", "GP10", "GP9", "GP8"]
row_b = [NC, NC, "VBAT_ADC", NC, NC, NC, NC, NC, "GP7"]   # GPIO3 已被板上 USB 检测占用，电压检测用 GPIO1
pins = {str(i + 1): n for i, n in enumerate(row_a)}
pins.update({str(i + 10): n for i, n in enumerate(row_b)})
part("U1", "Connector_Generic:Conn_01x18", "ESP32-S3 SuperMini", "sesame_power:SuperMini_S3_THT",
     PIN_X, ROW_A, 0, pins, G)

# ---- 屏幕和 PCA9685 的线孔
G = "signal"
for ref, label, net, i in (("TG1", "GND", "GND", 1), ("TV1", "3V3", "3V3", 2), ("T13", "DC", "GP13", 3),
                           ("T12", "SDA", "GP12", 4), ("T11", "SCL", "GP11", 5), ("T10", "RES", "GP10", 6),
                           ("T9", "PCA SCL", "GP9", 7), ("T8", "PCA SDA", "GP8", 8), ("T7", "BLK", "GP7", 9),
                           ("TV2", "3V3", "3V3", 10), ("TG2", "GND", "GND", 11)):
    hole(ref, label, WIRE, col(i), ROW, net, G)

# ---- 安装孔（位置与原主板相同）
G = "mech"
for ref, x, y in (("H1", 3.05, 2.17), ("H2", 3.05, 26.97), ("H3", 63.35, 2.67), ("H4", 63.35, 6.99)):
    part(ref, "Mechanical:MountingHole", "M2", "sesame_power:MountHole_M2", x, y, 0, {}, G)

# 成品模块只在 PCB 上画外框（board only），不进原理图。(位号, 封装, 值, x, y, 面)
MODULES = [
    ("U2", "sesame_power:IP2326_Module_Outline", "IP2326 2S charger", 52.5, 17.1, "F"),
    ("U3", "sesame_power:Mini560_Outline", "Mini560 5V servo", 46.5, 10.2, "B"),
    ("U4", "sesame_power:MP1584_Outline", "MP1584 5V logic", 15.0, 12.0, "B"),
]

POWER_FLAGS = ["GND", "BAT_RAW", "VBAT", "VSW", "+5V_SERVO", "+5V_LOGIC", "3V3"]

GROUP_TITLES = {
    "power_in": "电池 / 保险丝 / 防反接 / 开关 / 电压检测",
    "charge": "充电模块 IP2326 2S（成品）",
    "servo": "舵机 5V：Mini560 5V 5A（成品）",
    "logic": "逻辑 5V：MP1584 调到 5.0V（成品）",
    "mcu": "ESP32-S3 SuperMini（成品）",
    "signal": "彩屏和 PCA9685 信号线孔",
    "mech": "安装孔",
}
GROUP_NOTES = {
    "charge": ["模块电池输出接 CHG+ / CHG-。按电池容量改 RISET：ICHG = 90000 / RISET"],
    "servo": ["模块 IN 接 TB1/TB2，OUT 接 TB3/TB4；J6/J7 接 PCA9685 V+ / GND"],
    "logic": ["模块 IN 接 TA3/TA2，OUT+ 接 TA1，OUT- 接任一 GND；J4/J5 接 ESP32-CAM"],
    "mcu": ["不要给 B+ / B- 焊盘接 2S 电池"],
    "signal": ["屏幕 7 线：GND 3V3 SCL SDA RES DC BLK；PCA9685：GND 3V3 SDA SCL"],
}


def nets():
    out = {}
    for p in PARTS:
        for pin, net in p["pins"].items():
            if net:
                out.setdefault(net, []).append((p["ref"], pin))
    return out


if __name__ == "__main__":
    n = nets()
    for net in sorted(n):
        print(f"{net:12s} {len(n[net]):3d}  {' '.join(r + '.' + p for r, p in n[net])}")
    print("只连了一个引脚的网络:", [k for k, v in n.items() if len(v) < 2])
