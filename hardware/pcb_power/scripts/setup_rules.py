"""写入设计规则和网络类。按嘉立创 4 层板普通工艺，大电流主干另有铺铜（见 route.py）。"""
import copy
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
PRO = os.path.join(HERE, "..", "kicad", "sesame-power-board.kicad_pro")

# (名称, 线宽, 间距, 过孔外径, 过孔孔径, 网络)
CLASSES = [
    ("Power_HI", 0.5, 0.2, 0.8, 0.4, ["+5V_SERVO", "+5V_BUCK", "VBAT", "VSW", "BAT_RAW", "BAT_F"]),
    ("Power", 0.4, 0.15, 0.8, 0.4, ["+5V_LOGIC", "5V_MCU", "3V3", "GND", "CHG_SYS"]),
]


def main():
    d = json.load(open(PRO))
    rules = d["board"]["design_settings"]["rules"]
    rules.update({"min_clearance": 0.15, "min_track_width": 0.15, "min_via_diameter": 0.6,
                  "min_through_hole_diameter": 0.2, "min_copper_edge_clearance": 0.3})
    # 花焊盘少一条连到铺铜的引线不影响连通（未连接项由 DRC 单独检查），和 pcb_ai 一样降为警告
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


if __name__ == "__main__":
    main()
