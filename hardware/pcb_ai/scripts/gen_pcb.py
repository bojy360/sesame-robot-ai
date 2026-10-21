"""第一步：根据 design.py 生成 PCB（板框、元件摆放、电源平面、天线禁布区、关键电源走线）。

必须用 KiCad 自带的 Python 运行（见 build.sh）。
之后由 route.py 调用 Freerouting 自动布剩下的信号线。
"""
import math
import os
import sys

import pcbnew

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import design  # noqa: E402
from kicad_common import KICAD_DIR, LOCAL_FP, PROJECT, STOCK_FP, uid  # noqa: E402

W, H = 65.0, 29.0          # 板子尺寸 mm（与原版 V3.1 相同，能装进原版机身）
OX, OY = 100.0, 100.0      # 板子左上角在 KiCad 画布上的位置
MM = pcbnew.FromMM


def P(x, y):
    return pcbnew.VECTOR2I(MM(OX + x), MM(OY + y))


# ---------------------------------------------------------------------------
# 摆放表：ref -> (x, y, 角度[, "B"])。坐标以板子左上角为原点，单位 mm，y 向下；
# "B" 表示放在底面（坐标仍按从顶面看）。
#
# 板子在机身里的方向：x=0 一端朝机器人前方（OLED 那头），x=65 一端是 USB 口（朝后）；
# y=0 一侧是机器人右侧（R 腿），y=29 一侧是左侧（L 腿）。
# 机身尺寸来自 hardware/cad/Sesame-ESP32-v122.step：
# - 板子用 3.5mm 隔离柱垫高，四个孔对准框架上的 Ø1.75 自攻孔；
# - 底面 USB-C 正好对准上盖后壁的 USB 开口；
# - 船型开关的焊片在 x≈45~56 上方，离板面约 5.8mm，这块只放矮元件。
# ---------------------------------------------------------------------------
PLACE = {
    # ---- 顶面 ----
    "U4": (16.39, 14.5, 90),                       # ESP32，天线朝 x=0
    "U5": (33.0, 14.5, 90),                        # PCA9685，夹在两排舵机中间
    "C11": (41.8, 14.6, 90),                       # 舵机 5V 储能电解（7.7mm 高，不能放开关下面）
    "U2": (43.5, 8.0, 90), "C4": (42.3, 4.6, 180), "C7": (46.8, 5.6, 0),
    "L1": (51.8, 8.6, 0),
    "C8": (57.0, 6.2, 90), "C9": (59.2, 6.2, 90), "C10": (57.0, 9.7, 90),
    "J6": (9.0, 1.4, 90),                          # OLED 7 个焊盘（前端，离 OLED 近）
    "J5": (49.6, 27.6, 90),                        # ESP32-CAM 5V 焊盘
    "J1": (58.8, 22.6, 270),                       # 电池 XH2.54
    "J2": (63.6, 21.5, 270),                       # 开关焊线孔

    "H1": (3.05, 2.17, 0), "H2": (3.05, 26.97, 0), "H3": (63.35, 2.67, 0), "H4": (63.35, 6.99, 0),  # noqa

    # ---- 底面 ----
    # USB（右端）
    "J3": (60.8, 15.0, 270, "B"),                  # USB-C，开口朝 x=65
    "U1": (55.2, 15.0, 0, "B"), "R4": (56.2, 11.6, 0, "B"), "R5": (56.9, 19.5, 90, "B"),
    "C3": (51.9, 11.4, 90, "B"), "D2": (53.2, 18.8, 90, "B"),
    # 防反接与电池输入（中间）
    "Q1": (46.5, 16.0, 0, "B"), "R1": (51.6, 18.8, 90, "B"), "C1": (42.9, 12.4, 180, "B"),
    "D1": (50.0, 15.2, 90, "B"), "C5": (42.0, 3.3, 180, "B"), "C6": (41.4, 6.8, 180, "B"),
    "R6": (39.4, 9.2, 0, "B"), "R7": (39.4, 10.8, 0, "B"),
    "R8": (39.4, 12.8, 180, "B"), "R9": (39.4, 15.2, 0, "B"),
    # ESP32-CAM 5V 降压（右上）
    "U7": (50.0, 5.6, 180, "B"), "L3": (54.6, 5.6, 0, "B"), "C30": (46.9, 5.2, 90, "B"),
    "C31": (50.0, 3.3, 0, "B"), "C33": (51.6, 8.6, 0, "B"),
    "R30": (47.2, 7.9, 0, "B"), "R31": (47.2, 9.4, 0, "B"),
    "C34": (58.2, 4.0, 90, "B"), "C35": (58.2, 7.4, 90, "B"),
    "TP5": (53.6, 26.0, 0, "B"), "TP1": (52.9, 22.0, 0, "B"),
    # 3.3V 降压（ESP32 正下方）
    "U3": (14.6, 9.0, 0, "B"), "L2": (9.9, 9.4, 180, "B"), "C16": (12.5, 6.4, 180, "B"),
    "C13": (14.6, 11.6, 180, "B"), "C14": (14.6, 13.4, 180, "B"),
    "R10": (18.3, 7.4, 0, "B"), "R11": (18.3, 8.9, 0, "B"),
    "C17": (9.2, 5.4, 0, "B"), "C18": (9.4, 12.9, 0, "B"),
    # ESP32 周边
    "C20": (9.8, 21.2, 90, "B"), "C21": (11.8, 21.2, 90, "B"),
    "R13": (10.4, 24.0, 0, "B"), "C22": (13.6, 24.0, 0, "B"), "R14": (20.0, 24.0, 0, "B"),
    "SW1": (10.6, 26.9, 0, "B"), "SW2": (18.2, 26.9, 0, "B"),
    "U6": (19.8, 18.6, 0, "B"), "C25": (17.2, 18.6, 90, "B"), "C26": (22.4, 18.6, 270, "B"),
    # 指示灯放底面（顶面排针旁没有 3.3V 平面，走线太挤）
    "D3": (9.0, 17.4, 0, "B"), "R12": (11.6, 17.4, 0, "B"),
    "D4": (21.4, 3.3, 0, "B"), "R15": (24.0, 3.3, 0, "B"),
    "R2": (24.4, 15.0, 90, "B"), "R3": (24.4, 18.0, 90, "B"), "C2": (24.4, 21.0, 90, "B"),
    "TP3": (8.8, 15.0, 0, "B"), "TP4": (11.2, 15.0, 0, "B"),
    # PCA9685 周边
    "RN1": (33.5, 8.85, 0), "R20": (36.9, 8.85, 0),            # 顶面，PCA9685 与 A 排之间
    "RN2": (33.5, 20.15, 180), "R21": (36.9, 20.15, 0),        # 顶面，PCA9685 与 B 排之间
    "C23": (29.6, 18.4, 0, "B"), "C24": (33.0, 18.4, 0, "B"),
    "R16": (36.4, 17.6, 0, "B"), "R17": (36.4, 19.3, 0, "B"),
    "TP2": (39.8, 18.6, 0, "B"),
}
# 两排舵机：前 5 个在 y=0 一侧（右腿 + 云台水平），后 5 个在 y=29 一侧
# 两排的信号脚（方焊盘）都朝向板子中间的 PCA9685：A 排旋转 180°
for i in range(10):
    x = 27.5 + (i % 5) * 2.54
    PLACE[f"J{10 + i}"] = (x, 6.38, 180) if i < 5 else (x, 22.62, 0)


