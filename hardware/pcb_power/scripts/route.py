"""导出 Specctra DSN -> Freerouting 自动布线 -> 导回 KiCad -> 两面铺 GND，正面铺大电流主干。用 KiCad 自带 Python 运行。"""
import json
import math
import os
import re
import shutil
import subprocess
import sys

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import setup_rules  # noqa: E402
from gen_board import ANTENNA as ANT, H, MM, OX, OY, W  # noqa: E402

KICAD_DIR = os.path.join(HERE, "..", "kicad")
PCB = os.path.join(KICAD_DIR, "sesame-power-board.kicad_pcb")
WORK = os.path.join(KICAD_DIR, "freerouting")
JAR = os.path.join(HERE, "..", "..", "pcb_ai", "scripts", "freerouting.jar")
CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"


def add_gnd(board):
    for layer in (pcbnew.F_Cu, pcbnew.B_Cu):
        z = pcbnew.ZONE(board)
        z.SetLayer(layer)
        z.SetNet(board.FindNet("GND"))
        ol = z.Outline(); ol.NewOutline()
        for x, y in ((0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (0.3, H - 0.3)):
            ol.Append(MM(OX + x), MM(OY + y))
        z.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS)
        z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL)
        z.SetThermalReliefGap(MM(0.4))
        z.SetThermalReliefSpokeWidth(MM(0.8))
        z.SetLocalClearance(MM(0.3))
        z.SetMinThickness(MM(0.25))
        board.Add(z)


# 大电流主干：正面按网络铺铜，比 GND 优先。(网络, x1, y1, x2, y2)
POWER_ZONES = [
    ("BAT_RAW", [(32.7, 7.1), (38.2, 7.1), (38.2, 9.6), (32.7, 9.6)]),
    ("BAT_F", [(32.0, 1.2), (33.9, 1.2), (33.9, 7.0), (31.2, 7.0), (31.2, 8.9), (29.4, 8.9), (29.4, 6.7), (32.0, 6.7)]),
    ("VBAT", [(21.3, 1.2), (27.8, 1.2), (27.8, 11.8), (21.3, 11.8)]),
    ("VSW", [(15.6, 1.2), (18.0, 1.2), (18.0, 9.2), (12.0, 9.2), (12.0, 5.0), (15.6, 5.0)]),
    ("+5V_BUCK", [(15.0, 14.0), (17.6, 14.0), (17.6, 15.8), (24.9, 15.8), (24.9, 20.3), (15.0, 20.3)]),
    ("+5V_SERVO", [(28.2, 16.0), (31.0, 16.0), (31.0, 25.4), (29.3, 25.4), (29.3, 28.5), (23.8, 28.5), (23.8, 25.9), (28.2, 25.9)]),
    ("SW5", [(10.0, 8.5), (12.1, 8.5), (12.1, 12.6), (10.0, 12.6)]),
    ("SWL", [(7.0, 21.6), (8.6, 21.6), (8.6, 23.6), (7.0, 23.6)]),
    ("CHG_LX", [(57.2, 14.2), (59.8, 14.2), (59.8, 17.8), (57.2, 17.8)]),
]


def add_power(board):
    for net, points in POWER_ZONES:
        z = pcbnew.ZONE(board)
        z.SetLayer(pcbnew.F_Cu)
        z.SetNet(board.FindNet(net))
        z.SetAssignedPriority(1)
        ol = z.Outline(); ol.NewOutline()
        for x, y in points:
            ol.Append(MM(OX + x), MM(OY + y))
        z.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS)
        z.SetPadConnection(pcbnew.ZONE_CONNECTION_FULL)
        z.SetLocalClearance(MM(0.25))
        z.SetMinThickness(MM(0.25))
        board.Add(z)


