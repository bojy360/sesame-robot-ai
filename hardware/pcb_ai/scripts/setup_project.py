"""写入 KiCad 工程的设计规则和网络类（按嘉立创 4 层板普通工艺）。"""
import copy
import json
import os

from kicad_common import KICAD_DIR, PROJECT

PRO = os.path.join(KICAD_DIR, PROJECT + ".kicad_pro")

# (名称, 线宽, 间距, 过孔外径, 过孔孔径, 网络)
CLASSES = [
    ("Power_HI", 0.8, 0.25, 0.8, 0.4,
     ["+5V_SERVO", "VBAT", "VBAT_SW", "VBAT_IN", "SW5"]),
    ("Power", 0.3, 0.2, 0.6, 0.3,
     ["+3V3", "VSYS", "VBUS", "SW33", "GND"]),
    ("USB", 0.25, 0.15, 0.6, 0.3, ["USB_DP", "USB_DN"]),
]


def main():
    d = json.load(open(PRO))
    d["meta"]["filename"] = PROJECT + ".kicad_pro"
    rules = d["board"]["design_settings"]["rules"]
    rules.update({
        "min_clearance": 0.15,          # 嘉立创 4 层板最小线距 0.09mm，这里留余量
        "min_track_width": 0.1,           # 自动布线在细间距引脚处会收窄到 0.1mm（嘉立创多层板最小 0.09mm）
        "min_via_diameter": 0.45,          # USB 跨接用 0.45/0.2 小过孔
        "min_through_hole_diameter": 0.2,
        "min_hole_clearance": 0.15,     # USB-C 封装定位孔离焊盘较近
        "min_hole_to_hole": 0.25,
        "min_copper_edge_clearance": 0.3,
        "min_text_height": 0.8,
    })
    # 贴片焊盘/插件焊盘的花焊盘少一条连到外层铺铜的引线不影响电气连接（都有内层地平面），降为警告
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
        for n in nets:
            ns["netclass_patterns"].append({"netclass": name, "pattern": n})
    json.dump(d, open(PRO, "w"), indent=2, ensure_ascii=False)
    print("updated", PRO)


if __name__ == "__main__":
    main()
