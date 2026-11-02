"""生成电源板 PCB（元件摆放、网络、丝印、禁布区）。用 KiCad 自带 Python 运行，之后由 route.py 布线。

板子 65x29mm，双层，外形和四个安装孔与原主板一致。顶面：SuperMini、充电模块、插件元件；底面：两块降压模块。
坐标以板子左上角为原点，y 向下，单位 mm。
"""
import os

import pcbnew

import design
from design import BOT, col
from kicad_common import uid

HERE = os.path.dirname(os.path.abspath(__file__))
KICAD_DIR = os.path.join(HERE, "..", "kicad")
LOCAL_FP = os.path.join(KICAD_DIR, "lib", "sesame_power.pretty")
STOCK_FP = "/Applications/KiCad/KiCad.app/Contents/SharedSupport/footprints"
PROJECT = "sesame-power-board"
W, H = 65.0, 29.0
OX, OY = 100.0, 100.0
MM = pcbnew.FromMM



def P(x, y):
    return pcbnew.VECTOR2I(MM(OX + x), MM(OY + y))


# (文字, x, y, 字号[, 角度])
SILK = [
    ("GND", col(1), 1.5, 0.7), ("3V3", col(2), 1.5, 0.7), ("13", col(3), 1.5, 0.7), ("12", col(4), 1.5, 0.7),
    ("11", col(5), 1.5, 0.7), ("10", col(6), 1.5, 0.7), ("9", col(7), 1.5, 0.7), ("8", col(8), 1.5, 0.7),
    ("7", col(9), 1.5, 0.7), ("3V3", col(10), 1.5, 0.7), ("GND", col(11), 1.5, 0.7), ("LO+", col(0), 1.5, 0.7),
    ("V+", 23.8, 24.9, 0.8), ("V-", 27.0, 25.6, 0.7), ("OUT+", 34.4, 25.0, 0.7), ("OUT-", 38.0, 25.0, 0.7),
    ("BAT", 56.2, 7.6, 0.8), ("+", 53.0, 3.0, 0.9),
    # 手焊时看丝印就知道焊哪颗
    ("100K", 6.9, 23.2, 0.6), ("33K", 12.5, 23.2, 0.6), ("100N", 18.0, 23.2, 0.6), ("47uF", 2.6, 23.4, 0.6),
    ("10K", 50.6, 4.3, 0.6), ("7A", 49.5, 5.6, 0.6), ("1000uF", 39.2, 9.7, 0.7, 90), ("220uF", 28.3, 18.6, 0.6, 90), ("CAM+", 36.9, 16.8, 0.6),
    ("USB <- SuperMini", 16.0, 13.4, 1.0),
]
# 这几个孔的上方被元件占了，名字印在背面
SILK_BACK = [("LI-", 7.0, 25.7), ("LI+", 9.6, 25.7), ("CAM-", 33.6, 25.7),
             ("CHG+", 42.0, 25.7), ("CHG-", 44.6, 25.7), ("SW", 51.3, 25.2), ("S+", 58.0, 19.6), ("S-", 60.6, 19.6)]


def load_fp(fpid):
    nick, name = fpid.split(":")
    lib = LOCAL_FP if nick == "sesame_power" else os.path.join(STOCK_FP, nick + ".pretty")
    fp = pcbnew.FootprintLoad(lib, name)
    if fp is None:
        raise RuntimeError("找不到封装 " + fpid)
    fp.SetFPID(pcbnew.LIB_ID(nick, name))
    return fp


# 自动布线之前先固定的走线：(网络, 线宽, 层, 路径)
FIXED = [
    # 舵机降压的输入走宽线，其余 VSW 分支（逻辑降压、电压检测）电流小，由布线器走细线
    ("VSW", 2.0, (pcbnew.F_Cu, pcbnew.B_Cu), [(53.0, BOT), (58.0, 21.0)]),
    # 舵机 5V：C1 -> 舵机模块 OUT+ -> V+ 焊盘
    ("+5V_SERVO", 2.0, (pcbnew.B_Cu,), [(30.9, 9.7), (28.9, 11.7), (28.9, 24.5)]),
    ("+5V_SERVO", 2.0, (pcbnew.B_Cu,), [(23.8, BOT), (26.7, 24.5), (33.2, 24.5), (34.6, 23.1), (34.6, 22.8)]),
    # 逻辑 5V：模块 OUT+ 同时接 D1、CAM+ 和 C3。沿上沿绕开 SuperMini 两排针
    ("+5V_LOGIC", 0.6, (pcbnew.B_Cu,), [(2.4, 16.16), (4.3, 14.26), (4.3, 5.3), (6.0, 3.6), (8.3, 1.3), (33.7, 1.3),
                                        (38.4, 6.0), (38.4, 16.6), (36.9, 18.1), (36.9, 18.6)]),
    ("+5V_LOGIC", 0.6, (pcbnew.B_Cu,), [(31.0, 18.6), (32.25, 20.9), (35.1, 20.9), (36.9, 18.6)]),
    # 舵机回流和电池回流都是大电流，不只靠被走线切开的铺铜
    ("GND", 1.6, (pcbnew.F_Cu,), [(27.9, BOT), (30.0, 25.3), (35.5, 25.3), (38.0, 22.8)]),
    ("GND", 1.6, (pcbnew.B_Cu,), [(58.5, 3.0), (60.6, 5.1), (60.6, 21.0)]),
    # VBAT 主路径：MOS 源极 -> 开关，中途给充电模块分一路细线
    ("VBAT", 1.0, (pcbnew.F_Cu,), [(41.53, 1.09), (41.53, 3.64)]),
    ("VBAT", 1.6, (pcbnew.F_Cu,), [(41.53, 2.36), (41.0, 2.4), (39.1, 4.3), (39.1, 17.2)]),
    ("VBAT", 2.0, (pcbnew.F_Cu,), [(39.1, 17.2), (43.7, 21.8), (43.7, 25.2), (47.4, 25.2), (49.6, BOT)]),
    ("VBAT", 0.6, (pcbnew.F_Cu,), [(43.7, 25.2), (42.0, 26.9), (42.0, BOT)]),
    # VSW 细线分支：逻辑模块和电压检测，从下沿绕到左边
    ("VSW", 0.6, (pcbnew.B_Cu,), [(53.0, BOT), (48.1, 22.5), (41.0, 22.5)]),
    ("VSW", 0.6, (pcbnew.F_Cu,), [(41.0, 22.5), (39.4, 20.9), (31.4, 20.9), (28.4, 23.9), (22.6, 23.9),
                                  (19.1, BOT), (9.6, BOT)]),
    ("GP7", 0.3, (pcbnew.F_Cu,), [(26.32, 21.44), (27.9, 19.86), (27.9, 6.6), (28.86, 5.6), (28.86, 3.6)]),
    ("VBAT_ADC", 0.3, (pcbnew.F_Cu,), [(11.08, 21.44), (11.2, 24.9), (12.4, 23.7), (15.6, 23.7), (16.8, 24.9)]),
]


