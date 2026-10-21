"""导出每个元件的占用空间（外框 + 高度），给 fit_check.py 做机身干涉检查。用 KiCad 自带 Python 运行。"""
import json
import os
import sys

import pcbnew

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_pcb import OX, OY  # noqa: E402
from kicad_common import KICAD_DIR, PROJECT  # noqa: E402

# 元件高度（mm，从板面算起）。插件排针按插上舵机/杜邦头后的高度算。
HEIGHT = {"U4": 3.2, "C11": 7.9, "L1": 3.1, "J1": 7.0, "J3": 3.3, "L2": 2.1, "L3": 2.1,
          "Q1": 1.8, "SW1": 2.0, "SW2": 2.0}
TAIL = 3.0     # 插件引脚伸出板子背面的长度


def height(ref, fp):
    if ref in HEIGHT:
        return HEIGHT[ref]
    if ref.startswith("J1") and len(ref) == 3 or ref in ("J5", "J6"):
        return 14.5 if ref.startswith("J1") else 8.5   # 舵机插头 / 排针
    return 1.3


def main():
    b = pcbnew.LoadBoard(os.path.join(KICAD_DIR, PROJECT + ".kicad_pcb"))
    out = []
    for fp in b.GetFootprints():
        ref = fp.GetReference()
        if ref.startswith(("H", "TP")):
            continue
        bottom = fp.GetLayer() == pcbnew.B_Cu
        bb = fp.GetBoundingBox(False)
        box = [pcbnew.ToMM(bb.GetLeft()) - OX, pcbnew.ToMM(bb.GetTop()) - OY,
               pcbnew.ToMM(bb.GetRight()) - OX, pcbnew.ToMM(bb.GetBottom()) - OY]
        tht = any(p.GetAttribute() == pcbnew.PAD_ATTRIB_PTH for p in fp.Pads())
        out.append(dict(ref=ref, side="B" if bottom else "T", box=box, h=height(ref, fp), tht=tht))
    json.dump(out, open(os.path.join(KICAD_DIR, "freerouting", "fit_boxes.json"), "w"), indent=1)
    print(len(out), "boxes")


if __name__ == "__main__":
    main()