def load_fp(fpid):
    nick, name = fpid.split(":")
    lib = LOCAL_FP if nick == "sesame" else os.path.join(STOCK_FP, nick + ".pretty")
    fp = pcbnew.FootprintLoad(lib, name)
    if fp is None:
        raise RuntimeError("找不到封装 " + fpid)
    fp.SetFPID(pcbnew.LIB_ID(nick, name))
    return fp


def add_zone(board, net, layer, pts, priority=0, name=""):
    z = pcbnew.ZONE(board)
    z.SetLayer(layer)
    if net:
        z.SetNet(board.FindNet(net))
    ol = z.Outline()
    ol.NewOutline()
    for x, y in pts:
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetAssignedPriority(priority)
    z.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS)  # 删掉孤立的死铜
    z.SetMinThickness(MM(0.2))
    z.SetPadConnection(pcbnew.ZONE_CONNECTION_THT_THERMAL)
    z.SetThermalReliefGap(MM(0.3))
    z.SetThermalReliefSpokeWidth(MM(0.5))
    z.SetLocalClearance(MM(0.25))
    if name:
        z.SetZoneName(name)
    board.Add(z)
    return z


def add_keepout(board, pts, name):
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
    for x, y in pts:
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetZoneName(name)
    board.Add(z)


def rect(x1, y1, x2, y2):
    return [(x1, y1), (x2, y1), (x2, y2), (x1, y2)]


