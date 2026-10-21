"""导出嘉立创打板 + SMT 贴片需要的文件到 production/：

- Gerber_Sesame-AI-Board-revB.zip  直接上传嘉立创打板（Gerber + 钻孔 + 下单说明）
- bom_jlc.csv                 贴片 BOM（只含贴片元件；排针等插件由自己焊）
- cpl_jlc.csv                 贴片坐标
- bom_all.csv                 全部元件清单（含需要自己焊的插件，方便采购）
"""
import csv
import glob
import os
import shutil
import subprocess
import tempfile

import design
from kicad_common import KICAD_DIR, PROJECT, ROOT

ORDER_NOTE = """Sesame AI Board rev B — 嘉立创下单参数
尺寸 65 x 29 mm，4 层板，板厚 1.6mm，叠层 JLC04161H-7628（默认）
外层铜厚 1oz，内层 0.5oz；最小孔径 0.2mm，最小线宽 0.1mm
双面贴片（顶面 + 底面都有元件）：贴片时上传 bom_jlc.csv 和 cpl_jlc.csv
"""

CLI = "/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli"
PCB = os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb")
OUT = os.path.join(ROOT, "production")


def run(*args):
    subprocess.run([CLI, *args], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def gerbers():
    tmp = tempfile.mkdtemp()
    layers = "F.Cu,In1.Cu,In2.Cu,B.Cu,F.Paste,B.Paste,F.SilkS,B.SilkS,F.Mask,B.Mask,Edge.Cuts"
    run("pcb", "export", "gerbers", "--layers", layers, "--subtract-soldermask",
        "--no-protel-ext", "--use-drill-file-origin", "-o", tmp + "/", PCB)
    run("pcb", "export", "drill", "--format", "excellon", "--excellon-separate-th",
        "--generate-map", "--map-format", "gerberx2", "--drill-origin", "plot", "-o", tmp + "/", PCB)
    for f in glob.glob(os.path.join(tmp, "*-drl_map.gbr")):
        os.remove(f)      # 钻孔示意图只给人看，板厂不需要
    with open(os.path.join(tmp, "How-to-order-PCB.txt"), "w", encoding="utf-8") as f:
        f.write(ORDER_NOTE)
    zpath = os.path.join(OUT, "Gerber_Sesame-AI-Board-revB")
    shutil.make_archive(zpath, "zip", tmp)
    print("gerber:", zpath + ".zip", len(os.listdir(tmp)), "files")


def boms():
    smt = {}
    allp = {}
    for p in design.PARTS:
        if p["ref"].startswith(("H", "TP")):
            continue
        fp = p["footprint"].split(":")[1]
        key = (p["value"], fp, p["lcsc"])
        allp.setdefault(key, []).append(p["ref"])
        if p["smt"]:
            smt.setdefault(key, []).append(p["ref"])

    def natural(r):
        import re
        m = re.match(r"([A-Z]+)(\d+)", r)
        return (m.group(1), int(m.group(2)))

    with open(os.path.join(OUT, "bom_jlc.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["Comment", "Designator", "Footprint", "LCSC Part #"])
        for (val, fp, lcsc), refs in sorted(smt.items(), key=lambda kv: natural(sorted(kv[1], key=natural)[0])):
            w.writerow([val, ",".join(sorted(refs, key=natural)), fp, lcsc])
    with open(os.path.join(OUT, "bom_all.csv"), "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["数量", "位号", "型号/值", "封装", "立创编号", "安装方式", "备注"])
        for (val, fp, lcsc), refs in sorted(allp.items(), key=lambda kv: natural(sorted(kv[1], key=natural)[0])):
            first = next(p for p in design.PARTS if p["ref"] == refs[0])
            w.writerow([len(refs), ",".join(sorted(refs, key=natural)), val, fp, lcsc,
                        "嘉立创贴片" if first["smt"] else "自己焊（插件）", first["note"]])
    print("bom:", len(smt), "SMT lines,", len(allp), "total lines")


def cpl():
    tmp = tempfile.mkdtemp()
    pos = os.path.join(tmp, "pos.csv")
    run("pcb", "export", "pos", "--format", "csv", "--units", "mm", "--side", "both",
        "--exclude-dnp", "--use-drill-file-origin", "-o", pos, PCB)
    smt_refs = {p["ref"] for p in design.PARTS if p["smt"]}
    rows = list(csv.DictReader(open(pos, encoding="utf-8")))
    with open(os.path.join(OUT, "cpl_jlc.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["Designator", "Mid X", "Mid Y", "Layer", "Rotation"])
        n = 0
        for r in rows:
            if r["Ref"] not in smt_refs:
                continue
            side = "Bottom" if r["Side"].lower().startswith("b") else "Top"
            w.writerow([r["Ref"], r["PosX"] + "mm", r["PosY"] + "mm", side, r["Rot"]])
            n += 1
    print("cpl:", n, "parts")


def pictures():
    run("pcb", "render", "--side", "top", "--width", "2000", "--height", "1300", "--quality", "high",
        "--background", "opaque", "-o", os.path.join(ROOT, "docs", "render-top.png"), PCB)
    run("pcb", "render", "--side", "bottom", "--width", "2000", "--height", "1300",
        "--background", "opaque", "-o", os.path.join(ROOT, "docs", "render-bottom.png"), PCB)
    run("pcb", "render", "--side", "top", "--rotate", "-45,0,30", "--width", "1800", "--height", "1100",
        "--quality", "high", "--zoom", "1.1", "-o", os.path.join(ROOT, "docs", "render-iso.png"), PCB)
    run("sch", "export", "pdf", "-o", os.path.join(ROOT, "docs", "schematic.pdf"),
        os.path.join(KICAD_DIR, PROJECT + ".kicad_sch"))
    print("docs: render-top.png, render-bottom.png, render-iso.png, schematic.pdf")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for old in glob.glob(os.path.join(OUT, "*")):
        os.remove(old)
    gerbers()
    boms()
    cpl()
    pictures()
