"""Sesame AI 主板（rev B，65×29mm）的单一数据源：元件、封装、立创编号和每个引脚的网络。

gen_schematic.py 和 gen_pcb.py 都从这里读取，保证原理图和 PCB 一致。
修改连接关系时只改这个文件，然后重新运行生成脚本。

rev B 相对 rev A：
- 尺寸缩到 65×29mm，沿用原版 V3.1 的外形和安装孔，装进原版机身不用改打印件；
- 摄像头改为独立的 ESP32-CAM（ESP-NOW 无线），主板不再有 DVP 摄像头接口，
  改为给 ESP32-CAM 提供一路独立的 5V 电源；
- 去掉 UART 排针；舵机串联电阻改为 4 合 1 排阻；元件双面贴装。
"""

# ---------------------------------------------------------------------------
# 常用封装
# ---------------------------------------------------------------------------
R0603 = "Resistor_SMD:R_0603_1608Metric"
C0603 = "Capacitor_SMD:C_0603_1608Metric"
C0805 = "Capacitor_SMD:C_0805_2012Metric"
HDR = "Connector_PinHeader_2.54mm:PinHeader_1x{:02d}_P2.54mm_Vertical"
SERVO_HDR = "sesame:ServoHeader_1x03_P2.54mm"

# 立创/嘉立创编号（基础库优先，basic 元件免换料费）
LCSC_R = {
    "220": "C22962", "1k": "C21190", "4.7k": "C23162", "5.1k": "C23186", "6.2k": "C4260", "10k": "C25804",
    "20k": "C4184", "33k": "C4216", "47k": "C25819", "62k": "C23221", "75k": "C23242",
    "100k": "C25803",
}
LCSC_C = {
    ("100nF", "0603"): "C14663", ("10nF", "0603"): "C57112",
    ("1uF", "0603"): "C15849", ("10uF", "0603"): "C19702",
    ("10uF", "0805"): "C15850", ("22uF", "0805"): "C45783",
}

NC = None  # 引脚不连接

PARTS = []


def part(ref, lib_id, value, footprint, pins, group, lcsc="", note="", smt=True):
    """pins: {引脚号: 网络名 或 NC}"""
    PARTS.append(dict(ref=ref, lib_id=lib_id, value=value, footprint=footprint,
                      pins=pins, group=group, lcsc=lcsc, note=note, smt=smt))


def R(ref, value, a, b, group, note=""):
    part(ref, "Device:R", value, R0603, {"1": a, "2": b}, group, LCSC_R[value], note)


def C(ref, value, a, b, group, size="0603", note=""):
    fp = C0603 if size == "0603" else C0805
    part(ref, "Device:C", value, fp, {"1": a, "2": b}, group, LCSC_C[(value, size)], note)


# ---------------------------------------------------------------------------
# 1. 电池输入、开关与防反接
# ---------------------------------------------------------------------------
G = "power_in"
part("J1", "Connector_Generic:Conn_01x02", "BATTERY 2S 7.4V",
     "Connector_JST:JST_XH_B2B-XH-A_1x02_P2.50mm_Vertical",
     {"1": "VBAT_IN", "2": "GND"}, G, "C158012",
     note="XH2.54 电池座；1 脚为正极（丝印 +），接线前用万用表确认电池插头极性", smt=False)
part("J2", "Connector_Generic:Conn_01x02", "POWER SW",
     "Connector_Wire:SolderWire-0.5sqmm_1x02_P4.6mm_D0.9mm_OD2.1mm",
     {"1": "VBAT_IN", "2": "VBAT_SW"}, G,
     note="船型开关焊线孔；不装开关时用粗导线短接", smt=False)
part("Q1", "sesame:AO4407A", "AO4407A", "sesame:SOP-8_L5.0-W4.0-P1.27-LS6.0-BL",
     {"1": "VBAT", "2": "VBAT", "3": "VBAT", "4": "Q1_G",
      "5": "VBAT_SW", "6": "VBAT_SW", "7": "VBAT_SW", "8": "VBAT_SW"}, G, "C2841482",
     note="P-MOS 防反接：电池接反时关断")