def silk_text(board, text, x, y, size=1.0, angle=0, layer=pcbnew.F_SilkS, bold=False):
    t = pcbnew.PCB_TEXT(board)
    t.SetText(text)
    t.SetPosition(P(x, y))
    t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(MM(size), MM(size)))
    t.SetTextThickness(MM(size * (0.2 if bold else 0.15)))
    t.SetTextAngleDegrees(angle)
    if layer == pcbnew.B_SilkS:
        t.SetMirrored(True)
    board.Add(t)


def track(board, net, pts, width, layer=pcbnew.F_Cu):
    for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
        t = pcbnew.PCB_TRACK(board)
        t.SetStart(P(x1, y1)); t.SetEnd(P(x2, y2))
        t.SetWidth(MM(width)); t.SetLayer(layer)
        t.SetNet(board.FindNet(net))
        t.SetLocked(True)
        board.Add(t)


def via(board, net, x, y, d=0.8, drill=0.4):
    v = pcbnew.PCB_VIA(board)
    v.SetPosition(P(x, y))
    v.SetWidth(MM(d)); v.SetDrill(MM(drill))
    v.SetNet(board.FindNet(net))
    v.SetLocked(True)
    board.Add(v)


def power_copper(board):
    """大电流路径：手工固定的宽走线，自动布线会绕开它们。坐标对应上面的摆放表。"""

    # 电池 J1(+) -> 开关 J2 第 1 脚：顶层和底层各走一条宽线
    for layer in (pcbnew.F_Cu, pcbnew.B_Cu):
        track(board, "VBAT_IN", [(58.8, 22.6), (59.9, 21.5), (63.6, 21.5)], 1.5, layer)
    # 开关 J2 第 2 脚 -> 防反接 MOS 漏极（底面），沿板子下边绕过 J1、J5
    track(board, "VBAT_SW", [(63.6, 26.1), (62.4, 27.4), (56.2, 27.4), (56.2, 23.6),
                             (51.6, 23.6), (48.4, 20.4), (48.4, 18.77)], 1.4, pcbnew.B_Cu)
    track(board, "VBAT_SW", [(44.6, 18.77), (48.4, 18.77)], 0.6, pcbnew.B_Cu)
    # MOS 源极 -> 22uF -> 过孔 -> TPS56637 VIN（顶面）。这里用固定的宽走线而不是铺铜，
    # 因为自动布线器会把别的线从铺铜中间穿过去，把铺铜切断。
    track(board, "VBAT", [(44.6, 13.23), (47.13, 13.23)], 0.6, pcbnew.B_Cu)
    track(board, "VBAT", [(44.6, 13.23), (44.6, 12.4), (43.35, 12.4)], 1.0, pcbnew.B_Cu)  # 经过 C1 正极
    track(board, "VBAT", [(43.35, 12.4), (43.25, 10.6), (43.25, 5.4), (42.95, 3.3)], 1.0, pcbnew.B_Cu)
    track(board, "VBAT", [(43.25, 6.8), (42.18, 6.8)], 0.5, pcbnew.B_Cu)
    for x, y in ((43.25, 5.4), (44.2, 5.1)):
        via(board, "VBAT", x, y, 0.8, 0.4)
    track(board, "VBAT", [(43.25, 4.6), (43.25, 6.6)], 0.6)
    track(board, "VBAT", [(44.2, 5.1), (43.25, 5.1)], 0.6)
    track(board, "VBAT", [(44.2, 5.1), (43.25, 5.1)], 0.6, pcbnew.B_Cu)
    # SW 节点：QFN 的 SW 焊盘只有 0.25mm 宽，先细后粗接到电感 L1
    track(board, "SW5", [(45.0, 7.59), (46.0, 7.59)], 0.25)
    track(board, "SW5", [(46.0, 7.8), (48.2, 8.2)], 1.2)
    track(board, "SW5", [(47.57, 5.6), (47.8, 6.9)], 0.5)
    track(board, "BST5", [(44.9, 7.09), (46.03, 5.6)], 0.25)
    # 电感 -> 输出电容 -> 过孔 -> 舵机 5V 平面（内层 2）
    track(board, "+5V_SERVO", [(54.82, 7.4), (60.3, 7.4), (60.3, 9.6)], 1.0)
    track(board, "+5V_SERVO", [(55.6, 10.0), (57.0, 10.65)], 1.0)
    for y in (7.6, 8.6, 9.6):
        via(board, "+5V_SERVO", 60.3, y)
    via(board, "+5V_SERVO", 41.8, 19.6)            # 470uF 正极旁
    track(board, "+5V_SERVO", [(41.8, 17.27), (41.8, 19.6)], 1.0)
    # 几个挤在一起、自动打孔和自动布线都失败过的电源脚，手工给过孔
    via(board, "+5V_SERVO", 40.6, 13.95, 0.6, 0.3)                       # R8 反馈分压上端
    track(board, "+5V_SERVO", [(40.18, 12.8), (40.6, 13.95)], 0.3, pcbnew.B_Cu)
    via(board, "+3V3", 27.5, 11.3, 0.6, 0.3)                             # PCA9685 VDD
    track(board, "+3V3", [(28.78, 11.3), (27.5, 11.3)], 0.3)
    track(board, "+3V3", [(27.5, 11.3), (27.9, 11.7), (27.9, 18.0), (28.82, 18.4)], 0.3, pcbnew.B_Cu)
    # 3.3V 反馈电阻 R10 的上端、USB 静电保护 U1 的 GND 脚（布线器都没连上）
    via(board, "+3V3", 16.5, 7.05, 0.6, 0.3)
    track(board, "+3V3", [(16.5, 7.05), (17.47, 7.4)], 0.3, pcbnew.B_Cu)
    via(board, "GND", 55.2, 14.5, 0.45, 0.2)
    track(board, "GND", [(55.2, 13.85), (55.2, 14.5)], 0.3, pcbnew.B_Cu)
    # 电池电压 -> TPS56637 的 EN 分压电阻 R6
    track(board, "VBAT", [(38.57, 9.2), (38.57, 8.15), (43.25, 8.15)], 0.4, pcbnew.B_Cu)
    # IMU（底面）：+3V3 脚 1/5/8/12、GND 脚 6/7
    ix = 3.2   # IMU 相对原来草图的 x 偏移
    track(board, "+3V3", [(15.34 + ix, 19.35), (14.0 + ix, 19.38)], 0.25, pcbnew.B_Cu)
    track(board, "+3V3", [(16.1 + ix, 17.59), (15.9 + ix, 16.3)], 0.25, pcbnew.B_Cu)
    via(board, "+3V3", 15.9 + ix, 16.3, 0.6, 0.3)
    track(board, "+3V3", [(17.86 + ix, 17.85), (19.2 + ix, 17.82)], 0.25, pcbnew.B_Cu)
    track(board, "+3V3", [(17.1 + ix, 19.61), (17.1 + ix, 20.9)], 0.25, pcbnew.B_Cu)
    via(board, "+3V3", 17.1 + ix, 20.9, 0.6, 0.3)
    track(board, "GND", [(16.6 + ix, 17.59), (16.6 + ix, 16.9), (17.4 + ix, 16.3)], 0.25, pcbnew.B_Cu)
    track(board, "GND", [(17.1 + ix, 17.59), (17.1 + ix, 16.9), (17.4 + ix, 16.3)], 0.25, pcbnew.B_Cu)
    via(board, "GND", 17.4 + ix, 16.3, 0.6, 0.3)
    # IMU 两颗去耦电容的 +3V3 端各打一个过孔（自动打孔找不到位置）
    track(board, "+3V3", [(22.4, 17.83), (22.4, 16.5)], 0.3, pcbnew.B_Cu)
    via(board, "+3V3", 22.4, 16.5, 0.6, 0.3)
    track(board, "+3V3", [(17.2, 19.38), (17.2, 20.5)], 0.3, pcbnew.B_Cu)
    via(board, "+3V3", 17.2, 20.5, 0.6, 0.3)

    # USB-C（底面）两排引脚的 D- 被 D+ 隔开，用两个小过孔在顶层跨接
    track(board, "USB_DN", [(58.42, 14.25), (57.3, 14.25)], 0.2, pcbnew.B_Cu)
    track(board, "USB_DN", [(58.42, 15.25), (57.3, 15.25)], 0.2, pcbnew.B_Cu)
    via(board, "USB_DN", 57.3, 14.25, 0.45, 0.2)
    via(board, "USB_DN", 57.3, 15.25, 0.45, 0.2)
    track(board, "USB_DN", [(57.3, 14.25), (57.3, 15.25)], 0.2, pcbnew.F_Cu)
    track(board, "USB_DP", [(58.42, 14.75), (56.3, 14.75), (56.3, 15.75), (58.42, 15.75)], 0.2,
          pcbnew.B_Cu)
    # 接到 ESD 芯片 U1（3/4=D+，1/6=D-）
    track(board, "USB_DP", [(56.3, 14.75), (56.15, 14.2)], 0.2, pcbnew.B_Cu)
    track(board, "USB_DN", [(57.3, 15.25), (54.25, 15.0)], 0.2, pcbnew.F_Cu)
    via(board, "USB_DN", 54.25, 15.0, 0.45, 0.2)
    track(board, "USB_DN", [(54.25, 13.85), (54.25, 16.15)], 0.2, pcbnew.B_Cu)
    # VBUS：两个 VBUS 脚绕 U1 一圈连起来，接 U1、C3、D2
    track(board, "VBUS", [(58.42, 12.6), (51.9, 12.6), (51.9, 12.35)], 0.3, pcbnew.B_Cu)
    track(board, "VBUS", [(53.0, 12.6), (53.0, 17.4), (58.42, 17.4)], 0.3, pcbnew.B_Cu)
    track(board, "VBUS", [(55.2, 17.4), (55.2, 16.15)], 0.3, pcbnew.B_Cu)


