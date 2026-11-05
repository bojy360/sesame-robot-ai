"""电源板 rev B 的单一数据源：元件、封装、每个引脚的网络和摆放位置。

gen_schematic.py 和 gen_board.py 都从这里读取，保证原理图和 PCB 一致。改连接只改这个文件。
贴片元件全部在正面（加热台只回流一面）；SuperMini 倒装在背面，最后用烙铁焊排针。
坐标以板子左上角为原点，y 向下，单位 mm。x=65 一端朝机身后壁的 USB 开口。
"""
PARTS = []
NC = None

R0603 = "Resistor_SMD:R_0603_1608Metric"
C0603 = "Capacitor_SMD:C_0603_1608Metric"
C0805 = "Capacitor_SMD:C_0805_2012Metric"
C1206 = "Capacitor_SMD:C_1206_3216Metric"
SOT23 = "Package_TO_SOT_SMD:SOT-23"
SOIC8 = "Package_SO:SOIC-8_3.9x4.9mm_P1.27mm"
SMA = "Diode_SMD:D_SMA"
LED = "LED_SMD:LED_0603_1608Metric"
WIRE = "sesame_power:Wire_D1.0"
BIG = "sesame_power:Wire_D1.4"
TP = "TestPoint:TestPoint_Pad_D1.0mm"
NMOS = "sesame_power:NMOS"
PMOS = "sesame_power:PMOS"
AP_FP = "sesame_power:SOT-23-6_L2.9-W1.6-P0.95-LS2.8-BR"

# SuperMini 倒装：USB 伸向 x=65，对准机身后壁开口（开口中心在板子坐标 y=14.77）
MCU_X = 62.8         # 5V 脚的 x
ROW_A = 7.15         # 5V、GND、3V3、13……8 这一排的 y
ROW_B = ROW_A + 15.24  # TX、RX、1、2……7 这一排的 y
TOP = 2.2            # 上沿线孔那一排的 y
BOT = 27.0           # 下沿线孔那一排的 y


def pin_x(i):
    return MCU_X - 2.54 * i


def part(ref, lib_id, value, fp, x, y, rot, pins, group, note="", side="F"):
    PARTS.append(dict(ref=ref, lib_id=lib_id, value=value, footprint=fp, x=x, y=y, rot=rot,
                      pins=pins, group=group, note=note, lcsc="", side=side))


def R(ref, value, a, b, x, y, rot, group, note=""):
    part(ref, "Device:R", value, R0603, x, y, rot, {"1": a, "2": b}, group, note)


def C(ref, value, a, b, x, y, rot, group, size=C0603, note=""):
    part(ref, "Device:C", value, size, x, y, rot, {"1": a, "2": b}, group, note)


def hole(ref, value, fp, x, y, net, group):
    part(ref, "Connector:TestPoint", value, fp, x, y, 0, {"1": net}, group)


# ---- 电池、保险丝、防反接、主开关
G = "power_in"
part("J1", "Connector_Generic:Conn_01x02", "BAT 2S 7.4V", "Connector_JST:JST_XH_B2B-XH-A_1x02_P2.50mm_Vertical",
     37.0, 8.5, 90, {"1": "BAT_RAW", "2": "GND"}, G, "1 脚正极，接线前用万用表确认电池插头极性")
part("F1", "Device:Fuse", "7A 1206", "Fuse:Fuse_1206_3216Metric", 31.7, 8.0, 180,
     {"1": "BAT_RAW", "2": "BAT_F"}, G, "F1206FA7000V024TM（立创 C125912）或同规格快断保险丝")
part("Q1", "sesame_power:AO4407A", "AO4407A", SOIC8, 30.2, 3.9, 0,
     {"1": "VBAT", "2": "VBAT", "3": "VBAT", "4": "Q1_G",
      "5": "BAT_F", "6": "BAT_F", "7": "BAT_F", "8": "BAT_F"}, G, "P-MOS 防反接：电池接反时关断")