R("R1", "10k", "Q1_G", "GND", G)
C("C1", "22uF", "VBAT", "GND", G, size="0805", note="电池输入储能")
# 电池电压检测：8.4V -> 2.08V，接 ADC1 (GPIO3)
R("R2", "100k", "VBAT", "VBAT_ADC", G)
R("R3", "33k", "VBAT_ADC", "GND", G)
C("C2", "100nF", "VBAT_ADC", "GND", G)

# ---------------------------------------------------------------------------
# 2. USB-C（只取 5V，不接 PD 芯片）——装在板子底面，对准上盖的 USB 开口
# ---------------------------------------------------------------------------
G = "usb"
part("J3", "sesame:USB_C_16P", "USB-C", "sesame:USB-C-SMD_TYPE-C-16PIN-2MD-073",
     {"A1B12": "GND", "B1A12": "GND", "A4B9": "VBUS", "B4A9": "VBUS",
      "A5": "CC1", "B5": "CC2", "A6": "USB_DP", "B6": "USB_DP",
      "A7": "USB_DN", "B7": "USB_DN", "A8": NC, "B8": NC,
      "13": "GND", "14": "GND"}, G, "C2765186")
R("R4", "5.1k", "CC1", "GND", G)
R("R5", "5.1k", "CC2", "GND", G)
part("U1", "sesame:USBLC6-2SC6", "USBLC6-2SC6", "sesame:SOT-23-6_L2.9-W1.6-P0.95-LS2.8-BL",
     {"1": "USB_DN", "6": "USB_DN", "3": "USB_DP", "4": "USB_DP",
      "2": "GND", "5": "VBUS"}, G, "C2687116", note="USB 静电保护")
C("C3", "10uF", "VBUS", "GND", G, size="0805")

# 3.3V / 摄像头 5V 的输入选择：电池或 USB，谁高用谁（肖特基二极管“或”）
part("D1", "Device:D_Schottky", "B5819W", "sesame:SOD-123_L2.7-W1.6-LS3.7-RD-1",
     {"1": "VSYS", "2": "VBAT"}, G, "C8598")
part("D2", "Device:D_Schottky", "B5819W", "sesame:SOD-123_L2.7-W1.6-LS3.7-RD-1",
     {"1": "VSYS", "2": "VBUS"}, G, "C8598")

# ---------------------------------------------------------------------------
# 3. 舵机 5V/6A 降压（只由电池供电，USB 不带舵机）
# ---------------------------------------------------------------------------
G = "buck5v"
part("U2", "sesame:TPS56637RPAR", "TPS56637", "sesame:VQFN-HR-10_L3.0-W3.0_RPA",
     {"1": "EN5", "2": "FB5", "3": "GND", "4": NC, "5": NC, "6": "SW5",
      "7": "BST5", "8": "VBAT", "9": "GND", "10": "GND"}, G, "C841386",
     note="MODE 接地 = Eco 模式，轻载省电")
C("C4", "10uF", "VBAT", "GND", G, size="0805")
C("C5", "10uF", "VBAT", "GND", G, size="0805")
C("C6", "100nF", "VBAT", "GND", G)
R("R6", "100k", "VBAT", "EN5", G, note="EN 分压，保证 EN 不超过 6V")
R("R7", "47k", "EN5", "GND", G)
C("C7", "100nF", "BST5", "SW5", G)
part("L1", "Device:L", "3.3uH 10A", "sesame:IND-SMD_ASPI-0630LR-R47M-T15",
     {"1": "SW5", "2": "+5V_SERVO"}, G, "C2041346")
R("R8", "75k", "+5V_SERVO", "FB5", G, note="Vout = 0.6 x (1 + 75k/10k) = 5.1V")
R("R9", "10k", "FB5", "GND", G)
C("C8", "22uF", "+5V_SERVO", "GND", G, size="0805")
C("C9", "22uF", "+5V_SERVO", "GND", G, size="0805")
C("C10", "22uF", "+5V_SERVO", "GND", G, size="0805")
part("C11", "Device:C_Polarized", "470uF 10V", "sesame:CAP-SMD_BD6.3-L6.6-W6.6-FD",
     {"1": "+5V_SERVO", "2": "GND"}, G, "C335982", note="舵机 5V 储能，吸收舵机启动电流")

