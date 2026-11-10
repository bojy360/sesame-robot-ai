"""导出 Specctra DSN -> Freerouting 自动布线 -> 导回 KiCad -> 铺 GND 和电源铜皮 -> DRC。用 KiCad 自带 Python 运行。"""
import json
import math
import os
import shutil
import subprocess
import sys

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import setup_rules  # noqa: E402
from gen_board import ANTENNA as ANT, B, F, H, IN2, MM, OX, OY, W, zone  # noqa: E402
from kicad_common import KICAD_DIR, PROJECT  # noqa: E402

PCB = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
WORK = os.path.join(KICAD_DIR, "freerouting")
JAR = os.path.join(HERE, "..", "..", "..", "pcb_ai", "scripts", "freerouting.jar")
CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"

# 大电流铜皮：(网络, 层, 多边形)。布线后再铺，比 GND 优先，焊盘全连接
POWER_ZONES = [
    # 开关焊盘 H3 -> Q_BAT 漏极
    ("VBAT_RAW", F, [(41.2, 3.0), (43.64, 3.0), (43.64, 6.57), (41.2, 6.57)]),
    # Q_USB 漏极和旁边三个过孔
    ("VBUS", F, [(44.75, 3.75), (48.05, 3.75), (48.05, 6.57), (45.37, 6.57), (45.37, 4.6), (44.75, 4.6)]),
    # 两颗 MOS 的源极 -> U2 输入电容和 VIN、U3 输入电容
    ("VSYS", F, [(32.75, 8.4), (40.9, 8.4), (40.9, 6.95), (47.3, 6.95), (48.6, 8.35), (52.2, 8.35), (52.2, 10.3),
                 (36.6, 10.3), (36.2, 9.9), (33.6, 9.9), (33.6, 10.3), (33.5, 12.4), (32.75, 12.4)]),
    # 开关节点：U2 PH、续流二极管阴极、电感
    ("PH", F, [(33.45, 16.15), (36.9, 16.15), (36.9, 14.95), (39.0, 14.95), (39.0, 17.45), (35.25, 17.45),
               (35.25, 24.05), (32.85, 24.05), (32.85, 18.3), (33.45, 18.3)]),
    # 舵机 5V：电感输出 -> 输出电容 -> 10 个排针的 5V 脚（正面和背面各一条）
    ("5V_SERVO", F, [(1.0, 23.35), (26.6, 23.35), (26.6, 20.55), (29.15, 20.55), (29.15, 24.05), (28.0, 24.05),
                     (28.0, 27.85), (26.5, 27.85), (26.5, 25.25), (1.0, 25.25)]),
    ("5V_SERVO", B, [(1.0, 23.35), (26.0, 23.35), (26.0, 25.25), (1.0, 25.25)]),
    # 3.3V 电感输出 -> 输出电容和过孔
    ("3V3", F, [(53.4, 13.8), (54.9, 13.8), (54.9, 16.3), (53.7, 16.3), (53.7, 17.5), (52.8, 17.5), (51.75, 18.7),
                (51.75, 17.6), (52.7, 16.6), (53.4, 16.3)]),
    # 3.3V 降压开关节点
    ("U3_LX", F, [(50.87, 10.65), (52.19, 10.65), (52.19, 11.4), (51.2, 12.6), (51.2, 16.3), (49.7, 16.3),
                  (49.7, 13.8), (50.6, 12.3), (50.87, 11.6)]),
]


def add_gnd(board):
    # In2 布完线剩下的地方也铺 GND（In1 已经是整层 GND）
    for layer in (F, IN2, B):
        z = zone(board, "GND", layer, ((0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - 0.3), (0.3, H - 0.3)))
        z.SetThermalReliefGap(MM(0.3))
        z.SetThermalReliefSpokeWidth(MM(0.6))


def add_power(board):
    for net, layer, points in POWER_ZONES:
        zone(board, net, layer, points, priority=1, solid=True, clearance=0.25)


