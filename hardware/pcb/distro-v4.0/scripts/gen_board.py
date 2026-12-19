"""生成 Distro Board V4.0 的 PCB（板框、元件摆放、网络、丝印、天线禁布区、内层 GND、预置的电源走线）。

用 KiCad 自带 Python 运行，之后由 route.py 自动布剩下的线。
板子约 71.5 x 32.5mm（外形见 OUTLINE）；4 层：F.Cu 元件和电源 / In1.Cu 整层 GND / In2.Cu 信号和电源 / B.Cu 信号和电源。
坐标沿用 V3.1：原点是 V3.1 板子的左上角，y 向下，单位 mm；加大后的板边在 x、y 上可以是负数。
"""
import os
import sys

import pcbnew

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import design  # noqa: E402
from kicad_common import KICAD_DIR, LOCAL_FP, PROJECT, STOCK_FP, first, parse, symbol_text, uid  # noqa: E402

# 板框：按 TFT130 大屏上壳（hardware/printing/stl/top-covers/Top-Cover-No-Ears-TFT130-v100.stl）在板子高度处的内腔
# 取最大，离壳壁和四角螺丝柱留 0.4mm。装配坐标（上壳 / 内框架 STL）：X = x - 0.963，Z = y - 12.305，板子底面贴在内框架
# 顶面 Y = 21.97。x 负方向那条是天线前面新加的，前端 x = -6.64 离屏幕模组背面约 1.7mm；四个斜角让开上壳螺丝柱；
# x = 64.897 这一端（USB）和 V3.1 一样，那里两侧被螺丝柱卡住，y 只能到 0 ~ 29.245。
OUTLINE = [(-2.35, -1.575), (59.09, -1.575), (60.41, 0.0), (64.008, 0.0), (64.897, 0.889), (64.897, 28.356),
           (64.008, 29.245), (60.51, 29.245), (59.09, 30.945), (-2.35, 30.945), (-5.31, 28.385), (-6.64, 28.385),
           (-6.64, 1.005), (-5.31, 1.005)]
X0, Y0 = min(p[0] for p in OUTLINE), min(p[1] for p in OUTLINE)
X1, Y1 = max(p[0] for p in OUTLINE), max(p[1] for p in OUTLINE)
OX, OY = 100.0, 100.0
MM = pcbnew.FromMM
TO = pcbnew.ToMM
F, B, IN2 = pcbnew.F_Cu, pcbnew.B_Cu, pcbnew.In2_Cu

# 模组 PCB 天线下方和前面加出来的板子：所有铜层不铺铜、不走线
ANTENNA = (X0 - 0.1, Y0 - 0.1, 7.4, 19.3)

