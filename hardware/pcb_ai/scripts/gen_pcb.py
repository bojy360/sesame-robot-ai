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

W, H = 84.0, 54.0          # 板子尺寸 mm
OX, OY = 100.0, 100.0      # 板子左上角在 KiCad 画布上的位置
MM = pcbnew.FromMM


def P(x, y):
    return pcbnew.VECTOR2I(MM(OX + x), MM(OY + y))


# ---------------------------------------------------------------------------
# 摆放表：ref -> (x, y, 角度)。坐标以板子左上角为原点，单位 mm，y 向下。
# ---------------------------------------------------------------------------
PLACE = {
    # USB 与 3.3V 电源（左上）
    "J3": (12.0, 4.0, 180), "U1": (12.0, 11.0, 0), "R4": (7.0, 9.5, 90), "R5": (17.0, 9.5, 90),
    "C3": (7.0, 13.5, 0), "D2": (18.0, 13.5, 0), "D1": (18.0, 16.5, 0),
    "U3": (10.0, 20.0, 0), "C13": (6.5, 19.5, 90), "C14": (6.5, 23.0, 90),
    "C16": (10.0, 17.0, 0), "C15": (10.0, 23.0, 0), "L2": (14.5, 20.5, 0),
    "R10": (14.5, 24.5, 0), "R11": (14.5, 26.5, 0),
    "C17": (20.5, 20.0, 90), "C18": (20.5, 23.5, 90), "C19": (23.0, 20.0, 90),
    "D3": (4.0, 27.5, 0), "R12": (7.0, 27.5, 0), "TP3": (23.0, 24.5, 0),

    # ESP32（上方居中，天线朝上贴板边）
    "U4": (38.0, 16.39, 0), "C20": (25.5, 9.5, 90), "C21": (25.5, 13.0, 90),
    "R13": (25.5, 16.5, 90), "C22": (25.5, 19.5, 90),
    "SW1": (23.0, 31.0, 0), "SW2": (44.0, 31.0, 0), "R14": (51.0, 26.5, 0),
    "D4": (51.0, 22.0, 0), "R15": (51.0, 24.0, 0),
    "R2": (31.0, 29.0, 90), "R3": (33.0, 29.0, 90), "C2": (35.0, 29.0, 90),
    "J4": (27.0, 37.0, 90),

    # 电池输入与 5V 舵机电源（右上）。这一块是手工摆的，配合下面的铜皮区域走大电流。
    "J2": (55.0, 3.5, 0), "J1": (66.0, 3.5, 0), "Q1": (63.5, 9.5, 0), "R1": (67.5, 9.0, 90),
    "C1": (73.0, 12.5, 0), "TP1": (78.5, 8.0, 0),
    "U2": (58.5, 18.0, 0), "C6": (59.1, 15.2, 180), "C4": (59.1, 13.2, 180), "C5": (59.1, 11.2, 180),
    "R6": (55.5, 12.0, 90), "R7": (55.5, 15.0, 90), "C7": (61.6, 19.4, 0),
    "R8": (54.5, 19.5, 90), "R9": (54.5, 22.5, 90),
    "L1": (67.0, 20.0, 0), "C8": (74.5, 17.5, 0), "C9": (74.5, 20.0, 0), "C10": (74.5, 22.5, 0),
    "TP2": (78.5, 13.0, 0), "C11": (62.0, 28.0, 0), "C12": (62.5, 43.2, 0),

    # PCA9685 与舵机排针（右侧）
    "U5": (55.0, 36.5, 0), "C23": (49.0, 37.0, 90), "C24": (49.0, 40.5, 90),
    "R16": (49.0, 31.0, 0), "R17": (49.0, 33.0, 0),

    # IMU（板中间）
    "U6": (40.0, 37.0, 0), "C25": (37.0, 37.0, 90), "C26": (40.0, 40.0, 0),
    "TP4": (34.0, 42.0, 0),

    # 摄像头、OLED 排针（下边）
    "J5": (6.5, 50.5, 90), "J6": (53.5, 50.5, 90),

    # 安装孔
    "H1": (3.0, 3.0, 0), "H2": (81.0, 3.0, 0), "H3": (3.0, 44.0, 0), "H4": (81.0, 51.0, 0),
}
# 10 个舵机排针竖排在右边，信号脚朝左；电阻放在左边一列
for i, (ch, name) in enumerate(design.SERVOS):
    y = 25.0 + i * 2.54
    PLACE[f"J{10 + i}"] = (72.0, y, 90)
    PLACE[f"R{20 + i}"] = (68.5, y, 0)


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
    """大电流路径：用铜皮（zone）直接连接焊盘，比自动布线的细线可靠。"""
    def solid(z):
        z.SetPadConnection(pcbnew.ZONE_CONNECTION_FULL)
        z.SetLocalClearance(MM(0.25))

    # 开关 -> 防反接 MOS 漏极
    solid(add_zone(board, "VBAT_SW", pcbnew.F_Cu,
                   [(58.4, 2.2), (60.9, 2.2), (60.9, 4.8), (66.2, 4.8), (66.2, 7.9), (58.4, 7.9)], 2))
    # MOS 源极 -> 输入电容 -> TPS56637 VIN，以及 100uF 电解
    solid(add_zone(board, "VBAT", pcbnew.F_Cu,
                   [(59.2, 10.1), (64.75, 10.1), (64.75, 12.6), (72.3, 12.6), (72.3, 14.6),
                    (60.8, 14.6), (60.8, 18.5), (59.2, 18.5)], 2))
    # SW 节点 -> 电感
    solid(add_zone(board, "SW5", pcbnew.F_Cu,
                   [(58.5, 19.6), (59.05, 19.6), (59.05, 20.1), (60.9, 20.1), (60.9, 18.3),
                    (65.3, 18.3), (65.3, 22.4), (58.5, 22.4)], 2))
    # 电感 -> 输出电容 -> 5V 平面
    solid(add_zone(board, "+5V_SERVO", pcbnew.F_Cu,
                   rect(68.7, 16.9, 74.2, 23.3), 2))
    for x in (69.3, 71.0):
        for y in (17.4, 22.8):
            via(board, "+5V_SERVO", x, y)
    for y in (17.5, 20.0, 22.5):
        via(board, "+5V_SERVO", 72.2, y)
    # 输入电容与功率地：电容 GND 端连成一条，打过孔到 GND 平面
    track(board, "GND", [(58.15, 11.2), (58.15, 13.2), (58.32, 15.2), (58.33, 16.4)], 0.6)
    for y in (12.2, 14.2):
        via(board, "GND", 57.1, y)
    track(board, "GND", [(58.15, 12.2), (57.1, 12.2)], 0.6)
    track(board, "GND", [(58.2, 14.2), (57.1, 14.2)], 0.6)
    # 自举电容
    track(board, "BST5", [(59.41, 19.4), (60.82, 19.4)], 0.25)
    # 输出电容的地
    for y in (17.5, 20.0, 22.5):
        via(board, "GND", 76.6, y)
        track(board, "GND", [(75.45, y), (76.6, y)], 0.6)
    # USB-C 两排引脚的 D- 被 D+ 隔开，用两个小过孔在底层跨接（自动布线常常漏掉这一根）
    track(board, "USB_DN", [(11.75, 6.38), (11.75, 7.4)], 0.2)
    track(board, "USB_DN", [(12.75, 6.38), (12.75, 7.4)], 0.2)
    via(board, "USB_DN", 11.75, 7.4, 0.45, 0.2)
    via(board, "USB_DN", 12.75, 7.4, 0.45, 0.2)
    track(board, "USB_DN", [(11.75, 7.4), (12.75, 7.4)], 0.2, pcbnew.B_Cu)
    track(board, "USB_DP", [(11.25, 6.38), (11.25, 8.4), (12.25, 8.4), (12.25, 6.38)], 0.2)
    # 接到 ESD 芯片 U1 的接口侧引脚（6=D-，4=D+）
    track(board, "USB_DN", [(11.75, 7.4), (10.6, 8.55)], 0.2, pcbnew.B_Cu)
    via(board, "USB_DN", 10.6, 8.55, 0.45, 0.2)
    track(board, "USB_DN", [(10.6, 8.55), (11.05, 9.0), (11.05, 9.85)], 0.2)
    track(board, "USB_DP", [(12.25, 8.4), (12.95, 9.1), (12.95, 9.85)], 0.2)
    # VBUS：两个 VBUS 脚从 U1 两排引脚中间穿过连起来，并接 U1 的 VBUS 脚
    track(board, "VBUS", [(9.6, 6.38), (9.6, 11.0), (14.4, 11.0), (14.4, 6.38)], 0.3)
    track(board, "VBUS", [(12.0, 11.0), (12.0, 9.85)], 0.3)
    # 电池正极 -> 开关（底层绕过开关另一脚）
    track(board, "VBAT_IN", [(55.0, 3.5), (55.0, 1.2), (66.0, 1.2), (66.0, 3.5)], 1.5, pcbnew.B_Cu)