def seg_dist(px, py, x1, y1, x2, y2):
    dx, dy = x2 - x1, y2 - y1
    k = 0.0 if dx == dy == 0 else max(0.0, min(1.0, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - x1 - k * dx, py - y1 - k * dy)


def tie_islands(board):
    """外层 GND 铺铜被走线切开的每一小块都打一个过孔，接到内层 GND。先试 0.8/0.4，放不下再试 0.6/0.3。"""
    T = pcbnew.ToMM
    wires, holes = [], []
    for t in board.GetTracks():
        if t.Type() == pcbnew.PCB_VIA_T:
            holes.append((T(t.GetPosition().x), T(t.GetPosition().y), T(t.GetWidth(F)) / 2))
        elif t.GetNetname() != "GND":
            wires.append((T(t.GetStart().x), T(t.GetStart().y), T(t.GetEnd().x), T(t.GetEnd().y), T(t.GetWidth()) / 2))
    pads, gnd_tht = [], []
    for fp in board.GetFootprints():
        for p in fp.Pads():
            bb = p.GetBoundingBox()
            if p.GetNetname() != "GND" or not p.HasHole():
                pads.append((T(bb.GetLeft()), T(bb.GetTop()), T(bb.GetRight()), T(bb.GetBottom())))
            else:
                gnd_tht.append(p)
    gnd_vias = [t for t in board.GetTracks() if t.Type() == pcbnew.PCB_VIA_T and t.GetNetname() == "GND"]
    # 其他网络的铺铜区域里不打 GND 过孔
    others = [z for z in board.Zones() if not z.GetIsRuleArea() and z.GetNetname() != "GND"]

    def free(x, y, r):
        mx, my = T(x), T(y)
        if not all(math.hypot(mx - hx, my - hy) >= hr + r + 0.2 for hx, hy, hr in holes):
            return False
        if not all(seg_dist(mx, my, *w[:4]) >= w[4] + r + 0.2 for w in wires):
            return False
        if any(a - r - 0.15 < mx < c + r + 0.15 and b - r - 0.15 < my < d + r + 0.15 for a, b, c, d in pads):
            return False
        if ANT[0] - 0.8 < mx - OX < ANT[2] + 0.8 and ANT[1] - 0.8 < my - OY < ANT[3] + 0.8:
            return False
        return not any(o.Outline().Collide(pcbnew.VECTOR2I(int(x), int(y)), MM(r + 0.3)) for o in others)

    count = 0
    for z in board.Zones():
        if z.GetIsRuleArea() or z.GetNetname() != "GND" or z.GetLayer() not in (F, B):
            continue
        layer = z.GetLayer()
        polys = z.GetFilledPolysList(layer)
        for i in range(polys.OutlineCount()):
            one = pcbnew.SHAPE_POLY_SET()
            one.AddOutline(polys.Outline(i))
            # 已经有过孔或通孔 GND 脚的块不用再打
            if any(one.Collide(v.GetPosition(), MM(0.1)) for v in gnd_vias) or \
                    any(one.Collide(p.GetPosition(), MM(0.1)) for p in gnd_tht):
                continue
            bb = polys.Outline(i).BBox()
            found = None
            for r, step in ((0.4, 0.3), (0.3, 0.15)):
                x = bb.GetLeft()
                while x < bb.GetRight() and not found:
                    y = bb.GetTop()
                    while y < bb.GetBottom() and not found:
                        if all(polys.Contains(pcbnew.VECTOR2I(int(x + MM(r + 0.05) * a), int(y + MM(r + 0.05) * b)), i)
                               for a, b in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (.7, .7), (-.7, .7), (.7, -.7), (-.7, -.7))) \
                                and free(x, y, r):
                            found = (x, y, r)
                        y += MM(step)
                    x += MM(step)
                if found:
                    break
            if not found:
                if polys.Outline(i).Area() / 1e12 > 0.5:
                    print(f"   {board.GetLayerName(layer)} 有一块 GND 铺铜放不下过孔："
                          f"x {T(bb.GetLeft()) - OX:.1f}..{T(bb.GetRight()) - OX:.1f} y {T(bb.GetTop()) - OY:.1f}..{T(bb.GetBottom()) - OY:.1f}",
                          flush=True)
                continue
            v = pcbnew.PCB_VIA(board)
            v.SetPosition(pcbnew.VECTOR2I(int(found[0]), int(found[1])))
            v.SetWidth(MM(2 * found[2]))
            v.SetDrill(MM(found[2]))
            v.SetNet(z.GetNet())
            board.Add(v)
            gnd_vias.append(v)
            holes.append((T(found[0]), T(found[1]), found[2]))
            count += 1
    print("铺铜过孔", count, flush=True)


# 这些元件的 GND 焊盘旁边多打几个过孔（D1 / C13 / C9 / C12 / C17 的过孔在 gen_board.py 里预先放好了）
POWER_GND = {"U8": 2}