# 布线前先固定的走线：(网络, 线宽, 层, 路径)
FIXED = [
    # 电池正极 CN1 -> 开关焊盘 H4：背面沿右边和上边走，从 USB 座两排外壳脚中间穿过
    ("BAT_SW", 1.5, B, [(60.96, 23.007), (60.3, 22.0), (60.3, 3.2), (59.2, 1.3), (47.0, 1.3), (45.974, 1.905)]),
    # USB VBUS：两组 VBUS 焊盘各引出一个过孔，背面汇合后到 Q_USB 漏极旁的三个过孔
    ("VBUS", 0.5, F, [(56.8, 11.647), (55.7, 11.65)]),
    ("VBUS", 0.5, F, [(56.8, 16.547), (55.7, 16.55)]),
    ("VBUS", 1.2, B, [(55.7, 11.65), (55.7, 8.9), (48.3, 8.9), (46.4, 7.0), (46.4, 5.4)]),
    ("VBUS", 0.9, B, [(46.4, 5.4), (46.4, 4.1)]),
    ("VBUS", 1.2, B, [(55.7, 16.55), (54.75, 15.6), (49.4, 15.6), (47.6, 13.8), (47.6, 8.2)]),
    ("VBUS", 0.8, B, [(45.3, 4.1), (47.5, 4.1)]),
    # 舵机 5V：排针这一排到电解电容 C1，走 In2（排针和 C1 都是通孔脚，不用过孔）
    ("5V_SERVO", 1.5, IN2, [(24.76, 24.295), (36.7, 24.295), (36.7, 20.0), (42.446, 14.254), (42.446, 12.827)]),
    # 3.3V：从降压输出到模组电源脚，走 In2，最后从两排舵机排针焊盘中间穿过去
    ("3V3", 0.7, IN2, [(53.2, 16.9), (48.3, 16.9), (48.3, 25.65), (26.6, 25.65), (26.2, 25.565)]),
    ("3V3", 0.5, IN2, [(26.2, 25.565), (10.79, 25.565), (10.79, 21.0)]),
    ("3V3", 0.4, F, [(10.79, 21.0), (10.3, 20.5), (9.37, 20.2), (9.525, 19.0)]),
    # U7 (LTC4416) 是 0.5mm 脚距，电源网络的默认线宽进不去，这五个脚手工用细线引出（都只是检测和栅极驱动，没有大电流）
    ("GATE_USB", 0.2, F, [(49.9, 5.2), (48.25, 5.2), (48.25, 7.24), (48.05, 7.44), (47.575, 7.44)]),
    ("VSYS", 0.25, F, [(49.9, 6.2), (48.75, 6.2), (48.75, 8.8)]),
    ("VBUS", 0.25, F, [(49.9, 5.7), (52.2, 5.7)]),
    ("VBUS", 0.3, B, [(52.2, 5.7), (52.2, 8.9)]),
    ("VBAT_RAW", 0.25, F, [(49.9, 6.7), (51.3, 6.7)]),
    ("VBAT_RAW", 0.3, IN2, [(51.3, 6.7), (50.2, 5.6), (44.0, 5.6), (42.418, 4.0), (42.418, 1.905)]),
    ("GATE_BAT", 0.2, F, [(49.9, 7.2), (50.85, 7.2), (51.3, 7.65), (51.3, 7.75)]),
    ("GATE_BAT", 0.2, IN2, [(51.3, 7.75), (44.81, 7.75), (44.5, 7.44)]),
    ("GATE_BAT", 0.2, F, [(44.5, 7.44), (43.393, 7.44)]),
    # VBUS 旁路电容：背面正好是电池干线，打不了过孔，从 H4 焊盘和电容之间绕到 Q_USB 漏极
    ("VBUS", 0.3, F, [(48.6, 1.82), (48.1, 1.82), (47.9, 2.02), (47.9, 3.7), (47.5, 4.1)]),
    # ---- 10 路舵机信号：U5 两排脚各自往芯片肚子里打过孔，再从模组下方斜着走到排针 ----
    # 最左边两路 (S0 / S1) 要从天线禁布区下沿和排针之间挤过去，走背面；云台水平 (S8) 也走背面；其余走 In2
    ("PWM0", 0.2, F, [(33.125, 1.538), (33.125, 2.5), (32.8, 2.9), (32.8, 3.0)]),
    ("PWM0", 0.2, B, [(32.8, 3.0), (16.1, 19.7), (1.9, 19.7), (1.9, 21.755)]),
    ("PWM2", 0.2, F, [(31.825, 1.538), (31.825, 4.975)]),
    ("PWM2", 0.2, B, [(31.825, 4.975), (16.65, 20.15), (4.44, 20.15), (4.44, 21.755)]),
    ("PWM4", 0.2, F, [(30.525, 1.538), (30.525, 3.0)]),
    ("PWM4", 0.2, IN2, [(30.525, 3.0), (24.2, 3.0), (6.98, 20.22), (6.98, 21.755)]),
    ("PWM6", 0.2, F, [(29.225, 1.538), (29.225, 3.6)]),
    ("PWM6", 0.2, IN2, [(29.225, 3.6), (25.4, 3.6), (9.52, 19.48), (9.52, 21.755)]),
    ("PWM8", 0.2, F, [(27.925, 7.262), (27.925, 4.2)]),
    ("PWM8", 0.2, IN2, [(27.925, 4.2), (26.8, 4.2), (12.06, 18.94), (12.06, 21.755)]),
    ("PWM10", 0.2, F, [(29.225, 7.262), (29.225, 4.9)]),
    ("PWM10", 0.2, IN2, [(29.225, 4.9), (28.1, 4.9), (14.6, 18.4), (14.6, 21.755)]),
    ("PWM12", 0.2, F, [(30.525, 7.262), (30.525, 4.475)]),
    ("PWM12", 0.2, IN2, [(30.525, 4.475), (17.14, 17.86), (17.14, 21.755)]),
    ("PWM14", 0.2, F, [(31.825, 7.262), (31.825, 5.775)]),
    ("PWM14", 0.2, IN2, [(31.825, 5.775), (19.68, 17.92), (19.68, 21.755)]),
    ("PWM11", 0.2, F, [(29.875, 7.262), (29.875, 8.1), (29.3, 8.675), (29.3, 9.15)]),
    ("PWM11", 0.2, B, [(29.3, 9.15), (22.22, 16.23), (22.22, 21.755)]),
    ("PWM15", 0.2, F, [(32.475, 7.262), (32.475, 6.3), (33.0, 5.8), (33.2, 5.6)]),
    ("PWM15", 0.2, IN2, [(33.2, 5.6), (33.2, 8.1), (24.76, 16.54), (24.76, 21.755)]),
    # ---- 大电流路径的主干：先画死，布线器就不会在上面打过孔或穿线；布线后再铺铜加宽 ----
    # VSYS：两颗 MOS 源极 -> 输入电容 C13 -> U2 VIN；向右到 C12 / U3
    ("VSYS", 1.0, F, [(33.15, 9.4), (33.6, 8.95), (49.53, 8.95)]),
    ("VSYS", 1.0, F, [(42.1, 8.95), (42.1, 7.44)]),
    ("VSYS", 1.0, F, [(46.28, 8.95), (46.28, 7.44)]),
    ("VSYS", 0.4, F, [(39.9, 7.08), (39.9, 8.95)]),
    ("VSYS", 0.6, F, [(33.14, 9.4), (33.14, 11.65)]),
    ("VSYS", 0.6, F, [(49.53, 9.0), (51.53, 9.0)]),
    ("VSYS", 0.5, F, [(51.53, 9.0), (51.53, 9.95)]),
    # 开关节点 PH：U2 PH 脚 -> 续流二极管阴极 -> 电感；自举电容
    ("PH", 1.0, F, [(34.4, 16.95), (37.7, 16.95)]),
    ("PH", 1.5, F, [(34.5, 17.0), (34.5, 21.5)]),
    ("PH", 0.4, F, [(35.76, 12.48), (35.76, 16.95)]),
    # 舵机 5V：电感 -> 排针 5V 这一排（正反两面）-> 输出电容 C9
    ("5V_SERVO", 1.5, F, [(27.9, 23.2), (26.2, 24.295), (24.76, 24.295)]),
    ("5V_SERVO", 1.2, F, [(24.76, 24.295), (1.9, 24.295)]),
    ("5V_SERVO", 1.2, B, [(24.76, 24.295), (1.9, 24.295)]),
    ("5V_SERVO", 1.0, F, [(27.9, 23.5), (27.35, 24.6), (27.35, 27.1)]),
    # 3.3V 降压：开关节点和输出
    ("U3_LX", 0.6, F, [(51.53, 10.9), (50.9, 11.6), (50.9, 13.9)]),
    ("U3_LX", 0.3, F, [(52.19, 12.17), (50.9, 12.17)]),
    ("3V3", 0.8, F, [(54.15, 16.0), (53.2, 16.9)]),
    ("3V3", 0.6, F, [(53.2, 16.9), (52.6, 17.5), (52.175, 18.2)]),
    # 开关焊盘 H3 -> Q_BAT 漏极；VBUS 过孔 -> Q_USB 漏极
    ("VBAT_RAW", 2.0, F, [(42.418, 1.905), (42.418, 5.6)]),
    ("VBUS", 0.6, F, [(45.3, 4.1), (45.5, 5.0)]),
    ("VBUS", 0.6, F, [(46.4, 4.1), (46.4, 5.0)]),
    ("VBUS", 0.6, F, [(47.5, 4.1), (47.3, 5.0)]),
    ("VBAT_RAW", 0.4, F, [(40.08, 2.5), (41.5, 2.5)]),
    # R9（E1 上拉到电池）接到同一条 In2 细线上
    ("VBAT_RAW", 0.3, F, [(56.71, 6.7), (57.75, 6.6)]),
    ("VBAT_RAW", 0.3, IN2, [(57.75, 6.6), (51.4, 6.6), (51.3, 6.7)]),
    # 降压输入/输出电容的 GND：就近打过孔到内层 GND
    ("GND", 0.6, F, [(31.25, 9.4), (30.15, 8.75), (30.15, 9.65)]),
    ("GND", 0.6, F, [(29.25, 27.1), (30.45, 26.9), (30.45, 27.8)]),
    ("GND", 0.5, F, [(50.1, 12.0), (49.53, 10.9), (49.2, 12.0)]),
    ("GND", 0.5, F, [(50.62, 18.2), (49.55, 18.2)]),
    # 续流二极管阳极：左右共 5 个过孔
    ("GND", 0.8, F, [(38.07, 12.2), (39.55, 12.3)]),
    ("GND", 0.6, F, [(39.55, 11.4), (39.55, 13.2)]),
    ("GND", 0.5, F, [(36.65, 11.6), (37.5, 12.2), (36.65, 12.9)]),
    # USB 座的 GND 脚接到旁边的外壳通孔脚；R11 的 GND 借 USB 的 GND 脚
    ("GND", 0.4, F, [(57.3, 17.347), (57.3, 18.42), (57.7, 18.42)]),
    ("GND", 0.4, F, [(57.3, 10.847), (57.3, 9.78), (57.7, 9.78)]),
    ("GND", 0.25, F, [(53.62, 18.2), (54.2, 17.35), (57.0, 17.35)]),
    # U3 的 GND 脚：背面正好是 VBUS 干线，过孔只能放在芯片两排脚中间；R7 的 GND 接过来
    ("GND", 0.3, F, [(53.81, 9.95), (52.67, 9.95)]),
    ("GND", 0.25, F, [(55.35, 9.48), (54.6, 9.95), (53.81, 9.95)]),
    # U7 的两个 GND 脚
    ("GND", 0.25, F, [(54.1, 6.2), (54.1, 5.7), (52.95, 5.7), (52.95, 4.5)]),
    # U2 软启动电容和补偿电阻的 GND；软启动线从两个过孔中间穿过去
    ("GND", 0.3, F, [(28.12, 9.95), (28.12, 10.5), (28.62, 11.0), (29.2, 11.0), (29.2, 11.89)]),
    ("U2_SS", 0.2, F, [(29.08, 9.95), (29.75, 10.45), (30.2, 10.45), (30.6, 10.85), (30.6, 11.65)]),
    # EN 电容的 GND：正下方是上面两条背面走线，过孔放到两个排针中间
    ("GND", 0.3, F, [(12.26, 20.15), (12.9, 20.15), (13.33, 20.58), (13.33, 20.8)]),
]
# 电感正下方的正面不走线（避开开关节点的磁场和电场）：(名字, x1, y1, x2, y2)
NO_TRACKS = [("No tracks under L1", 29.5, 18.8, 32.5, 25.8), ("No tracks under U4", 51.55, 13.0, 53.05, 16.2)]
# 大电流元件的 GND 焊盘用实心连接铺铜（其余用花焊盘，方便焊接）
SOLID_GND = ("D1", "C13", "C9", "C12", "C17", "U2", "U3")
# (网络, x, y[, 外径, 孔径])，默认 0.8 / 0.4
FIXED_VIAS = [("VBUS", 55.7, 11.65), ("VBUS", 55.7, 16.55), ("VBUS", 45.3, 4.1), ("VBUS", 46.4, 4.1),
              ("VBUS", 47.5, 4.1), ("3V3", 53.2, 16.9), ("3V3", 10.79, 21.0, 0.6, 0.3),
              ("VBUS", 52.2, 5.7, 0.6, 0.3), ("VBAT_RAW", 51.3, 6.7, 0.6, 0.3), ("GATE_BAT", 51.3, 7.75, 0.6, 0.3),
              ("GATE_BAT", 44.5, 7.44, 0.6, 0.3), ("PWM0", 32.8, 3.0, 0.6, 0.3), ("PWM2", 31.825, 4.975, 0.6, 0.3),
              ("PWM4", 30.525, 3.0, 0.6, 0.3), ("PWM6", 29.225, 3.6, 0.6, 0.3), ("PWM8", 27.925, 4.2, 0.6, 0.3),
              ("PWM10", 29.225, 4.9, 0.6, 0.3), ("PWM12", 30.525, 4.475, 0.6, 0.3), ("PWM14", 31.825, 5.775, 0.6, 0.3),
              ("PWM11", 29.3, 9.15, 0.6, 0.3), ("PWM15", 33.2, 5.6, 0.6, 0.3),
              ("GND", 13.33, 20.8, 0.6, 0.3),
              ("GND", 30.15, 8.75, 0.6, 0.3), ("GND", 30.15, 9.65, 0.6, 0.3), ("GND", 30.45, 26.9, 0.6, 0.3),
              ("GND", 30.45, 27.8, 0.6, 0.3), ("GND", 49.2, 12.0, 0.6, 0.3), ("GND", 50.1, 12.0, 0.6, 0.3),
              ("GND", 49.55, 18.2, 0.6, 0.3),
              ("GND", 39.55, 11.4, 0.6, 0.3), ("GND", 39.55, 12.3, 0.6, 0.3), ("GND", 39.55, 13.2, 0.6, 0.3),
              ("GND", 36.65, 11.6, 0.6, 0.3), ("GND", 36.65, 12.9, 0.6, 0.3),
              ("VBAT_RAW", 57.75, 6.6, 0.6, 0.3),
              ("GND", 52.67, 9.95, 0.6, 0.3), ("GND", 52.95, 4.5, 0.6, 0.3), ("GND", 29.2, 11.0, 0.6, 0.3)]

