"""Sesame Distro Board V4.0 的单一数据源：元件、封装、立创编号、每个引脚的网络和摆放位置。

gen_schematic.py 和 gen_board.py 都从这里读取，保证原理图和 PCB 一致。改连接或位置只改这个文件。

电路沿用 V3.1（EasyEDA 源文件在 ../distro-v3.1），改动：
- 板载 PCA9685，舵机排针从 8 路加到 10 路（8 条腿 + 云台 2 路），通道和现有 ESP-IDF 固件一致；
- 两颗电源切换 P-MOS 改成漏极接输入、源极接 VSYS（V3.1 接反，体二极管会倒灌）；
- VSYS 上的 10uF 电容从 6.3V 换成 25V，舵机输出陶瓷电容从 6.3V 换成 25V；
- 扩展排针改成屏幕 7 针线序；
- 板框按 TFT130 大屏上壳的内腔加大（见 gen_board.py 的 OUTLINE），天线前面加两颗 M2 安装孔。
USB-C、电池座、开关焊盘、电解电容、I2C 座、扩展排针和原来两颗安装孔的位置与 V3.1 相同。
全部元件在正面。坐标原点是 V3.1 板子的左上角，y 向下，单位 mm；x=0 一端是天线，x=65 一端是 USB-C。
"""
PARTS = []
NC = None
LIB = "sesame_distro"

R0402 = "Resistor_SMD:R_0402_1005Metric"
R0603 = "Resistor_SMD:R_0603_1608Metric"
C0402 = "Capacitor_SMD:C_0402_1005Metric"
C0603 = "Capacitor_SMD:C_0603_1608Metric"
C0805 = "Capacitor_SMD:C_0805_2012Metric"
NEXFET = "Package_SON:VSON-8_3.3x3.3mm_P0.65mm_NexFET"
TACT = LIB + ":KEY-SMD_L4.0-W3.0-LS4.9-1"
SERVO_HDR = LIB + ":ServoHeader_1x03_Dense"

# 立创编号。除注明外都取自 V3.1 的 BOM；0805 电容取自本仓库 pcb_ai / pcb_power 的 BOM
LCSC_R = {"1k": "C11702", "4.7k": "C25900", "10k": "C25744", "33k": "C25779", "100k": "C25741",
          "24k": "C23352", "62k 0.1%": "C136961", "45.3k": "C325695"}
C_100N = "C3152552"      # 100nF 50V 0402
C_22U_25V = "C45783"     # 22uF 25V 0805
C_10U_25V = "C15850"     # 10uF 25V 0805


def part(ref, lib_id, value, fp, x, y, rot, pins, group, lcsc="", note="", smt=True):
    PARTS.append(dict(ref=ref, lib_id=lib_id, value=value, footprint=fp, x=x, y=y, rot=rot,
                      pins=pins, group=group, note=note, lcsc=lcsc, smt=smt, side="F"))


def R(ref, value, a, b, x, y, rot, group, fp=R0402, note=""):
    part(ref, "Device:R", value, fp, x, y, rot, {"1": a, "2": b}, group, LCSC_R[value], note)


def C(ref, value, a, b, x, y, rot, group, lcsc, fp=C0402, note=""):
    part(ref, "Device:C", value, fp, x, y, rot, {"1": a, "2": b}, group, lcsc, note)


# ---------------------------------------------------------------------------
# USB-C 与 PD 诱骗
# ---------------------------------------------------------------------------
G = "usb"
part("USBC1", LIB + ":USB_C_16P", "TYPE-C-31-M-12", "Connector_USB:USB_C_Receptacle_HRO_TYPE-C-31-M-12",
     61.241, 14.097, 90,
     {"A4": "VBUS", "B9": "VBUS", "A9": "VBUS", "B4": "VBUS", "A5": "CC1", "B5": "CC2",
      "A6": "USB_DP", "B6": "USB_DP", "A7": "USB_DN", "B7": "USB_DN", "A8": NC, "B8": NC,
      "A1": "GND", "B12": "GND", "A12": "GND", "B1": "GND", "SH": "GND"}, G, "C165948",
     "位置与 V3.1 相同，插口朝板子右侧")
