"""生成电源板 PCB（元件摆放、网络、丝印、禁布区、内层 GND）。用 KiCad 自带 Python 运行，之后由 route.py 布线。

板子 65x29mm，4 层（两层内层整层 GND）。贴片全部在正面，SuperMini 倒装在背面。外形和三个安装孔与原主板一致。
坐标以板子左上角为原点，y 向下，单位 mm。
"""
import os

import pcbnew

import design
from kicad_common import first, parse, symbol_text, uid

HERE = os.path.dirname(os.path.abspath(__file__))
KICAD_DIR = os.path.join(HERE, "..", "kicad")
LOCAL_FP = os.path.join(KICAD_DIR, "lib", "sesame_power.pretty")
STOCK_FP = "/Applications/KiCad/KiCad.app/Contents/SharedSupport/footprints"
PROJECT = "sesame-power-board"
W, H = 65.0, 29.0
OX, OY = 100.0, 100.0
MM = pcbnew.FromMM
TO = pcbnew.ToMM

# SuperMini 陶瓷天线上方，两面都不铺铜、不走线
ANTENNA = (40.6, 8.6, 46.2, 18.2)

# (文字, x, y, 字号[, 角度])，线孔旁边印名字
SILK = [
    ("GND", 42.8, 0.7, 0.55), ("3V3", 45.1, 0.7, 0.55), ("DC", 47.4, 0.7, 0.55), ("SCL", 50.0, 0.7, 0.55),
    ("RES", 52.0, 0.7, 0.55), ("SCK", 54.3, 0.7, 0.55), ("MOSI", 56.6, 0.7, 0.55), ("SDA", 42.8, 3.65, 0.5), ("3V3", 46.9, 5.0, 0.5),
    
    ("GND", 46.3, 28.4, 0.55), ("BLK", 48.9, 28.4, 0.55),
    ("SW", 33.6, 14.6, 0.6), ("V+", 25.0, 24.9, 0.8), ("V-", 31.0, 24.9, 0.8), ("CAM+", 4.6, 9.4, 0.5),
    ("CAM-", 4.6, 12.0, 0.5), ("BAT+", 33.6, 8.0, 0.5, 90),
    ("SESAME POWER B", 37.0, 27.0, 0.6),
]
SILK_BACK = [("SuperMini: USB ->", 52.0, 14.77, 1.0)]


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