# (文字, x, y, 字号[, 角度])
SILK = []


def pin_names(lib_id):
    names = {}

    def walk(n):
        for c in n:
            if isinstance(c, list) and c:
                if c[0] == "pin":
                    names[str(first(c, "number")[1])] = str(first(c, "name")[1])
                else:
                    walk(c)
    walk(parse(symbol_text(lib_id)))
    return names


PIN_NAMES = {p["ref"]: pin_names(p["lib_id"]) for p in design.PARTS}


def P(x, y):
    return pcbnew.VECTOR2I(MM(OX + x), MM(OY + y))


def load_fp(fpid):
    nick, name = fpid.split(":")
    lib = LOCAL_FP if nick == design.LIB else os.path.join(STOCK_FP, nick + ".pretty")
    fp = pcbnew.FootprintLoad(lib, name)
    if fp is None:
        raise RuntimeError("找不到封装 " + fpid)
    fp.SetFPID(pcbnew.LIB_ID(nick, name))
    return fp


def unconnected(ref, pin):
    name = PIN_NAMES[ref].get(pin, f"Pin_{pin}")
    return f"unconnected-({ref}-{name}-Pad{pin})"


def silk(board, text, x, y, size, layer=pcbnew.F_SilkS, angle=0):
    t = pcbnew.PCB_TEXT(board)
    t.SetText(text)
    t.SetPosition(P(x, y))
    t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(MM(size), MM(size)))
    t.SetTextThickness(MM(max(0.1, size * 0.16)))
    t.SetTextAngleDegrees(angle)
    if layer == pcbnew.B_SilkS:
        t.SetMirrored(True)
    board.Add(t)