# 内层 In2 的电源分区：ESP32 一端和 PCA9685 中间带是 3.3V，两排舵机和后半块是舵机 5V
PLANE_3V3 = [(0.3, 0.3), (25.6, 0.3), (25.6, 8.4), (38.6, 8.4), (38.6, 20.6), (25.6, 20.6),
             (25.6, H - 0.3), (0.3, H - 0.3)]
PLANE_5V = [(26.2, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (26.2, H - 0.3), (26.2, 21.2),
            (39.2, 21.2), (39.2, 7.8), (26.2, 7.8)]
PLANE_REGION = {  # 过孔必须落在对应平面里（留余量）
    "GND": [(0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (0.3, H - 0.3)],
    "+3V3": PLANE_3V3,
    "+5V_SERVO": PLANE_5V,
}
ANTENNA = (0.0, 0.0, 7.2, H)   # ESP32 天线下方禁布区


def _inside(poly, x, y, margin):
    """点在多边形内且离边界至少 margin（边界只有水平/竖直线）。"""
    n, ins = len(poly), False
    for i in range(n):
        (x1, y1), (x2, y2) = poly[i], poly[(i + 1) % n]
        if (y1 > y) != (y2 > y) and x < x1 + (y - y1) * (x2 - x1) / (y2 - y1):
            ins = not ins
        if x1 == x2 and min(y1, y2) - margin <= y <= max(y1, y2) + margin and abs(x - x1) < margin:
            return False
        if y1 == y2 and min(x1, x2) - margin <= x <= max(x1, x2) + margin and abs(y - y1) < margin:
            return False
    return ins
KEEPOUTS = [ANTENNA]
VIA_D, VIA_CLR = 0.6, 0.27  # 0.27 > 大电流网络的 0.25 间距


def _boxes(board):
    """所有焊盘/走线/过孔的外接框，用来做简单的碰撞检查。"""
    items = []
    for fp in board.GetFootprints():
        for pad in fp.Pads():
            bb = pad.GetBoundingBox()
            items.append((pad.GetNetname(), pcbnew.ToMM(bb.GetLeft()) - OX, pcbnew.ToMM(bb.GetTop()) - OY,
                          pcbnew.ToMM(bb.GetRight()) - OX, pcbnew.ToMM(bb.GetBottom()) - OY, pad))
    for t in board.GetTracks():
        bb = t.GetBoundingBox()
        if isinstance(t, pcbnew.PCB_VIA):
            items.append(("VIA", pcbnew.ToMM(bb.GetLeft()) - OX, pcbnew.ToMM(bb.GetTop()) - OY,
                          pcbnew.ToMM(bb.GetRight()) - OX, pcbnew.ToMM(bb.GetBottom()) - OY, t))
            continue
        items.append((t.GetNetname(), pcbnew.ToMM(bb.GetLeft()) - OX, pcbnew.ToMM(bb.GetTop()) - OY,
                      pcbnew.ToMM(bb.GetRight()) - OX, pcbnew.ToMM(bb.GetBottom()) - OY, t))
    for z in board.Zones():
        if not z.GetIsRuleArea() and z.GetLayer() == pcbnew.F_Cu:
            bb = z.GetBoundingBox()
            items.append((z.GetNetname(), pcbnew.ToMM(bb.GetLeft()) - OX, pcbnew.ToMM(bb.GetTop()) - OY,
                          pcbnew.ToMM(bb.GetRight()) - OX, pcbnew.ToMM(bb.GetBottom()) - OY, z))
    return items


def _hits(items, net, x1, y1, x2, y2, clr, own=None):
    for n, a, b, c, d, obj in items:
        if obj is own:
            continue
        if n == net:
            # 过孔不能压在任何贴片焊盘上（包括同网络的），否则回流焊时焊锡会流进孔里
            if own == "via" and isinstance(obj, pcbnew.PAD) and obj.GetAttribute() == pcbnew.PAD_ATTRIB_SMD:
                if x1 - 0.15 < c and x2 + 0.15 > a and y1 - 0.15 < d and y2 + 0.15 > b:
                    return True
            continue
        if n == "VIA" and own == "via":
            clr = max(clr, 0.3)  # 孔到孔
        elif n == "VIA":
            continue  # 同网络走线可以接到过孔上；异网络由 GetNetname 判断，这里简化为只检查孔距
        if x1 - clr < c and x2 + clr > a and y1 - clr < d and y2 + clr > b:
            return True
    return False


def fanout(board):
    """给电源/地网络的每个贴片焊盘打一个就近过孔连到内层平面，自动布线只需处理信号线。"""
    items = _boxes(board)
    r = VIA_D / 2
    done = 0
    shared = {}
    for fp in board.GetFootprints():
        c = fp.GetPosition()
        cx, cy = pcbnew.ToMM(c.x) - OX, pcbnew.ToMM(c.y) - OY
        for pad in fp.Pads():
            net = pad.GetNetname()
            if net not in PLANE_REGION or pad.GetAttribute() != pcbnew.PAD_ATTRIB_SMD:
                continue
            pp = pad.GetPosition()
            px, py = pcbnew.ToMM(pp.x) - OX, pcbnew.ToMM(pp.y) - OY
            # 已经被预布的铜连接的焊盘跳过
            if any(isinstance(o, pcbnew.PCB_TRACK) and n == net and a - 0.05 <= px <= c2 + 0.05
                   and b - 0.05 <= py <= d + 0.05 for n, a, b, c2, d, o in items):
                continue
            bb = pad.GetBoundingBox()
            hw = pcbnew.ToMM(bb.GetWidth()) / 2
            hh = pcbnew.ToMM(bb.GetHeight()) / 2
            layer = pcbnew.B_Cu if fp.GetLayer() == pcbnew.B_Cu else pcbnew.F_Cu
            # 同一个器件上相邻的同网络焊盘（比如 PCA9685 连着的几个 GND 脚）直接连到已打过孔的那个焊盘
            near = [q for q in shared.get((fp.GetReference(), net), [])
                    if abs(q[0] - px) + abs(q[1] - py) < 1.4]
            if near:
                qx, qy = near[0]
                track(board, net, [(px, py), (qx, qy)], min(hw, hh) * 2 * 0.9, layer)
                shared[(fp.GetReference(), net)].append((px, py))
                continue
            ox, oy = px - cx, py - cy
            dirs = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)]
            dirs.sort(key=lambda d: -(d[0] * ox + d[1] * oy))  # 优先朝器件外侧
            region = PLANE_REGION[net]
            placed = False
            for dist in [0.2, 0.4, 0.6, 0.9, 1.2, 1.6, 2.0, 2.5]:
                for dx, dy in dirs:
                    vx = px + dx * (hw + r + dist)
                    vy = py + dy * (hh + r + dist)
                    if not _inside(region, vx, vy, r + 0.5):
                        continue
                    if any(k[0] - r < vx < k[2] + r and k[1] - r < vy < k[3] + r for k in KEEPOUTS):
                        continue
                    if _hits(items, net, vx - r, vy - r, vx + r, vy + r, VIA_CLR, own="via"):
                        continue
                    # 焊盘到过孔的短线也不能碰到别的网络
                    tw = 0.3
                    x1, x2 = sorted((px, vx)); y1, y2 = sorted((py, vy))
                    if _hits(items, net, x1 - tw / 2, y1 - tw / 2, x2 + tw / 2, y2 + tw / 2, VIA_CLR, own=pad):
                        continue
                    via(board, net, vx, vy, VIA_D, 0.3)
                    track(board, net, [(px, py), (vx, vy)], tw, layer)
                    shared.setdefault((fp.GetReference(), net), []).append((px, py))
                    items.append(("VIA", vx - r, vy - r, vx + r, vy + r, None))
                    items.append((net, x1 - tw / 2, y1 - tw / 2, x2 + tw / 2, y2 + tw / 2, None))
                    placed = True
                    done += 1
                    break
                if placed:
                    break
            if not placed:
                print(f"  fanout: {fp.GetReference()}.{pad.GetNumber()} ({net}) 没找到过孔位置，交给自动布线")
    print(f"fanout: {done} 个过孔")