R("R1", "10k", "Q1_G", "GND", 27.9, 7.4, 0, G)
part("D2", "Device:D_Zener", "SMAJ10A", SMA, 30.4, 11.2, 0, {"1": "VBAT", "2": "GND"}, G, "VBAT 尖峰钳位，阴极接 VBAT")
# 开关只拉栅极，几乎不过电流；线断了 Q2 自动关断
part("Q2", "sesame_power:AO4407A", "AO4407A", SOIC8, 19.4, 3.9, 180,
     {"1": "VBAT", "2": "VBAT", "3": "VBAT", "4": "Q2_G",
      "5": "VSW", "6": "VSW", "7": "VSW", "8": "VSW"}, G, "主开关；小滑动开关只控制它的栅极")
R("R2", "100k", "VBAT", "Q2_G", 24.8, 2.2, 0, G, "默认关断")
R("R3", "10k", "Q2_G", "SW_A", 24.8, 4.0, 0, G)
C("C1", "100nF", "Q2_G", "VSW", 20.2, 8.0, 0, G, note="缓启动，约 1.5ms 打开，限制输入电容的浪涌")
hole("TS1", "SW", WIRE, 29.0, 14.6, "SW_A", G)
hole("TS2", "SW", WIRE, 31.6, 14.6, "GND", G)
part("C2", "Device:C_Polarized", "100uF 16V", "sesame_power:CAP-SMD_BD6.3-L6.6-W6.6-FD", 22.3, 12.8, 0,
     {"1": "VSW", "2": "GND"}, G, "舵机和逻辑降压共用的输入储能")

# ---- 电量检测：平时断开，关机和充电时都不漏电
G = "sense"
part("Q6", PMOS, "AO3401A", SOT23, 37.0, 16.6, 0,
     {"1": "SENSE_G", "2": "VBAT", "3": "VBAT_DIV"}, G)
R("R4", "1M", "VBAT", "SENSE_G", 36.2, 13.9, 0, G)
part("Q7", NMOS, "2N7002", SOT23, 37.0, 20.4, 0,
     {"1": "BAT_SENSE_EN", "2": "GND", "3": "SENSE_G"}, G)
R("R5", "100k", "BAT_SENSE_EN", "GND", 38.0, 24.0, 180, G, "默认断开")
R("R6", "100k", "VBAT_DIV", "VBAT_ADC", 36.2, 12.4, 0, G, "8.4V -> 2.08V")
R("R7", "33k", "VBAT_ADC", "GND", 39.2, 12.4, 0, G)
C("C3", "100nF", "VBAT_ADC", "GND", 39.2, 13.9, 0, G)

# ---- 舵机 5V：TPS56637，5.1V/6A。EN 分压设了低压关断（约 6.0V 关、6.6V 开）
G = "servo"
part("U2", "sesame_power:TPS56637RPAR", "TPS56637", "sesame_power:VQFN-HR-10_L3.0-W3.0_RPA", 10.6, 7.0, 0,
     {"1": "EN5", "2": "FB5", "3": "GND", "4": NC, "5": NC, "6": "SW5",
      "7": "BST5", "8": "VSW", "9": "GND", "10": "GND"}, G, "MODE 接地 = Eco 模式")
C("C4", "10uF 25V", "VSW", "GND", 13.9, 4.0, 0, G, C0805)
C("C5", "10uF 25V", "VSW", "GND", 13.9, 6.4, 0, G, C0805)
C("C6", "100nF", "VSW", "GND", 13.9, 8.4, 0, G)
R("R8", "75k", "VSW", "EN5", 6.6, 3.4, 180, G, "停止约 6.0V，启动约 6.6V，高于电池保护板 5.8V")
R("R9", "16k", "EN5", "GND", 6.6, 5.2, 180, G)
C("C7", "100nF", "BST5", "SW5", 8.0, 10.6, 0, G)
part("L1", "Device:L", "3.3uH 10A", "sesame_power:IND-SMD_ASPI-0630LR-R47M-T15", 13.1, 14.0, 0,
     {"1": "SW5", "2": "+5V_BUCK"}, G)