def seg_dist(px, py, x1, y1, x2, y2):
    dx, dy = x2 - x1, y2 - y1
    k = 0.0 if dx == dy == 0 else max(0.0, min(1.0, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - x1 - k * dx, py - y1 - k * dy)


def tie_islands(board):
    """外层 GND 铺铜被走线切开的每一小块都打一个过孔，接到内层 GND。"""
    wires, holes = [], []
    for t in board.GetTracks():
        if t.Type() == pcbnew.PCB_VIA_T:
            holes.append((pcbnew.ToMM(t.GetPosition().x), pcbnew.ToMM(t.GetPosition().y), pcbnew.ToMM(t.GetWidth(pcbnew.F_Cu)) / 2))
        elif t.GetNetname() != "GND":
            wires.append((pcbnew.ToMM(t.GetStart().x), pcbnew.ToMM(t.GetStart().y), pcbnew.ToMM(t.GetEnd().x),
                          pcbnew.ToMM(t.GetEnd().y), pcbnew.ToMM(t.GetWidth()) / 2))
    pads = []
    for fp in board.GetFootprints():
        for p in fp.Pads():
            if p.GetNetname() != "GND":
                bb = p.GetBoundingBox()
                pads.append((pcbnew.ToMM(bb.GetLeft()), pcbnew.ToMM(bb.GetTop()), pcbnew.ToMM(bb.GetRight()), pcbnew.ToMM(bb.GetBottom())))
    count = 0
    for z in board.Zones():
        if z.GetIsRuleArea() or z.GetNetname() != "GND" or z.GetLayer() not in (pcbnew.F_Cu, pcbnew.B_Cu):
            continue
        polys = z.GetFilledPolysList(z.GetLayer())
        for i in range(polys.OutlineCount()):
            bb = polys.Outline(i).BBox()
            found = None
            x = bb.GetLeft()
            while x < bb.GetRight() and not found:
                y = bb.GetTop()
                while y < bb.GetBottom() and not found:
                    ok = all(polys.Contains(pcbnew.VECTOR2I(int(x + MM(0.45) * a), int(y + MM(0.45) * b)), i)
                             for a, b in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)))
                    if ok:
                        mx, my = pcbnew.ToMM(x), pcbnew.ToMM(y)
                        ok = all(math.hypot(mx - hx, my - hy) >= hr + 0.6 for hx, hy, hr in holes)
                        ok = ok and all(seg_dist(mx, my, *w[:4]) >= w[4] + 0.6 for w in wires)
                        ok = ok and not any(a - 0.6 < mx < c + 0.6 and b - 0.6 < my < d + 0.6 for a, b, c, d in pads)
                        ok = ok and not (ANT[0] - 0.8 < mx - OX < ANT[2] + 0.8 and ANT[1] - 0.8 < my - OY < ANT[3] + 0.8)
                    if ok:
                        found = (x, y)
                    y += MM(0.3)
                x += MM(0.3)
            if not found:
                continue
            v = pcbnew.PCB_VIA(board)
            v.SetPosition(pcbnew.VECTOR2I(int(found[0]), int(found[1])))
            v.SetWidth(MM(0.8)); v.SetDrill(MM(0.4))
            v.SetNet(z.GetNet())
            board.Add(v)
            holes.append((pcbnew.ToMM(found[0]), pcbnew.ToMM(found[1]), 0.4))
            count += 1
    print("铺铜过孔", count, flush=True)


def check():
    rpt = os.path.join(WORK, "drc.json")
    subprocess.run([CLI, "pcb", "drc", "--format", "json", "--schematic-parity", "-o", rpt, PCB],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    d = json.load(open(rpt))
    errors = [v for v in d.get("violations", []) if v.get("severity") == "error"
              and not v["type"].startswith("silk")]
    errors += d.get("schematic_parity", [])
    return len(d.get("unconnected_items", [])), errors


def main():
    os.makedirs(WORK, exist_ok=True)
    unrouted = os.path.join(WORK, "unrouted.kicad_pcb")
    best_file = os.path.join(WORK, "best.kicad_pcb")
    shutil.copy(PCB, unrouted)
    best = None
    for i in range(1, int(os.environ.get("ROUTE_TRIES", "4")) + 1):
        shutil.copy(unrouted, PCB)
        board = pcbnew.LoadBoard(PCB)
        # 内层 GND 先灌好，布线器把它当电源层，自己给每个 GND 焊盘打过孔
        pcbnew.ZONE_FILLER(board).Fill(board.Zones())
        dsn = os.path.join(WORK, "board.dsn"); ses = os.path.join(WORK, "board.ses")
        if os.path.exists(ses):
            os.remove(ses)
        pcbnew.ExportSpecctraDSN(board, dsn)
        subprocess.run(["java", "-jar", JAR, "-de", dsn, "-do", ses, "-mp", "60", "--gui.enabled=false", "-l", "en"],
                       cwd=WORK, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
        board = pcbnew.LoadBoard(PCB)
        if not os.path.exists(ses) or not pcbnew.ImportSpecctraSES(board, ses):
            print(i, "布线器出错", flush=True)
            continue
        add_gnd(board)
        add_power(board)
        board.BuildConnectivity()
        pcbnew.ZONE_FILLER(board).Fill(board.Zones())
        tie_islands(board)
        board.BuildConnectivity()
        pcbnew.ZONE_FILLER(board).Fill(board.Zones())
        pcbnew.SaveBoard(PCB, board)
        setup_rules.main()
        un, errs = check()
        print(f"第 {i} 次：未连接 {un}，错误 {len(errs)}", flush=True)
        for e in errs[:6]:
            print("   ", e["type"], e["description"][:90], flush=True)
        if best is None or (len(errs), un) < best:
            best = (len(errs), un)
            shutil.copy(PCB, best_file)
        if un == 0 and not errs:
            return
    if best:
        shutil.copy(best_file, PCB)
        setup_rules.main()
    sys.exit(f"没有完全成功，最好一次：错误 {best and best[0]}，未连接 {best and best[1]}")


if __name__ == "__main__":
    main()
