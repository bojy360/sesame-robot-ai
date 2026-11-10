"""写入设计规则和网络类（嘉立创 4 层板普通工艺）。大电流主干另有铺铜和预置走线，见 gen_board.py / route.py。

工程文件 .kicad_pro 不存在时，从 ../../pcb_power 的工程文件复制一份作为起点。
"""
import copy
import json
import os
import shutil

from kicad_common import KICAD_DIR, PROJECT

PRO = os.path.join(KICAD_DIR, PROJECT + ".kicad_pro")
DRU = os.path.join(KICAD_DIR, PROJECT + ".kicad_dru")
TEMPLATE = os.path.join(KICAD_DIR, "..", "..", "..", "pcb_power", "kicad", "sesame-power-board.kicad_pro")

# (名称, 线宽, 间距, 过孔外径, 过孔孔径, 网络)
CLASSES = [
    ("Power_HI", 0.5, 0.15, 0.8, 0.4, ["5V_SERVO", "VSYS", "VBUS", "VBAT_RAW", "BAT_SW", "PH"]),
    # 3.3V 和 GND 的主干在 gen_board.py 里手工画好了，GND 主要靠铺铜和过孔；自动布线只补小分支，用细线少占位置
    ("Power", 0.3, 0.15, 0.6, 0.3, ["3V3", "GND", "U3_LX"]),
]

# CSD25402Q3A 的源极和栅极焊盘间距只有 0.14mm（KiCad 自带封装），单独放宽到嘉立创的最小焊盘间距
CUSTOM_RULES = """(version 1)
(rule "NexFET pad gap"
  (condition "A.Type == 'Pad' && B.Type == 'Pad' && A.memberOfFootprint('Q_*') && B.memberOfFootprint('Q_*')")
  (constraint clearance (min 0.127mm)))
"""


def main():
    if not os.path.exists(PRO):
        shutil.copy(TEMPLATE, PRO)
    d = json.load(open(PRO))
    d["meta"]["filename"] = PROJECT + ".kicad_pro"
    rules = d["board"]["design_settings"]["rules"]
    rules.update({"min_clearance": 0.127, "min_track_width": 0.15, "min_via_diameter": 0.6,
                  "min_through_hole_diameter": 0.2, "min_copper_edge_clearance": 0.3,
                  "min_hole_clearance": 0.25, "min_hole_to_hole": 0.25})
    # 花焊盘少一条连到铺铜的引线不影响连通（未连接项由 DRC 单独检查），和 pcb_ai / pcb_power 一样降为警告
    d["board"]["design_settings"].setdefault("rule_severities", {})["starved_thermal"] = "warning"
    ns = d["net_settings"]
    default = next(c for c in ns["classes"] if c["name"] == "Default")
    default.update(track_width=0.2, clearance=0.15, via_diameter=0.6, via_drill=0.3)
    ns["classes"] = [default]
    ns["netclass_patterns"] = []
    for name, w, clr, vd, vh, nets in CLASSES:
        c = copy.deepcopy(default)
        c.update(name=name, track_width=w, clearance=clr, via_diameter=vd, via_drill=vh,
                 priority=len(ns["classes"]))
        ns["classes"].append(c)
        ns["netclass_patterns"] += [{"netclass": name, "pattern": n} for n in nets]
    json.dump(d, open(PRO, "w"), indent=2, ensure_ascii=False)
    open(DRU, "w").write(CUSTOM_RULES)


if __name__ == "__main__":
    main()
