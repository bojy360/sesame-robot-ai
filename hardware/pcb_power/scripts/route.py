"""导出 Specctra DSN -> Freerouting 自动布线 -> 导回 KiCad -> 两面铺 GND。用 KiCad 自带 Python 运行。"""
import json
import os
import re
import shutil
import subprocess
import sys

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import setup_rules  # noqa: E402
from gen_board import H, MM, OX, OY, W  # noqa: E402

KICAD_DIR = os.path.join(HERE, "..", "kicad")
PCB = os.path.join(KICAD_DIR, "sesame-power-board.kicad_pcb")
WORK = os.path.join(KICAD_DIR, "freerouting")
JAR = os.path.join(HERE, "..", "..", "pcb_ai", "scripts", "freerouting.jar")
CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"


def strip_gnd(dsn):
    """GND 靠两面铺铜连接，不让布线器走线，把通道留给其他网络。"""
    text = open(dsn).read()
    text = re.sub(r'\(net GND\s*\(pins[^)]*\)\s*\)', '', text)
    text = re.sub(r'(?m)(\(class\s+\S+[^()]*?)\bGND\b', r'\1', text)
    open(dsn, "w").write(text)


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
        dsn = os.path.join(WORK, "board.dsn"); ses = os.path.join(WORK, "board.ses")
        if os.path.exists(ses):
            os.remove(ses)
        pcbnew.ExportSpecctraDSN(board, dsn)
        strip_gnd(dsn)
        subprocess.run(["java", "-jar", JAR, "-de", dsn, "-do", ses, "-mp", "30", "--gui.enabled=false", "-l", "en"],
                       cwd=WORK, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
        board = pcbnew.LoadBoard(PCB)
        if not os.path.exists(ses) or not pcbnew.ImportSpecctraSES(board, ses):
            print(i, "布线器出错", flush=True)
            continue
        add_gnd(board)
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