def zone(board, net, layer, points, priority=0, solid=False, clearance=0.3):
    z = pcbnew.ZONE(board)
    z.SetLayer(layer)
    z.SetNet(board.FindNet(net))
    z.SetAssignedPriority(priority)
    ol = z.Outline()
    ol.NewOutline()
    for x, y in points:
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS)
    z.SetPadConnection(pcbnew.ZONE_CONNECTION_FULL if solid else pcbnew.ZONE_CONNECTION_THERMAL)
    z.SetThermalReliefGap(MM(0.3))
    z.SetThermalReliefSpokeWidth(MM(0.6))
    z.SetLocalClearance(MM(clearance))
    z.SetMinThickness(MM(0.2))
    board.Add(z)
    return z


def build():
    board = pcbnew.BOARD()
    board.SetCopperLayerCount(4)
    board.SetLayerType(pcbnew.In1_Cu, pcbnew.LT_POWER)
    board.GetDesignSettings().SetBoardThickness(MM(1.6))
    for net in sorted(design.nets()):
        board.Add(pcbnew.NETINFO_ITEM(board, net))
    # 空着的引脚用 KiCad 原理图给的网络名，否则一致性检查会报网络冲突
    for p in design.PARTS:
        for pin, net in p["pins"].items():
            if net is None:
                board.Add(pcbnew.NETINFO_ITEM(board, unconnected(p["ref"], pin)))
    pts = OUTLINE
    for (x1, y1), (x2, y2) in zip(pts, pts[1:] + pts[:1]):
        sh = pcbnew.PCB_SHAPE(board)
        sh.SetShape(pcbnew.SHAPE_T_SEGMENT)
        sh.SetStart(P(x1, y1))
        sh.SetEnd(P(x2, y2))
        sh.SetLayer(pcbnew.Edge_Cuts)
        sh.SetWidth(MM(0.1))
        board.Add(sh)
    for p in design.PARTS:
        fp = load_fp(p["footprint"])
        board.Add(fp)
        ref = p["ref"]
        fp.SetReference(ref)
        fp.SetValue(p["value"])
        fp.SetPath(pcbnew.KIID_PATH("/" + uid("sym", ref)))
        fp.SetPosition(P(p["x"], p["y"]))
        fp.SetOrientationDegrees(p["rot"])
        for name, val in (("LCSC", p["lcsc"]), ("Note", p["note"])):
            if val:
                fp.SetField(name, val)
                fp.GetField(name).SetVisible(False)
        for pad in fp.Pads():
            num = pad.GetNumber()
            if num in p["pins"]:
                net = p["pins"][num]
                pad.SetNet(board.FindNet(net or unconnected(ref, num)))
                if net == "GND" and ref in SOLID_GND:
                    pad.SetLocalZoneConnection(pcbnew.ZONE_CONNECTION_FULL)
        fp.Value().SetVisible(False)
        fp.Reference().SetVisible(False)
    z = pcbnew.ZONE(board)
    z.SetIsRuleArea(True)
    z.SetLayerSet(pcbnew.LSET.AllCuMask())
    z.SetDoNotAllowTracks(True)
    z.SetDoNotAllowVias(True)
    z.SetDoNotAllowZoneFills(True)
    z.SetDoNotAllowPads(False)
    z.SetDoNotAllowFootprints(False)
    ol = z.Outline()
    ol.NewOutline()
    x1, y1, x2, y2 = ANTENNA
    for x, y in ((x1, y1), (x2, y1), (x2, y2), (x1, y2)):
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetZoneName("ESP32 antenna keepout")
    board.Add(z)
    for name, x1, y1, x2, y2 in NO_TRACKS:
        z = pcbnew.ZONE(board)
        z.SetIsRuleArea(True)
        z.SetLayer(F)
        z.SetDoNotAllowTracks(True)
        z.SetDoNotAllowVias(False)
        z.SetDoNotAllowZoneFills(False)
        z.SetDoNotAllowPads(False)
        z.SetDoNotAllowFootprints(False)
        ol = z.Outline()
        ol.NewOutline()
        for x, y in ((x1, y1), (x2, y1), (x2, y2), (x1, y2)):
            ol.Append(MM(OX + x), MM(OY + y))
        z.SetZoneName(name)
        board.Add(z)
    # In1 整层 GND：所有信号和电源的回流层，布线器不会走这一层
    zone(board, "GND", pcbnew.In1_Cu, OUTLINE)   # 离板边 0.3mm 由设计规则保证
    for net, width, layer, path in FIXED:
        for (xa, ya), (xb, yb) in zip(path, path[1:]):
            t = pcbnew.PCB_TRACK(board)
            t.SetStart(P(xa, ya))
            t.SetEnd(P(xb, yb))
            t.SetWidth(MM(width))
            t.SetLayer(layer)
            t.SetNet(board.FindNet(net))
            t.SetLocked(True)
            board.Add(t)
    for net, x, y, *size in FIXED_VIAS:
        v = pcbnew.PCB_VIA(board)
        v.SetPosition(P(x, y))
        v.SetWidth(MM(size[0] if size else 0.8))
        v.SetDrill(MM(size[1] if size else 0.4))
        v.SetNet(board.FindNet(net))
        v.SetLocked(True)
        board.Add(v)
    for text, x, y, size, *angle in SILK:
        silk(board, text, x, y, size, angle=angle[0] if angle else 0)
    return board