R("R10", "75k", "+5V_BUCK", "FB5", 6.6, 7.0, 0, G, "Vout = 0.6 x (1 + 75k/10k) = 5.1V")
R("R11", "10k", "FB5", "GND", 6.6, 8.8, 180, G)
C("C8", "22uF 10V", "+5V_BUCK", "GND", 19.4, 21.2, 0, G, C0805)
C("C9", "22uF 10V", "+5V_BUCK", "GND", 19.2, 18.2, 90, G, C0805)
C("C10", "22uF 10V", "+5V_BUCK", "GND", 21.4, 18.2, 90, G, C0805)
# 缓启动开关：负载板的大电容经它慢慢充电，降压芯片看不到浪涌。
# C26 让栅极跟着 +5V_BUCK 一起上升：没有它，降压 2ms 软启动时栅极被 C11 拉在低位，
# Q3 会在 SERVO_EN 为低时误导通（仿真 2200uF 约 5A，见 scripts/sim_softstart.py）。
# 打开时 C11 决定 V+ 的上升斜率，仿真 1000uF 峰值 0.15~0.28A，2200uF 峰值 0.31~0.59A，
# V+ 到 90% 约 37~80ms；固件关断后约 115~281ms 真正关闭。
# 全开时栅压 5.1V x 33k/253k = 0.67V，Vgs 约 -4.4V。
part("Q3", "sesame_power:AO4407A", "AO4407A", SOIC8, 26.6, 19.0, 0,
     {"1": "+5V_BUCK", "2": "+5V_BUCK", "3": "+5V_BUCK", "4": "Q3_G",
      "5": "+5V_SERVO", "6": "+5V_SERVO", "7": "+5V_SERVO", "8": "+5V_SERVO"}, G,
     "舵机电源缓启动开关，默认关断")
R("R12", "220k", "+5V_BUCK", "Q3_G", 24.8, 23.0, 0, G)
C("C26", "1uF 25V", "+5V_BUCK", "Q3_G", 22.1, 21.9, 270, G, note="防止开机时 Q3 误导通")
R("R13", "33k", "Q3_G", "Q4_D", 24.4, 24.6, 0, G)
C("C11", "330nF 16V", "Q3_G", "+5V_SERVO", 28.0, 22.8, 0, G, C0805, "决定缓启动时间")
part("Q4", NMOS, "2N7002", SOT23, 20.6, 25.4, 0,
     {"1": "SERVO_EN", "2": "GND", "3": "Q4_D"}, G)
R("R14", "100k", "SERVO_EN", "GND", 16.2, 23.2, 90, G, "默认关断舵机电源")
part("JP1", "Jumper:SolderJumper_2_Open", "TEST", "Jumper:SolderJumper-2_P1.3mm_Open_RoundedPad1.0x1.5mm",
     49.2, 24.8, 0, {"1": "SERVO_EN", "2": "SW_SENSE"}, G, "固件支持 SERVO_EN 前的测试用：短接后开机就打开舵机电源；固件接管后要断开")
part("D3", "Device:D_Zener", "SMAJ6.0A", SMA, 33.0, 20.0, 90, {"1": "+5V_SERVO", "2": "GND"}, G,
     "舵机回灌钳位，阴极接 +5V_SERVO")
C("C12", "10uF 10V", "+5V_SERVO", "GND", 28.0, 24.9, 0, G, C0805)
hole("J6", "V+", BIG, 25.0, BOT, "+5V_SERVO", G)
hole("J7", "V-", BIG, 31.0, BOT, "GND", G)

# ---- 逻辑 5V：AP63200，5.06V/2A，给 SuperMini 和 ESP32S3-CAM，和舵机分开
G = "logic"
part("U3", "sesame_power:AP63200WU-7", "AP63200", AP_FP, 10.0, 22.6, 0,
     {"1": "FBL", "2": NC, "3": "VSW", "4": "GND", "5": "SWL", "6": "BSTL"}, G, "EN 悬空 = 上电自动启动")
C("C13", "10uF 25V", "VSW", "GND", 14.2, 19.6, 0, G, C0805)
C("C14", "100nF", "VSW", "GND", 13.6, 21.6, 0, G)
C("C15", "100nF", "BSTL", "SWL", 8.6, 26.0, 0, G)
part("L2", "Device:L", "10uH 2.35A", "sesame_power:IND-SMD_L4.0-W4.0", 5.0, 22.6, 0,
     {"1": "+5V_LOGIC", "2": "SWL"}, G)