def unconnected(ref, pin):
    return f"unconnected-({ref}-Pin_{pin}-Pad{pin})"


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
    board.SetCopperLayerCount(2)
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
    notes = {p["ref"]: p["note"] for p in design.PARTS}
    items = [(p["ref"], p["footprint"], p["value"], p["x"], p["y"], p["rot"], "F", p["pins"]) for p in design.PARTS]
    items += [(r, f, v, x, y, 0, s, {}) for r, f, v, x, y, s in design.MODULES]
    for ref, fpid, value, x, y, rot, side, pins in items:
        fp = load_fp(fpid)
        board.Add(fp)
        fp.SetReference(ref)
        fp.SetValue(value)
        fp.SetPath(pcbnew.KIID_PATH("/" + uid("sym", ref)))
        fp.SetPosition(P(x, y))
        if side == "B":
            fp.Flip(fp.GetPosition(), pcbnew.FLIP_DIRECTION_TOP_BOTTOM)
        fp.SetOrientationDegrees(rot)
        if notes.get(ref):
            fp.SetField("Note", notes[ref])
            fp.GetField("Note").SetVisible(False)
        for pad in fp.Pads():
            num = pad.GetNumber()
            if num in pins:
                pad.SetNet(board.FindNet(pins[num] or unconnected(ref, num)))
        fp.Value().SetVisible(False)
        fp.Reference().SetVisible(False)
    # SuperMini 陶瓷天线下方两面都不铺铜、不走线
    z = pcbnew.ZONE(board)
    z.SetIsRuleArea(True)
    z.SetLayerSet(pcbnew.LSET.AllCuMask())
    z.SetDoNotAllowTracks(True); z.SetDoNotAllowVias(True); z.SetDoNotAllowZoneFills(True)
    z.SetDoNotAllowPads(False); z.SetDoNotAllowFootprints(False)
    ol = z.Outline(); ol.NewOutline()
    for x, y in ((23.5, 7.8), (27.6, 7.8), (27.6, 19.8), (23.5, 19.8)):
        ol.Append(MM(OX + x), MM(OY + y))
    z.SetZoneName("SuperMini antenna keepout")
    board.Add(z)
    for net, width, layers, pts in FIXED:
        for layer in layers:
            for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
                tr = pcbnew.PCB_TRACK(board)
                tr.SetStart(P(x1, y1)); tr.SetEnd(P(x2, y2))
                tr.SetWidth(MM(width)); tr.SetLayer(layer)
                tr.SetNet(board.FindNet(net)); tr.SetLocked(True)
                board.Add(tr)
    v = pcbnew.PCB_VIA(board)
    v.SetPosition(P(41.0, 22.5))
    v.SetWidth(MM(0.8)); v.SetDrill(MM(0.4))
    v.SetNet(board.FindNet("VSW")); v.SetLocked(True)
    board.Add(v)
    for text, x, y, size, *angle in SILK:
        silk(board, text, x, y, size, angle=angle[0] if angle else 0)
    for text, x, y in SILK_BACK:
        silk(board, text, x, y, 0.7, pcbnew.B_SilkS)
    silk(board, "SESAME POWER", 17.0, 27.6, 0.8)
    silk(board, "SERVO Mini560", 46.5, 10.2, 1.0, pcbnew.B_SilkS)
    silk(board, "LOGIC MP1584", 15.0, 12.0, 1.0, pcbnew.B_SilkS)
    return board


if __name__ == "__main__":
    os.makedirs(KICAD_DIR, exist_ok=True)
    out = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
    pcbnew.SaveBoard(out, build())
    print("wrote", out)