def stitch(board):
    """给正面每个贴片 GND 焊盘旁边打过孔接到内层 GND，再按网格补一遍，让三层 GND 铜皮连成一体。

    过孔只放在正面和背面的 GND 铺铜里面（这样离别的网络一定够远），再单独检查 In2 的走线。
    """
    T = pcbnew.ToMM
    fills = {}
    for z in board.Zones():
        if not z.GetIsRuleArea() and z.GetNetname() == "GND" and z.GetLayer() in (F, B):
            fills[z.GetLayer()] = z.GetFilledPolysList(z.GetLayer())
    gnd = board.FindNet("GND")
    wires, vias, smd = [], [], []
    for t in board.GetTracks():
        if t.Type() == pcbnew.PCB_VIA_T:
            vias.append((T(t.GetPosition().x), T(t.GetPosition().y), T(t.GetWidth(F)) / 2))
        elif t.GetLayer() == IN2 and t.GetNetname() != "GND":
            wires.append((T(t.GetStart().x), T(t.GetStart().y), T(t.GetEnd().x), T(t.GetEnd().y), T(t.GetWidth()) / 2))
    targets = []
    for fp in board.GetFootprints():
        for p in fp.Pads():
            bb = p.GetBoundingBox()
            box = (T(bb.GetLeft()), T(bb.GetTop()), T(bb.GetRight()), T(bb.GetBottom()))
            if not p.HasHole():
                smd.append(box)
                if p.GetNetname() == "GND" and p.GetNumber():
                    targets.append((POWER_GND.get(fp.GetReference(), 1), fp.GetReference(), box))
    R = 0.3                       # 过孔 0.6 / 0.3

    def ok(x, y, spacing):
        pts = [(x, y)] + [(x + (R + 0.05) * math.cos(a * math.pi / 4), y + (R + 0.05) * math.sin(a * math.pi / 4)) for a in range(8)]
        for polys in fills.values():
            if not all(polys.Contains(pcbnew.VECTOR2I(MM(px), MM(py))) for px, py in pts):
                return False
        if any(a - R - 0.15 < x < c + R + 0.15 and b - R - 0.15 < y < d + R + 0.15 for a, b, c, d in smd):
            return False
        if any(math.hypot(x - vx, y - vy) < max(vr + R + 0.25, spacing if (vx, vy) in mine else 0) for vx, vy, vr in vias):
            return False
        if any(seg_dist(x, y, *w[:4]) < w[4] + R + 0.2 for w in wires):
            return False
        return not (ANT[0] - 0.5 < x - OX < ANT[2] + 0.5 and ANT[1] - 0.5 < y - OY < ANT[3] + 0.5)

    mine = set()

    def add(x, y):
        v = pcbnew.PCB_VIA(board)
        v.SetPosition(pcbnew.VECTOR2I(MM(x), MM(y)))
        v.SetWidth(MM(2 * R))
        v.SetDrill(MM(0.3))
        v.SetNet(gnd)
        board.Add(v)
        vias.append((x, y, R))
        mine.add((x, y))

    near = 0
    for want, ref, (a, b, c, d) in sorted(targets, key=lambda t: -t[0]):
        g = R + 0.2               # 过孔中心离焊盘边 0.5mm
        ring = []
        n = max(2, int((c - a) / 0.25))
        m = max(2, int((d - b) / 0.25))
        ring += [(a + (c - a) * i / n, b - g) for i in range(n + 1)] + [(a + (c - a) * i / n, d + g) for i in range(n + 1)]
        ring += [(a - g, b + (d - b) * i / m) for i in range(m + 1)] + [(c + g, b + (d - b) * i / m) for i in range(m + 1)]
        got = 0
        for x, y in ring:
            if got >= want:
                break
            if ok(x, y, 0.9):
                add(x, y)
                got += 1
        near += got
        if got < want and ref in POWER_GND:
            print(f"   {ref} 的 GND 焊盘旁边只放下 {got}/{want} 个过孔", flush=True)
    grid = 0
    y = OY + 0.9
    while y < OY + H - 0.8:
        x = OX + 0.9
        while x < OX + W - 0.8:
            if ok(x, y, 2.4):
                add(x, y)
                grid += 1
            x += 0.6
        y += 0.6
    print(f"GND 过孔：焊盘旁 {near}，网格 {grid}", flush=True)


def check():
    rpt = os.path.join(WORK, "drc.json")
    subprocess.run([CLI, "pcb", "drc", "--format", "json", "--schematic-parity", "-o", rpt, PCB],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    d = json.load(open(rpt))
    errors = [v for v in d.get("violations", []) if v.get("severity") == "error"
              and not v["type"].startswith("silk")]
    errors += d.get("schematic_parity", [])
    return len(d.get("unconnected_items", [])), errors


def finish(board):
    add_gnd(board)
    add_power(board)
    board.BuildConnectivity()
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())
    tie_islands(board)
    board.BuildConnectivity()
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())
    stitch(board)
    board.BuildConnectivity()
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())
    pcbnew.SaveBoard(PCB, board)
    setup_rules.main()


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
        dsn = os.path.join(WORK, "board.dsn")
        ses = os.path.join(WORK, "board.ses")
        if os.path.exists(ses):
            os.remove(ses)
        pcbnew.ExportSpecctraDSN(board, dsn)
        try:
            subprocess.run(["java", "-jar", JAR, "-de", dsn, "-do", ses, "-mp", os.environ.get("ROUTE_PASSES", "60"),
                            "--gui.enabled=false", "-l", "en"],
                           cwd=WORK, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           timeout=int(os.environ.get("ROUTE_TIMEOUT", "300")))
        except subprocess.TimeoutExpired:
            print(i, "布线器超时", flush=True)
        board = pcbnew.LoadBoard(PCB)
        if not os.path.exists(ses) or not pcbnew.ImportSpecctraSES(board, ses):
            print(i, "布线器出错", flush=True)
            continue
        finish(board)
        un, errs = check()
        print(f"第 {i} 次：未连接 {un}，错误 {len(errs)}", flush=True)
        for e in errs[:8]:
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