R("R15", "33k", "+5V_LOGIC", "FBL", 13.6, 23.6, 0, G, "Vout = 0.8 x (1 + 33k/6.2k) = 5.06V")
R("R16", "6.2k", "FBL", "GND", 13.6, 25.4, 0, G)
C("C16", "22uF 10V", "+5V_LOGIC", "GND", 2.6, 18.2, 90, G, C0805)
C("C17", "22uF 10V", "+5V_LOGIC", "GND", 5.4, 18.2, 90, G, C0805)
hole("J4", "CAM+", WIRE, 2.4, 9.4, "+5V_LOGIC", G)
hole("J5", "CAM-", WIRE, 2.4, 12.0, "GND", G)
part("D4", "Device:LED", "GREEN", LED, 2.6, 14.7, 0, {"1": "GND", "2": "LED_ON"}, G, "开机指示")
R("R17", "2.2k", "+5V_LOGIC", "LED_ON", 5.6, 14.7, 0, G)
# SuperMini 的 5V 脚直连 USB VBUS；D1 防止插 USB 时倒灌进逻辑 5V
part("D1", "Device:D_Schottky", "B5819W", "Diode_SMD:D_SOD-123", 58.6, 3.0, 90, {"1": "5V_MCU", "2": "+5V_LOGIC"}, G)
C("C18", "22uF 10V", "5V_MCU", "GND", 61.1, 4.3, 90, G, C0805, "SuperMini 5V 储能")

# ---- 充电：IP2326 2S，5V 取自 SuperMini 的 USB。ICHG = 90000 / RISET，220k = 0.41A
G = "charge"
part("U4", "sesame_power:IP2326", "IP2326", "Package_DFN_QFN:QFN-24-1EP_4x4mm_P0.5mm_EP2.6x2.6mm_ThermalVias",
     55.0, 15.6, 0,
     {"1": NC, "2": NC, "3": NC, "4": "CHG_NTC", "5": NC, "6": "CHG_LED", "7": "CHG_TIME", "8": NC, "9": NC,
      "10": NC, "11": "CHG_ISET", "12": "CHG_EN", "13": "CHG_VIN", "14": "CHG_BST", "15": "CHG_LX", "16": "CHG_LX",
      "17": "CHG_LX", "18": "GND", "19": "CHG_SYS", "20": "CHG_SYS", "21": "VBAT", "22": "VBAT", "23": NC, "24": NC,
      "25": "GND"}, G, "DP/DM 不接 USB，否则会请求快充高压；CON_SEL 悬空 = 2S；VSET 悬空 = 8.4V")
part("L3", "Device:L", "2.2uH 4A", "sesame_power:IND-SMD_L4.0-W4.0", 60.8, 16.0, 180,
     {"1": "5V_MCU", "2": "CHG_LX"}, G)
C("C19", "10uF 25V", "5V_MCU", "GND", 61.4, 10.4, 90, G, C0805)
R("R18", "0.5", "5V_MCU", "CHG_VIN", 63.2, 19.9, 90, G, "手册典型电路")
C("C20", "10uF 25V", "CHG_VIN", "GND", 60.9, 19.8, 90, G, C0805)
R("R19", "5.1k", "5V_MCU", "GND", 63.6, 10.0, 90, G, "手册典型电路的输入泄放电阻")
C("C21", "100nF", "CHG_BST", "CHG_LX", 58.4, 19.4, 0, G)
C("C22", "22uF 25V", "CHG_SYS", "GND", 56.2, 10.6, 90, G, C1206)
C("C23", "22uF 25V", "CHG_SYS", "GND", 58.6, 10.6, 90, G, C1206)
C("C24", "10uF 25V", "VBAT", "GND", 53.4, 10.8, 90, G, C0805)
C("C25", "10uF 25V", "VBAT", "GND", 51.4, 10.8, 90, G, C0805)
R("R20", "51k", "CHG_NTC", "GND", 50.6, 14.9, 180, G, "不用 NTC 时手册要求接 51k")
R("R21", "100", "CHG_LED", "LED_CHG", 50.6, 16.6, 0, G)
part("D5", "Device:LED", "RED", LED, 47.6, 16.6, 0, {"1": "GND", "2": "LED_CHG"}, G, "亮=充电中，灭=充满或未充电，闪=故障")
R("R22", "68k", "CHG_TIME", "GND", 53.4, 19.8, 270, G, "充电超时 4 小时")
R("R23", "220k", "CHG_ISET", "GND", 55.4, 19.8, 270, G, "0.41A；电池换容量时按 0.5C 改")
# 互锁：逻辑 5V 有电（开关打开）就把 EN 拉低，停止充电，也避免自己给自己充电
R("R24", "100k", "5V_MCU", "CHG_EN", 61.6, 13.0, 0, G)
part("Q5", NMOS, "2N7002", SOT23, 48.0, 19.6, 0,
     {"1": "SW_SENSE", "2": "GND", "3": "CHG_EN"}, G)