def verify_fixed(path):
    """KiCad 保存时会把碰在一起的走线/过孔改成同一个网络，短路就被悄悄藏起来了。这里重新读回来核对。"""
    board = pcbnew.LoadBoard(path)
    want = {}
    for net, width, layer, pts in FIXED:
        for a, b in zip(pts, pts[1:]):
            want[(layer, P(*a).x, P(*a).y, P(*b).x, P(*b).y)] = net
    for net, x, y, *_ in FIXED_VIAS:
        want[("via", P(x, y).x, P(x, y).y)] = net
    bad = []
    for t in board.GetTracks():
        if t.Type() == pcbnew.PCB_VIA_T:
            key = ("via", t.GetPosition().x, t.GetPosition().y)
        else:
            key = (t.GetLayer(), t.GetStart().x, t.GetStart().y, t.GetEnd().x, t.GetEnd().y)
        if key in want and want.pop(key) != t.GetNetname():
            bad.append(f"{key} 变成了 {t.GetNetname()}")
    if bad or want:
        raise SystemExit("预置走线网络不对（多半是和别的网络碰上了）：\n" + "\n".join(bad + [f"丢失 {k}" for k in want]))


if __name__ == "__main__":
    os.makedirs(KICAD_DIR, exist_ok=True)
    out = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
    pcbnew.SaveBoard(out, build())
    verify_fixed(out)
    print("wrote", out)