part("U8", LIB + ":CH224K", "CH224K", "Package_SO:SSOP-10-1EP_3.9x4.9mm_P1mm_EP2.1x3.3mm", 53.0, 23.2, 0,
     {"1": "CH_VDD", "2": NC, "3": NC, "4": NC, "5": NC, "6": "CC2", "7": "CC1", "8": "CH_VBUS",
      "9": "CH_CFG1", "10": NC, "11": "GND"}, G, "C970725", "PD 诱骗 12V；DP/DM 悬空，只用 CC 协商")
R("R4", "1k", "CH_VDD", "VBUS", 52.2, 19.75, 0, G, note="CH224K 供电限流")
C("C10", "1uF", "GND", "CH_VDD", 50.2, 19.75, 0, G, "C527031")
R("R8", "10k", "VBUS", "CH_VBUS", 54.9, 19.75, 0, G, note="VBUS 检测")
R("R11", "24k", "GND", "CH_CFG1", 54.45, 18.2, 0, G, R0603, "CFG1 对地 24k = 请求 12V")

# ---------------------------------------------------------------------------
# 电池输入与电源二选一（理想二极管）
# ---------------------------------------------------------------------------
G = "mux"
part("CN1", "Connector_Generic:Conn_01x02", "XH2.54-2P BAT", "Connector_JST:JST_XH_B2B-XH-A_1x02_P2.50mm_Vertical",
     60.96, 23.007, 270, {"1": "BAT_SW", "2": "GND"}, G, "C22391422",
     "电池座：1 脚（靠 USB 一侧）是电池正极。位置和极性与 V3.1 相同，接电池前用万用表确认插头极性", smt=False)
part("H4", "Connector:TestPoint", "SW", LIB + ":WirePad_3.0x3.0_D1.5", 45.974, 1.905, 0, {"1": "BAT_SW"}, G,
     note="电源开关焊线孔（电池正极一侧）", smt=False)
part("H3", "Connector:TestPoint", "SW", LIB + ":WirePad_3.0x3.0_D1.5", 42.418, 1.905, 0, {"1": "VBAT_RAW"}, G,
     note="电源开关焊线孔（主板一侧）", smt=False)
part("Q_BAT", LIB + ":CSD25402Q3A", "CSD25402Q3A", NEXFET, 42.418, 6.0, 90,
     {"5": "VBAT_RAW", "1": "VSYS", "2": "VSYS", "3": "VSYS", "4": "GATE_BAT"}, G, "C111356",
     "漏极接电池、源极接 VSYS：关断时体二极管反偏，USB 的 12V 不会倒灌进电池")
part("Q_USB", LIB + ":CSD25402Q3A", "CSD25402Q3A", NEXFET, 46.6, 6.0, 90,
     {"5": "VBUS", "1": "VSYS", "2": "VSYS", "3": "VSYS", "4": "GATE_USB"}, G, "C111356",
     "漏极接 VBUS、源极接 VSYS：只接电池时不会倒灌到 USB 口")
part("U7", LIB + ":LTC4416EMS", "LTC4416EMS", "Package_SO:MSOP-10_3x3mm_P0.5mm", 52.0, 6.2, 180,
     {"9": "VBAT_RAW", "10": "GATE_BAT", "2": "U7_E1", "1": NC, "3": "GND",
      "7": "VBUS", "6": "GATE_USB", "4": "GND", "5": NC, "8": "VSYS"}, G, "C694754",
     "两路都使能，哪路电压高用哪路")
R("R9", "100k", "U7_E1", "VBAT_RAW", 56.2, 6.7, 0, G)
C("C_MUX1", "100nF", "GND", "VBAT_RAW", 39.6, 2.5, 0, G, C_100N)
C("C_MUX2", "100nF", "VSYS", "GND", 39.9, 6.6, 90, G, C_100N)
C("C_MUX3", "100nF", "GND", "VBUS", 48.6, 2.3, 90, G, C_100N)