# ---------------------------------------------------------------------------
# 4. 3.3V/2A 降压 AP63200（ESP32、OLED、PCA9685、IMU）
#    AP63200：3.8~32V 输入，2A，500kHz。BST/SW 相邻、FB 在另一侧，小板子上好布线。
# ---------------------------------------------------------------------------
G = "buck3v3"
AP = "sesame:AP63200WU-7"
AP_FP = "sesame:SOT-23-6_L2.9-W1.6-P0.95-LS2.8-BR"
part("U3", AP, "AP63200", AP_FP,
     {"1": "FB33", "2": NC, "3": "VSYS", "4": "GND", "5": "SW33", "6": "BST33"}, G, "C2071868",
     note="EN 悬空 = 上电自动启动")
C("C13", "10uF", "VSYS", "GND", G, size="0805")
C("C14", "100nF", "VSYS", "GND", G)
C("C16", "100nF", "BST33", "SW33", G)
part("L2", "Device:L", "6.8uH 1.6A", "sesame:IND-SMD_L4.0-W4.0_FNR40XXS",
     {"1": "SW33", "2": "+3V3"}, G, "C167832")
R("R10", "62k", "+3V3", "FB33", G, note="Vout = 0.8 x (1 + 62k/20k) = 3.28V")
R("R11", "20k", "FB33", "GND", G)
C("C17", "22uF", "+3V3", "GND", G, size="0805")
C("C18", "22uF", "+3V3", "GND", G, size="0805")
part("D3", "Device:LED", "RED PWR", "sesame:LED0603-RD", {"1": "GND", "2": "PWR_LED"}, G,
     "C2286")
R("R12", "1k", "+3V3", "PWR_LED", G)

# ---------------------------------------------------------------------------
# 5. ESP32-CAM 独立 5V 电源（AP63200 设为 5V，和舵机电源分开，避免舵机干扰摄像头）
# ---------------------------------------------------------------------------
G = "buckcam"
part("U7", AP, "AP63200", AP_FP,
     {"1": "FBCAM", "2": NC, "3": "VSYS", "4": "GND", "5": "SWCAM", "6": "BSTCAM"}, G,
     "C2071868", note="EN 悬空 = 上电自动启动")
C("C30", "10uF", "VSYS", "GND", G, size="0805")
C("C31", "100nF", "VSYS", "GND", G)
C("C33", "100nF", "BSTCAM", "SWCAM", G)
part("L3", "Device:L", "10uH 2.35A", "sesame:IND-SMD_L4.0-W4.0",
     {"1": "SWCAM", "2": "+5V_CAM"}, G, "C602032")
R("R30", "33k", "+5V_CAM", "FBCAM", G, note="Vout = 0.8 x (1 + 33k/6.2k) = 5.06V")
R("R31", "6.2k", "FBCAM", "GND", G)
C("C34", "22uF", "+5V_CAM", "GND", G, size="0805")
C("C35", "22uF", "+5V_CAM", "GND", G, size="0805")
part("J5", "Connector_Generic:Conn_01x02", "ESP32-CAM 5V", HDR.format(2),
     {"1": "+5V_CAM", "2": "GND"}, G,
     note="接 ESP32-CAM 的 5V 和 GND 两根线；模块端建议再并 470uF 电容", smt=False)