def stitch_gnd(board, pitch=1.0):
    """布线完成、外层 GND 铺铜填充后，在上下两层 GND 都有铜的地方打过孔，把碎块连到内层地平面。"""
    zones = [z for z in board.Zones() if z.GetNetname() == "GND" and not z.GetIsRuleArea()
             and z.GetLayer() in (pcbnew.F_Cu, pcbnew.B_Cu)]
    r = VIA_D / 2 + 0.3   # 过孔半径 + 留给填充的余量
    ring = [(0, 0)] + [(r * math.cos(a * math.pi / 4), r * math.sin(a * math.pi / 4)) for a in range(8)]

    def filled(layer, x, y):
        return all(any(z.GetLayer() == layer and z.HitTestFilledArea(layer, P(x + dx, y + dy), 0)
                       for z in zones) for dx, dy in ring)

    items = _boxes(board)
    n = 0
    y = 0.8
    while y < H - 0.5:
        x = 0.8
        while x < W - 0.5:
            rr = VIA_D / 2
            near_via = any(n == "VIA" and x - rr - 0.4 < c and x + rr + 0.4 > a and
                           y - rr - 0.4 < d and y + rr + 0.4 > b for n, a, b, c, d, _ in items)
            if (not near_via and not (ANTENNA[0] - 0.5 < x < ANTENNA[2] + 0.5)
                    and filled(pcbnew.B_Cu, x, y)
                    and (filled(pcbnew.F_Cu, x, y)
                         or not _hits(items, "GND", x - rr, y - rr, x + rr, y + rr, 0.35, own="via"))):
                via(board, "GND", x, y, VIA_D, 0.3)
                items.append(("VIA", x - rr, y - rr, x + rr, y + rr, None))
                n += 1
            x += pitch
        y += pitch
    print(f"stitch: {n} 个地过孔")