R("R25", "47k", "+5V_LOGIC", "SW_SENSE", 47.0, 10.0, 270, G, "5.06V -> 3.44V，同时告诉固件开关状态")
R("R26", "100k", "SW_SENSE", "GND", 49.4, 10.0, 90, G)

# ---- SuperMini：1~9 是 5V 那一排，10~18 是 TX 那一排，都从 USB 一端数起
G = "mcu"
row_a = ["5V_MCU", "GND", "3V3", "GP13", "GP12", "GP11", "GP10", "GP9", "GP8"]
# TX、RX、1、2、3、4、5、6、7。GPIO3 已被板上 USB 检测占用，这里正好不接
row_b = [NC, NC, "VBAT_ADC", "BAT_SENSE_EN", NC, "SERVO_EN", "SW_SENSE", NC, "GP7"]
pins = {str(i + 1): n for i, n in enumerate(row_a)}
pins.update({str(i + 10): n for i, n in enumerate(row_b)})
part("U1", "Connector_Generic:Conn_01x18", "ESP32-S3 SuperMini", "sesame_power:SuperMini_S3_THT",
     MCU_X, ROW_A, 180, pins, G, "倒装在背面，贴片全部焊完后再焊", side="B")

# ---- 屏幕和 PCA9685 的线孔
G = "signal"
for ref, label, net, x in (("TG1", "GND", "GND", 42.8), ("TV1", "3V3", "3V3", 45.1), ("T13", "DC", "GP13", 47.4),
                           ("T9", "PCA SCL", "GP9", 50.0), ("T10", "RES", "GP10", 52.0), ("T11", "SCL", "GP11", 54.3),
                           ("T12", "SDA", "GP12", 56.6)):
    hole(ref, label, WIRE, x, TOP, net, G)
hole("T8", "PCA SDA", WIRE, 42.8, 5.0, "GP8", G)
hole("TV2", "3V3", WIRE, 45.1, 5.0, "3V3", G)
hole("TG2", "GND", WIRE, 46.3, BOT, "GND", G)
hole("T7", "BLK", WIRE, 48.9, BOT, "GP7", G)
hole("TP2", "VSW", TP, 17.5, 8.0, "VSW", G)
hole("TP3", "5V BUCK", TP, 16.9, 18.6, "+5V_BUCK", G)

# ---- 安装孔。原主板第四个孔 (63.35, 6.99) 被 SuperMini 占了，用剩下三个固定
G = "mech"
for ref, x, y in (("H1", 3.05, 2.17), ("H2", 3.05, 26.97), ("H3", 63.35, 2.67)):
    part(ref, "Mechanical:MountingHole", "M2", "sesame_power:MountHole_M2", x, y, 0, {}, G)

POWER_FLAGS = ["GND", "BAT_RAW", "VBAT", "VSW", "+5V_BUCK", "+5V_LOGIC", "5V_MCU", "3V3"]

GROUP_TITLES = {
    "power_in": "电池 / 保险丝 / 防反接 / 主开关",
    "sense": "电量检测（GPIO2 打开，GPIO1 读）",
    "charge": "充电 IP2326 2S（5V 取自 SuperMini USB，开机互锁）",
    "servo": "舵机 5V：TPS56637 + 缓启动开关",
    "logic": "逻辑 5V：AP63200",
    "mcu": "ESP32-S3 SuperMini（倒装）",
    "signal": "彩屏和 PCA9685 信号线孔",
    "mech": "安装孔",
}
GROUP_NOTES = {
    "power_in": ["小滑动开关只接 TS1/TS2，不过主电流"],
    "charge": ["ICHG = 90000 / R23；DP/DM 悬空"],
    "servo": ["SERVO_EN(GPIO4) 高电平打开；PCA9685 板的大电容在 V+ 之后"],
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