# ---------------------------------------------------------------------------
# 6. ESP32-S3（I2C、OLED 引脚沿用现有 ESP-IDF 固件）
# ---------------------------------------------------------------------------
G = "mcu"
_esp = {str(n): NC for n in range(1, 42)}
_esp.update({
    "1": "GND", "40": "GND", "41": "GND", "2": "+3V3", "3": "ESP_EN",
    "8": "OLED_RES", "12": "I2C_SDA", "13": "USB_DN", "14": "USB_DP", "15": "VBAT_ADC",
    "17": "I2C_SCL", "19": "OLED_SCK", "20": "OLED_MOSI", "21": "OLED_CS", "22": "OLED_DC",
    "25": "LED_STATUS", "27": "BOOT", "31": "IMU_INT",
})
part("U4", "sesame:ESP32-S3-WROOM-1-N16R8", "ESP32-S3-WROOM-1-N16R8",
     "sesame:WIRELM-SMD_ESP32-S3-WROOM-1", _esp, G, "C2913202",
     note="摄像头改用 ESP32-CAM 后，原 DVP 引脚全部空出；IO45/46 为启动配置脚，不连接")
C("C20", "10uF", "+3V3", "GND", G, size="0805")
C("C21", "100nF", "+3V3", "GND", G)
R("R13", "10k", "+3V3", "ESP_EN", G)
C("C22", "1uF", "ESP_EN", "GND", G, note="EN 上电延时")
R("R14", "10k", "+3V3", "BOOT", G)
TACT = "sesame:KEY-SMD_L4.0-W3.0-LS4.9-1"
part("SW1", "Switch:SW_Push", "RST", TACT, {"1": "ESP_EN", "2": "GND"}, G, "C49234124")
part("SW2", "Switch:SW_Push", "BOOT", TACT, {"1": "BOOT", "2": "GND"}, G, "C49234124")
part("D4", "Device:LED", "GREEN STATUS", "sesame:LED0603-RD", {"1": "GND", "2": "LED_STATUS_A"},
     G, "C72043")
R("R15", "1k", "LED_STATUS", "LED_STATUS_A", G)

# ---------------------------------------------------------------------------
# 7. PCA9685 舵机 PWM（I2C 地址 0x40，通道与现有固件一致）
# ---------------------------------------------------------------------------
G = "servo"
pca = {"1": "GND", "2": "GND", "3": "GND", "4": "GND", "5": "GND", "24": "GND",
       "14": "GND", "28": "+3V3", "23": "GND", "25": "GND",
       "26": "I2C_SCL", "27": "I2C_SDA"}
# (通道, 关节名)。通道号与现有固件一致。
# 两排舵机排针按 PCA9685 的两排引脚分配，走线最短：
#   A 排（板子 y=0 一侧）对着 PCA9685 的 LED8~15 一排；B 排（y=29 一侧）对着 LED0~7 一排。
# 每个排针旁边的丝印写着关节名，插舵机时按名字插即可。
SERVOS_A = [(15, "TILT"), (14, "L4"), (12, "L3"), (11, "PAN"), (10, "R3")]
SERVOS_B = [(0, "R1"), (2, "R2"), (4, "L1"), (6, "L2"), (8, "R4")]
SERVOS = SERVOS_A + SERVOS_B
LED_PIN = {i: str(6 + i) if i < 8 else str(15 + i - 8) for i in range(16)}
used = {ch for ch, _ in SERVOS}
for ch in range(16):
    pca[LED_PIN[ch]] = f"PWM{ch}" if ch in used else NC
part("U5", "sesame:PCA9685PW", "PCA9685PW", "sesame:TSSOP-28_L9.7-W4.4-P0.65-LS6.4-TL",
     pca, G, "C2678753", note="A0~A5、EXTCLK、OE 接地")
C("C23", "100nF", "+3V3", "GND", G)
C("C24", "10uF", "+3V3", "GND", G, size="0805")
R("R16", "4.7k", "+3V3", "I2C_SDA", G)
R("R17", "4.7k", "+3V3", "I2C_SCL", G)
# 舵机信号串联 220Ω：每排 4 合 1 排阻 + 1 颗单电阻。排阻 1-8、2-7、3-6、4-5 各是一颗电阻
RPACK = "sesame:RES-ARRAY-SMD_0603-8P-L3.2-W1.6-BL"
for ref, group in (("RN1", SERVOS_A[:4]), ("RN2", SERVOS_B[3::-1])):
    pins = {}
    for k, (ch, name) in enumerate(group):
        pins[str(k + 1)], pins[str(8 - k)] = f"PWM{ch}", f"SERVO_{name}"
    part(ref, "Device:R_Pack04", "220x4", RPACK, pins, G, "C29719",
         note="舵机信号串联电阻，保护 PCA9685 输出")