def add_outer_gnd(board):
    outline = rect(0.3, 0.3, W - 0.3, H - 0.3)  # 实际铺铜会被板框和天线禁布区裁掉
    add_zone(board, "GND", pcbnew.F_Cu, outline, 0, "GND top")
    add_zone(board, "GND", pcbnew.B_Cu, outline, 0, "GND bottom")


def build():
    board = pcbnew.BOARD()
    board.SetCopperLayerCount(4)
    # 内层只做电源平面，不允许布线器在上面走线
    board.SetLayerType(pcbnew.In1_Cu, pcbnew.LT_POWER)
    board.SetLayerType(pcbnew.In2_Cu, pcbnew.LT_POWER)
    ds = board.GetDesignSettings()
    ds.SetBoardThickness(MM(1.6))
    ds.SetAuxOrigin(P(0, H))  # 坐标原点放在板子左下角，贴片坐标全为正数

    # 网络
    for net in sorted(design.nets()):
        board.Add(pcbnew.NETINFO_ITEM(board, net))

    # 板框：65x29 矩形，四角 1mm 倒角（与原版 V3.1 一致）
    c = 1.0
    pts = [(c, 0), (W - c, 0), (W, c), (W, H - c), (W - c, H), (c, H), (0, H - c), (0, c)]
    for (x1, y1), (x2, y2) in zip(pts, pts[1:] + pts[:1]):
        sh = pcbnew.PCB_SHAPE(board)
        sh.SetShape(pcbnew.SHAPE_T_SEGMENT)
        sh.SetStart(P(x1, y1)); sh.SetEnd(P(x2, y2))
        sh.SetLayer(pcbnew.Edge_Cuts); sh.SetWidth(MM(0.1))
        board.Add(sh)

    # 元件
    for p in design.PARTS:
        fp = load_fp(p["footprint"])
        board.Add(fp)
        fp.SetReference(p["ref"])
        fp.SetValue(p["value"])
        fp.SetPath(pcbnew.KIID_PATH("/" + uid("sym", p["ref"])))
        if p["lcsc"]:
            fp.SetField("LCSC", p["lcsc"])
            fp.GetField("LCSC").SetVisible(False)
        if p["note"]:
            fp.SetField("Note", p["note"])
            fp.GetField("Note").SetVisible(False)
        if not p["smt"]:
            fp.SetAttributes(fp.GetAttributes() | pcbnew.FP_EXCLUDE_FROM_POS_FILES)
        x, y, rot, *side = PLACE[p["ref"]]
        fp.SetPosition(P(x, y))
        if side == ["B"]:
            fp.Flip(fp.GetPosition(), pcbnew.FLIP_DIRECTION_TOP_BOTTOM)
        fp.SetOrientationDegrees(rot)
        for pad in fp.Pads():
            net = p["pins"].get(pad.GetNumber())
            if net:
                pad.SetNet(board.FindNet(net))
        ref = fp.Reference()
        ref.SetTextSize(pcbnew.VECTOR2I(MM(0.8), MM(0.8)))
        ref.SetTextThickness(MM(0.12))
        fp.Value().SetVisible(False)
        if p["ref"].startswith("H"):
            ref.SetVisible(False)

    # 天线禁布区：ESP32 天线下方所有铜层都不能有铜
    add_keepout(board, rect(*ANTENNA), "ESP32 antenna keepout")

    # 电源平面
    outline = rect(0.3, 0.3, W - 0.3, H - 0.3)
    add_zone(board, "GND", pcbnew.In1_Cu, outline, 0, "GND plane")
    add_zone(board, "+3V3", pcbnew.In2_Cu, PLANE_3V3, 1, "3V3 plane")
    add_zone(board, "+5V_SERVO", pcbnew.In2_Cu, PLANE_5V, 1, "5V servo plane")
    # 顶层/底层的 GND 铺铜在自动布线之后由 route.py 添加（避免干扰布线器）

    power_copper(board)
    if not os.environ.get("NO_FANOUT"):
        fanout(board)

    # 丝印
    silk_text(board, "SESAME AI rev B", 33.0, 19.6, 0.8, bold=True)
    for i, lab in enumerate(design.OLED_LABELS):
        silk_text(board, lab, 9.0 + i * 2.54, 3.3, 0.8)
    silk_text(board, "CAM", 59.3, 4.9, 0.8)
    silk_text(board, "+  -", 59.3, 1.2, 0.8)
    silk_text(board, "BAT+", 57.3, 18.6, 0.8)
    silk_text(board, "SW", 63.6, 19.0, 0.8)
    # 舵机名字写在底面丝印（顶面排针之间没有地方），README 里也有对照表
    for i, (ch, name) in enumerate(design.SERVOS):
        x = 27.5 + (i % 5) * 2.54
        silk_text(board, name, x, 9.6 if i < 5 else 19.4, 0.8, angle=90, layer=pcbnew.B_SilkS)
    silk_text(board, "A", 26.3, 0.9, 0.8, bold=True)
    silk_text(board, "B", 26.3, 28.1, 0.8, bold=True)

    return board


if __name__ == "__main__":
    b = build()
    out = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
    pcbnew.SaveBoard(out, b)
    print("wrote", out)