# ---------------------------------------------------------------------------
# 舵机电源：TPS54531，5.76V
# ---------------------------------------------------------------------------
G = "buck5"
part("U2", LIB + ":TPS54531DDA", "TPS54531DDA", "Package_SO:HSOP-8-1EP_3.9x4.9mm_P1.27mm_EP2.41x3.1mm_ThermalVias",
     32.5, 14.3, 270,
     {"1": "U2_BOOT", "2": "VSYS", "3": NC, "4": "U2_SS", "5": "VSENSE", "6": "U2_COMP", "7": "GND",
      "8": "PH", "9": "GND"}, G, "C544938", "EN 悬空 = 常开")
C("C13", "10uF 25V", "GND", "VSYS", 32.2, 9.4, 0, G, C_10U_25V, C0805, "U2 输入电容，V3.1 用的是 6.3V 0402")
C("C2", "100nF", "PH", "U2_BOOT", 35.76, 12.0, 90, G, "C3891429")
C("C3", "10nF", "GND", "U2_SS", 28.6, 9.95, 0, G, "C15195", note="软启动")
part("D1", "Device:D_Schottky", "SS54", "Diode_SMD:D_SMA", 38.07, 14.2, 90, {"1": "PH", "2": "GND"}, G, "C123946")
part("L1", "Device:L", "4.7uH APH0630", "Inductor_SMD:L_APV_APH0630", 31.0, 22.3, 180,
     {"1": "PH", "2": "5V_SERVO"}, G, "C5349705")
R("R2", "62k 0.1%", "5V_SERVO", "VSENSE", 27.8, 17.05, 90, G, R0603, "0.8V x (1 + 62k/10k) = 5.76V")
R("R12", "10k", "GND", "VSENSE", 29.2, 16.6, 90, G)
C("C19", "47pF", "U2_COMP", "GND", 29.2, 14.5, 90, G, "C1567")
C("C6", "3.3nF", "U2_COMP", "U2_COMP_RC", 27.8, 13.9, 90, G, "C1613", C0603)
R("R14", "33k", "U2_COMP_RC", "GND", 29.2, 12.4, 90, G)
C("C9", "22uF 25V", "5V_SERVO", "GND", 28.3, 27.1, 0, G, C_22U_25V, C0805, "V3.1 是两颗 22uF 6.3V 0603")
part("C1", "Device:C_Polarized", "820uF 10V", "Capacitor_THT:CP_Radial_D8.0mm_P3.50mm", 42.446, 12.827, 0,
     {"1": "5V_SERVO", "2": "GND"}, G, "C2898774", "舵机储能电解，位置与 V3.1 相同；1 脚正极", smt=False)

# ---------------------------------------------------------------------------
# 逻辑电源：SY8120B1，3.3V
# ---------------------------------------------------------------------------
G = "buck3"
part("U3", LIB + ":SY8120B1ABC", "SY8120B1ABC", "Package_TO_SOT_SMD:SOT-23-6", 52.67, 9.95, 180,
     {"1": "U3_BS", "2": "GND", "3": "U3_FB", "4": "VSYS", "5": "VSYS", "6": "U3_LX"}, G, "C88474")
C("C12", "10uF 25V", "GND", "VSYS", 49.53, 9.95, 90, G, C_10U_25V, C0805, "U3 输入电容")
C("C7", "100nF", "U3_LX", "U3_BS", 52.67, 12.17, 0, G, "C3891429")
part("U4", "Device:L", "4.7uH APH0420", "Inductor_SMD:L_APV_APH0420", 52.3, 15.05, 0,
     {"1": "U3_LX", "2": "3V3"}, G, "C5349668", "3.3V 电感（沿用 V3.1 的位号）")
C("C17", "22uF", "GND", "3V3", 51.4, 18.2, 0, G, "C59461", C0603)
R("R6", "45.3k", "U3_FB", "3V3", 57.3, 7.93, 0, G, R0603, "0.6V x (1 + 45.3k/10k) = 3.32V")
R("R7", "10k", "GND", "U3_FB", 55.35, 9.0, 90, G)