# 内层 In2 的电源分区：左边和底边是 3.3V，右上电源区和舵机区是 5V
PLANE_3V3 = [(0.3, 0.3), (50.0, 0.3), (50.0, 25.4), (56.5, 25.4), (56.5, 48.0), (70.4, 48.0),
             (70.4, H - 0.3), (0.3, H - 0.3)]
PLANE_5V = [(50.8, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (71.2, H - 0.3), (71.2, 47.2),
            (57.3, 47.2), (57.3, 24.6), (50.8, 24.6)]
PLANE_REGION = {  # 过孔必须落在对应平面里（留 0.5mm 余量）
    "GND": [(0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (0.3, H - 0.3)],
    "+3V3": PLANE_3V3,
    "+5V_SERVO": PLANE_5V,
}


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
KEEPOUTS = [(27.0, 0.0, 49.0, 7.2)]
VIA_D, VIA_CLR = 0.6, 0.2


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
                    track(board, net, [(px, py), (vx, vy)], tw)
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


def add_outer_gnd(board):
    outline = rect(0.3, 0.3, W - 0.3, H - 0.3)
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

    # 板框（圆角矩形）
    r = 2.0
    corners = [(r, 0, W - r, 0), (W, r, W, H - r), (W - r, H, r, H), (0, H - r, 0, r)]
    for x1, y1, x2, y2 in corners:
        s = pcbnew.PCB_SHAPE(board)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(P(x1, y1)); s.SetEnd(P(x2, y2))
        s.SetLayer(pcbnew.Edge_Cuts); s.SetWidth(MM(0.1))
        board.Add(s)
    for cx, cy, sx, sy in [(r, r, 0, r), (W - r, r, W - r, 0), (W - r, H - r, W, H - r), (r, H - r, r, H)]:
        a = pcbnew.PCB_SHAPE(board)
        a.SetShape(pcbnew.SHAPE_T_ARC)
        a.SetCenter(P(cx, cy)); a.SetStart(P(sx, sy)); a.SetArcAngleAndEnd(pcbnew.EDA_ANGLE(90, pcbnew.DEGREES_T))
        a.SetLayer(pcbnew.Edge_Cuts); a.SetWidth(MM(0.1))
        board.Add(a)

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
        x, y, rot = PLACE[p["ref"]]
        fp.SetPosition(P(x, y))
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
    add_keepout(board, rect(27.0, 0.0, 49.0, 7.2), "ESP32 antenna keepout")

    # 电源平面
    outline = rect(0.3, 0.3, W - 0.3, H - 0.3)
    add_zone(board, "GND", pcbnew.In1_Cu, outline, 0, "GND plane")
    add_zone(board, "+3V3", pcbnew.In2_Cu, PLANE_3V3, 1, "3V3 plane")
    add_zone(board, "+5V_SERVO", pcbnew.In2_Cu, PLANE_5V, 1, "5V servo plane")
    # 顶层/底层的 GND 铺铜在自动布线之后由 route.py 添加（避免干扰布线器）

    power_copper(board)
    fanout(board)

    # 丝印
    silk_text(board, "SESAME AI BOARD  rev A", 20.0, 44.5, 1.2, bold=True)
    silk_text(board, "2S 7.4V", 67.0, 8.0, 0.8)
    silk_text(board, "+", 64.4, 3.5, 1.2, bold=True)
    silk_text(board, "SW", 57.3, 6.2, 0.8)
    for i, lab in enumerate(design.CAM_LABELS):
        silk_text(board, lab, 6.5 + i * 2.54, 47.6, 0.8, angle=90)
    for i, lab in enumerate(design.OLED_LABELS):
        silk_text(board, lab, 53.5 + i * 2.54, 47.6, 0.8, angle=90)
    silk_text(board, "CAMERA", 27.5, 52.6, 0.8)
    silk_text(board, "OLED", 61.0, 52.6, 0.8)
    for i, (ch, name) in enumerate(design.SERVOS):
        silk_text(board, f"{name}", 80.0, 25.0 + i * 2.54, 0.8)
    silk_text(board, "S + -", 74.5, 23.3, 0.8)
    silk_text(board, "UART G T R", 27.0 + 2.54, 39.4, 0.8)

    return board


if __name__ == "__main__":
    b = build()
    out = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
    pcbnew.SaveBoard(out, b)
    print("wrote", out)