for ref, (ch, name) in (("R20", SERVOS_A[4]), ("R21", SERVOS_B[4])):
    R(ref, "220", f"PWM{ch}", f"SERVO_{name}", G)
for n, (ch, name) in enumerate(SERVOS):
    part(f"J{10 + n}", "Connector_Generic:Conn_01x03", f"{name} CH{ch}", SERVO_HDR,
         {"1": f"SERVO_{name}", "2": "+5V_SERVO", "3": "GND"}, G,
         note="舵机插头：橙=信号，红=+5V，棕=GND", smt=False)

# ---------------------------------------------------------------------------
# 8. OLED 接口与 IMU
# ---------------------------------------------------------------------------
G = "periph"
OLED = ["GND", "+3V3", "OLED_SCK", "OLED_MOSI", "OLED_RES", "OLED_DC", "OLED_CS"]
OLED_LABELS = ["GND", "VCC", "D0", "D1", "RES", "DC", "CS"]
part("J6", "Connector_Generic:Conn_01x07", "OLED SPI", HDR.format(7),
     {str(i + 1): n for i, n in enumerate(OLED)}, G,
     note="顺序与 7 针 SSD1306 模块一致；直接焊线或焊弯针排针", smt=False)
part("U6", "sesame:QMI8658A", "QMI8658A", "sesame:LGA-14_L3.0-W2.5-P0.50-TL",
     {"1": "+3V3", "2": NC, "3": NC, "4": "IMU_INT", "5": "+3V3", "6": "GND",
      "7": "GND", "8": "+3V3", "9": NC, "10": NC, "11": NC, "12": "+3V3",
      "13": "I2C_SCL", "14": "I2C_SDA"}, G, "C3021082",
     note="六轴 IMU，I2C 地址 0x6B（SA0 接高），CS 接高选 I2C")
C("C25", "100nF", "+3V3", "GND", G)
C("C26", "100nF", "+3V3", "GND", G)

# 测试点（底面小焊盘）：上电调试时用万用表量
for i, net in enumerate(["VBAT", "+5V_SERVO", "+3V3", "GND", "+5V_CAM"]):
    part(f"TP{i + 1}", "Connector:TestPoint", net, "TestPoint:TestPoint_Pad_D1.0mm",
         {"1": net}, "power_in", smt=False)

# 安装孔（与机身框架上的 Ø1.75 自攻螺丝孔对齐）
for i in range(4):
    part(f"H{i + 1}", "Mechanical:MountingHole", "M2", "sesame:MountingHole_2.2mm_M2_Compact",
         {}, "power_in", smt=False)

# 需要 PWR_FLAG 的电源网络（告诉 ERC 这些网络有电源驱动）
POWER_FLAGS = ["GND", "VBAT_IN", "VBAT_SW", "VBAT", "VBUS", "VSYS", "+5V_SERVO", "+3V3",
               "+5V_CAM"]

GROUP_TITLES = {
    "power_in": "电池输入 / 开关 / 防反接 / 电压检测",
    "usb": "USB-C（烧录与调试供电，装在底面）",
    "buck5v": "舵机 5V/6A 降压 TPS56637",
    "buck3v3": "3.3V/2A 降压 AP63200",
    "buckcam": "ESP32-CAM 5V 降压 AP63200",
    "mcu": "ESP32-S3-WROOM-1-N16R8",
    "servo": "PCA9685 + 10 路舵机",
    "periph": "OLED / IMU",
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
        print(f"{net:14s} {len(n[net]):3d}  {' '.join(r + '.' + p for r, p in n[net][:12])}")
    single = [k for k, v in n.items() if len(v) < 2]
    print("\n只连了一个引脚的网络:", single)
    print("元件数:", len(PARTS))