# ---------------------------------------------------------------------------
# 主控
# ---------------------------------------------------------------------------
G = "mcu"
esp = {str(i): NC for i in range(1, 42)}
esp.update({"1": "GND", "40": "GND", "41": "GND", "2": "3V3", "3": "EN", "27": "IO0",
            "12": "IO8", "17": "IO9",                       # I2C：SDA / SCL
            "13": "USB_DN", "14": "USB_DP",                 # GPIO19 / GPIO20
            "19": "IO11", "20": "IO12", "21": "IO13", "22": "IO14", "8": "IO15",   # 屏幕 SPI
            "39": "IO1", "38": "IO2"})
part("U1", LIB + ":ESP32-S3-WROOM-1-N16R8", "ESP32-S3-WROOM-1-N16R8", LIB + ":WIRELM-SMD_ESP32-S3-WROOM-1",
     17.145, 9.906, 90, esp, G, "C2913202", "位置与 V3.1 相同，天线朝板子左侧")
C("C11", "100nF", "GND", "3V3", 8.89, 20.15, 0, G, C_100N, note="紧贴模组 1、2 脚")
C("C14NB", "10uF", "3V3", "GND", 6.7, 20.15, 0, G, "C15525")
C("C5", "1uF", "EN", "GND", 11.78, 20.15, 0, G, "C52923", note="EN 上电延时，紧贴模组 3 脚")
R("R15", "10k", "EN", "3V3", 56.2, 5.6, 0, G)
R("R5", "10k", "IO0", "3V3", 56.2, 4.5, 0, G)
part("BOOT", "Switch:SW_Push", "BOOT", TACT, 52.2, 2.0, 0, {"1": "IO0", "2": "GND"}, G, "C49234124")
part("RST", "Switch:SW_Push", "RST", TACT, 58.2, 2.0, 0, {"1": "EN", "2": "GND"}, G, "C49234124")
part("LED1", "Device:LED", "KT-0603R", "LED_SMD:LED_0603_1608Metric", 59.8, 4.7, 0, {"1": "GND", "2": "LED_A"}, G,
     "C2286", "3.3V 电源指示")
R("R3", "1k", "3V3", "LED_A", 59.8, 6.1, 0, G)

# ---------------------------------------------------------------------------
# 舵机：PCA9685 + 10 路排针
# ---------------------------------------------------------------------------
G = "servo"
# (排针, PCA9685 通道, 关节)，从板子左端排到右端。通道与 firmware/espidf 一致：腿用偶数通道，云台用 11、15
SERVOS = [("S0", 0, "R1"), ("S1", 2, "R2"), ("S2", 4, "L1"), ("S3", 6, "L2"), ("S4", 8, "R4"),
          ("S5", 10, "R3"), ("S6", 12, "L3"), ("S7", 14, "L4"), ("S8", 11, "PAN"), ("S9", 15, "TILT")]
SERVO_X0, SERVO_PITCH, SERVO_Y = 1.9, 2.54, 26.835     # 1 脚（GND）的位置；2 脚 5V、3 脚信号依次向板内
pca = {str(i): "GND" for i in (1, 2, 3, 4, 5, 14, 23, 24, 25)}      # A0~A5、OE、EXTCLK 接地：地址 0x40，输出常开
pca.update({str(i): NC for i in range(6, 23) if i != 14})
pca.update({"26": "IO9", "27": "IO8", "28": "3V3"})
for _ref, _ch, _joint in SERVOS:
    pca[str(_ch + 6 if _ch < 8 else _ch + 7)] = f"PWM{_ch}"
part("U5", LIB + ":PCA9685PW", "PCA9685PW", "Package_SO:TSSOP-28_4.4x9.7mm_P0.65mm", 32.15, 4.4, 270, pca, G,
     "C2678753", "I2C 地址 0x40")