# 布线前先固定的走线：(网络, 线宽, 层, 路径)。逻辑 5V 要横穿全板，沿上沿走背面
FIXED = [
    ("+5V_LOGIC", 0.5, pcbnew.B_Cu, [(2.4, 9.4), (3.85, 8.2), (3.85, 5.0), (5.2, 3.4), (5.2, 0.75), (59.6, 0.75), (60.0, 1.05)]),
    ("+5V_LOGIC", 0.4, pcbnew.F_Cu, [(60.0, 1.05), (58.6, 1.35)]),
    # 引到 R25（开关状态检测）：从上沿穿过线孔和排针之间
    ("+5V_LOGIC", 0.3, pcbnew.B_Cu, [(48.7, 0.75), (48.7, 3.6), (48.85, 3.8), (48.85, 8.2), (48.4, 8.6)]),
    ("+5V_LOGIC", 0.3, pcbnew.F_Cu, [(48.4, 8.6), (47.0, 9.2)]),
    # 逻辑 5V 从 L2 到上沿总线和 R15、R17
    ("+5V_LOGIC", 0.5, pcbnew.B_Cu, [(3.85, 8.2), (3.85, 24.4), (5.4, 25.6), (11.6, 25.6)]),
    ("+5V_LOGIC", 0.5, pcbnew.F_Cu, [(3.85, 19.9), (3.4, 21.0)]),
    ("+5V_LOGIC", 0.5, pcbnew.F_Cu, [(2.6, 19.1), (3.85, 19.9), (5.4, 19.1)]),
    ("+5V_LOGIC", 0.3, pcbnew.F_Cu, [(11.6, 25.6), (12.775, 23.6)]),
    ("+5V_LOGIC", 0.3, pcbnew.F_Cu, [(3.85, 13.6), (4.775, 14.7)]),
    # FB 上臂取样：从 L1 输出经背面绕回 R10
    ("+5V_BUCK", 0.3, pcbnew.B_Cu, [(16.1, 16.2), (15.6, 16.6), (4.7, 16.6), (4.7, 7.0)]),
    ("+5V_BUCK", 0.3, pcbnew.F_Cu, [(4.7, 7.0), (5.775, 7.0)]),
    # 充电输出到电池端、电量采样：沿天线禁布区下方走背面
    ("VBAT", 0.5, pcbnew.B_Cu, [(52.4, 12.6), (52.4, 18.8), (34.0, 18.8), (34.0, 13.9)]),
    ("VBAT", 0.5, pcbnew.F_Cu, [(52.4, 12.6), (53.4, 11.75)]),
    ("VBAT", 0.5, pcbnew.F_Cu, [(34.0, 13.9), (35.375, 13.9)]),
    ("VBAT", 0.5, pcbnew.F_Cu, [(34.0, 13.9), (33.2, 13.0), (28.2, 13.0), (27.6, 11.6)]),
    ("VBAT_ADC", 0.2, pcbnew.B_Cu, [(41.6, 19.7), (56.7, 19.7), (57.72, 20.7), (57.72, 22.39)]),
    ("VBAT_ADC", 0.2, pcbnew.F_Cu, [(38.375, 13.9), (38.375, 14.6), (39.7, 15.2), (39.7, 19.7), (41.6, 19.7)]),
    ("BAT_SENSE_EN", 0.2, pcbnew.B_Cu, [(55.18, 22.39), (53.6, 24.0), (39.8, 24.0)]),
    ("BAT_SENSE_EN", 0.2, pcbnew.F_Cu, [(39.8, 24.0), (38.825, 24.0)]),
    # 屏幕 DC：正面穿过两排线孔之间
    ("GP13", 0.25, pcbnew.F_Cu, [(47.4, 2.2), (47.4, 3.6), (53.6, 3.6), (55.18, 5.2), (55.18, 7.15)]),
]
FIXED_VIAS = [("+5V_LOGIC", 48.4, 8.6), ("+5V_LOGIC", 60.0, 1.05), ("+5V_LOGIC", 3.85, 19.9), ("+5V_LOGIC", 11.6, 25.6),
              ("+5V_LOGIC", 3.85, 13.6), ("+5V_BUCK", 16.1, 16.2), ("+5V_BUCK", 4.7, 7.0), ("VBAT", 52.4, 12.6),
              ("VBAT", 34.0, 13.9), ("VBAT_ADC", 41.6, 19.7), ("BAT_SENSE_EN", 39.8, 24.0)]


def P(x, y):
    return pcbnew.VECTOR2I(MM(OX + x), MM(OY + y))


def load_fp(fpid):
    nick, name = fpid.split(":")
    lib = LOCAL_FP if nick == "sesame_power" else os.path.join(STOCK_FP, nick + ".pretty")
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
    t.SetTextThickness(MM(size * 0.16))
    t.SetTextAngleDegrees(angle)
    if layer == pcbnew.B_SilkS:
        t.SetMirrored(True)
    board.Add(t)


