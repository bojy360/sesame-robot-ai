"""导出 production/：嘉立创打板用的 Gerber 压缩包，以及 docs/schematic.pdf。"""
import glob
import os
import shutil
import subprocess
import tempfile

from kicad_common import KICAD_DIR, PROJECT, ROOT

CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"
PCB = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
OUT = os.path.join(ROOT, "production")
NOTE = """Sesame Power Board rev B — 嘉立创下单参数
尺寸 65 x 29 mm，4 层板，板厚 1.6mm，外层铜厚 1oz，内层 0.5oz。层序 F.Cu / In1.Cu / In2.Cu / B.Cu
最小线宽 0.15mm，最小孔径 0.3mm。贴片面为正面，建议同时下单钢网（只开正面）。
"""


def run(*args):
    subprocess.run([CLI, *args], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    os.makedirs(OUT, exist_ok=True)
    tmp = tempfile.mkdtemp()
    run("pcb", "export", "gerbers", "--layers", "F.Cu,In1.Cu,In2.Cu,B.Cu,F.Paste,F.SilkS,B.SilkS,F.Mask,B.Mask,Edge.Cuts",
        "--subtract-soldermask", "--no-protel-ext", "-o", tmp + "/", PCB)
    run("pcb", "export", "drill", "--format", "excellon", "--excellon-separate-th", "-o", tmp + "/", PCB)
    with open(os.path.join(tmp, "How-to-order-PCB.txt"), "w", encoding="utf-8") as f:
        f.write(NOTE)
    shutil.make_archive(os.path.join(OUT, "Gerber_Sesame-Power-Board-revB"), "zip", tmp)
    print("gerber files:", sorted(os.path.basename(p) for p in glob.glob(tmp + "/*")))
    run("sch", "export", "pdf", "-o", os.path.join(ROOT, "docs", "schematic.pdf"),
        os.path.join(KICAD_DIR, PROJECT + ".kicad_sch"))


if __name__ == "__main__":
    main()