C("C20", "100nF", "3V3", "GND", 38.4, 7.3, 0, G, C_100N)
for _i, (_ref, _ch, _joint) in enumerate(SERVOS):
    part(_ref, "Connector_Generic:Conn_01x03", f"{_joint} CH{_ch}", SERVO_HDR, SERVO_X0 + SERVO_PITCH * _i, SERVO_Y, 180,
         {"1": "GND", "2": "5V_SERVO", "3": f"PWM{_ch}"}, G, "C52016391",
         "1 脚 GND 靠板边，2 脚 5.76V，3 脚信号靠模组", smt=False)

# ---------------------------------------------------------------------------
# 扩展接口
# ---------------------------------------------------------------------------
G = "conn"
part("U6", "Connector_Generic:Conn_01x10", "EXPANSION", LIB + ":PinHeader_1x10_Dense", 32.766, 27.305, 90,
     {"1": "5V_SERVO", "2": "IO1", "3": "IO2", "4": "GND", "5": "3V3", "6": "IO11", "7": "IO12",
      "8": "IO15", "9": "IO14", "10": "IO13"}, G, "",
     "4~10 脚 = 7 针 SPI 屏：GND VCC SCL SDA RES DC CS/BLK", smt=False)
part("JST1", "Connector_Generic:Conn_01x04", "XH2.54-4P I2C", "Connector_JST:JST_XH_B4B-XH-A_1x04_P2.50mm_Vertical",
     46.041, 21.717, 180, {"1": "GND", "2": "3V3", "3": "IO9", "4": "IO8"}, G, "C144395",
     "GND 3V3 SCL SDA，位置和线序与 V3.1 相同", smt=False)
R("R1", "4.7k", "3V3", "IO8", 39.6, 25.33, 0, G)
R("R13", "4.7k", "3V3", "IO9", 42.0, 25.33, 0, G)

# ---------------------------------------------------------------------------
# 安装孔
# ---------------------------------------------------------------------------
G = "mech"
# M2 自攻螺丝把板子拧到内框架顶面。MH1 / MH2 对准内框架 v121 上现成的 Ø1.75 底孔；
# MH3 / MH4 在天线前面加出来的那条板子上，内框架那里是 9mm 厚的实心，需要自己钻 Ø1.6 底孔（装配坐标 X=-3.6，Z=-10.8 / 14.8）
for _ref, _x, _y in (("MH1", 63.343, 2.666), ("MH2", 63.343, 6.984), ("MH3", -2.64, 1.505), ("MH4", -2.64, 27.105)):
    part(_ref, "Mechanical:MountingHole", "M2", LIB + ":MountHole_M2_NPTH", _x, _y, 0, {}, G, smt=False)

POWER_FLAGS = ["GND", "VBUS", "BAT_SW", "VBAT_RAW", "VSYS", "5V_SERVO", "3V3"]

GROUP_TITLES = {
    "usb": "USB-C + CH224K（PD 诱骗 12V）",
    "mux": "电池输入 / 电源开关 / 电池与 USB 二选一",
    "buck5": "舵机电源 TPS54531：5.76V 5A",
    "buck3": "逻辑电源 SY8120B1：3.3V",
    "mcu": "ESP32-S3-WROOM-1-N16R8",
    "servo": "PCA9685 + 10 路舵机排针",
    "conn": "扩展排针 / I2C 座",
    "mech": "安装孔",
}
GROUP_NOTES = {
    "usb": ["CFG1 对地 24k = 12V；CH224K 经 R4 供电"],
    "mux": ["Q_BAT / Q_USB：漏极接输入，源极接 VSYS（V3.1 接反）", "电池 2S 7.4V：CN1 -> H4 -> 外接开关 -> H3"],
    "buck5": ["VOUT = 0.8V x (1 + R2/R12) = 5.76V"],
    "buck3": ["VOUT = 0.6V x (1 + R6/R7) = 3.32V"],
    "mcu": ["I2C: SDA=IO8 SCL=IO9；屏幕 SPI: IO11 IO12 IO13 IO14 IO15"],
    "servo": ["腿：CH0 2 4 6 8 10 12 14；云台：CH11 CH15", "A0~A5 OE EXTCLK 接地，地址 0x40"],
    "conn": ["U6 4~10 脚直接插 7 针 SPI 屏"],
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