def build():
    board = pcbnew.BOARD()
    board.SetCopperLayerCount(4)
    board.SetLayerType(pcbnew.In1_Cu, pcbnew.LT_POWER)
    board.SetLayerType(pcbnew.In2_Cu, pcbnew.LT_POWER)
    board.GetDesignSettings().SetBoardThickness(MM(1.6))
    for net in sorted(design.nets()):
        board.Add(pcbnew.NETINFO_ITEM(board, net))
    # 空着的引脚用 KiCad 原理图给的网络名，否则一致性检查会报网络冲突
    for p in design.PARTS:
        for pin, net in p["pins"].items():
            if net is None:
                board.Add(pcbnew.NETINFO_ITEM(board, unconnected(p["ref"], pin)))
    c = 1.0
    pts = [(c, 0), (W - c, 0), (W, c), (W, H - c), (W - c, H), (c, H), (0, H - c), (0, c)]
    for (x1, y1), (x2, y2) in zip(pts, pts[1:] + pts[:1]):
        sh = pcbnew.PCB_SHAPE(board)
        sh.SetShape(pcbnew.SHAPE_T_SEGMENT)
        sh.SetStart(P(x1, y1)); sh.SetEnd(P(x2, y2))
        sh.SetLayer(pcbnew.Edge_Cuts); sh.SetWidth(MM(0.1))
        board.Add(sh)
    for p in design.PARTS:
        fp = load_fp(p["footprint"])
        board.Add(fp)
        ref = p["ref"]
        fp.SetReference(ref)
        fp.SetValue(p["value"])
        fp.SetExcludedFromBOM(False)
        fp.SetPath(pcbnew.KIID_PATH("/" + uid("sym", ref)))
        fp.SetPosition(P(p["x"], p["y"]))
        if p["side"] == "B":
            fp.Flip(fp.GetPosition(), pcbnew.FLIP_DIRECTION_TOP_BOTTOM)
        fp.SetOrientationDegrees(p["rot"])
        if p["note"]:
            fp.SetField("Note", p["note"])
            fp.GetField("Note").SetVisible(False)
        for pad in fp.Pads():
            num = pad.GetNumber()
            if num in p["pins"]:
                net = p["pins"][num]
                pad.SetNet(board.FindNet(net or unconnected(ref, num)))
        fp.Value().SetVisible(False)
        fp.Reference().SetVisible(False)
    z = pcbnew.ZONE(board)
    z.SetIsRuleArea(True)
    z.SetLayerSet(pcbnew.LSET.AllCuMask())
    z.SetDoNotAllowTracks(True); z.SetDoNotAllowVias(True); z.SetDoNotAllowZoneFills(True)
    z.SetDoNotAllowPads(False); z.SetDoNotAllowFootprints(False)
    ol = z.Outline(); ol.NewOutline()
    x1, y1, x2, y2 = ANTENNA
    for x, y in ((x1, y1), (x2, y1), (x2, y2), (x1, y2)):
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetZoneName("SuperMini antenna keepout")
    board.Add(z)
    # 两层内层整层 GND：回流和散热都靠它，布线器不会走这两层
    for layer in (pcbnew.In1_Cu, pcbnew.In2_Cu):
        gz = pcbnew.ZONE(board)
        gz.SetLayer(layer)
        gz.SetNet(board.FindNet("GND"))
        ol = gz.Outline(); ol.NewOutline()
        for x, y in ((0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (0.3, H - 0.3)):
            ol.Append(MM(OX + x), MM(OY + y))
        gz.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL)
        gz.SetThermalReliefGap(MM(0.3))
        gz.SetThermalReliefSpokeWidth(MM(0.8))
        gz.SetLocalClearance(MM(0.3))
        gz.SetMinThickness(MM(0.25))
        board.Add(gz)
    for net, width, layer, path in FIXED:
        for (x1, y1), (x2, y2) in zip(path, path[1:]):
            t = pcbnew.PCB_TRACK(board)
            t.SetStart(P(x1, y1)); t.SetEnd(P(x2, y2))
            t.SetWidth(MM(width)); t.SetLayer(layer)
            t.SetNet(board.FindNet(net)); t.SetLocked(True)
            board.Add(t)
    for net, x, y in FIXED_VIAS:
        v = pcbnew.PCB_VIA(board)
        v.SetPosition(P(x, y))
        v.SetWidth(MM(0.8)); v.SetDrill(MM(0.4))
        v.SetNet(board.FindNet(net)); v.SetLocked(True)
        board.Add(v)
    for text, x, y, size, *angle in SILK:
        silk(board, text, x, y, size, angle=angle[0] if angle else 0)
    for text, x, y, size in SILK_BACK:
        silk(board, text, x, y, size, pcbnew.B_SilkS)
    return board


if __name__ == "__main__":
    os.makedirs(KICAD_DIR, exist_ok=True)
    out = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
    b = build()
    pcbnew.SaveBoard(out, b)
    u = [f for f in b.GetFootprints() if f.GetReference() == "U1"][0]
    for pad in u.Pads():
        if pad.GetNumber() in ("1", "9", "10", "18"):
            c = pad.GetCenter()
            print("U1", pad.GetNumber(), round(TO(c.x) - OX, 2), round(TO(c.y) - OY, 2), pad.GetNetname())
    print("wrote", out)
