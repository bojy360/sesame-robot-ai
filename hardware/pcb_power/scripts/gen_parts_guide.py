"""生成元件说明互动页 docs/parts-guide.html。

坐标、焊盘和走线来自 KiCad PCB，连接关系来自 design.py，规格来自 bom.csv，文字来自 parts_guide_data.py。
任何一个元件缺说明或者缺采购信息都会直接报错，避免页面和设计不一致。
用 KiCad 自带的 Python 运行。
"""
import csv
import json
import os
import re
import sys

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import design  # noqa: E402
from parts_guide_data import GROUPS, NET_NAMES, TEXT  # noqa: E402

BOARD = os.path.join(HERE, "../kicad/sesame-power-board.kicad_pcb")
TEMPLATE = os.path.join(HERE, "parts_guide_template.html")
OUT = os.path.join(HERE, "../docs/parts-guide.html")
NOTES = os.path.join(HERE, "../kicad/sesame-power-board.notes.json")


def mm(v):
    return round(pcbnew.ToMM(v), 3)


def read_bom():
    specs = {}
    with open(os.path.join(HERE, "../bom.csv"), encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            for ref in (row["位号"] or "").split():
                specs[ref] = row
    return specs


KINDS = {
    "R": "电阻", "C": "电容", "L": "电感", "D": "二极管", "F": "保险丝", "Q": "MOS 管", "U": "芯片",
    "J": "接插件", "H": "安装孔", "T": "接线孔",
}


def classify(p):
    """返回 (种类, 外观图, 怎么装, 方向说明)。方向说明为空表示不分方向。"""
    ref, fp = p["ref"], p["footprint"]
    if ref == "U1":
        return "主控板", "module", "烙铁，最后焊", "元件面朝下倒装在背面，USB 口朝地图右端。排针短脚穿过板子，从正面焊。"
    if ref == "J1":
        return "接插件", "xh", "烙铁", "缺口方向按丝印。接线前用万用表确认电池插头极性，地图上的亮色焊盘（1 脚）是正极。"
    if ref == "JP1":
        return "焊锡跳线", "jumper", "不用贴元件", ""
    if ref in ("TS1", "TS2", "J4", "J5", "J6", "J7") or ref[0] == "T" and "Wire" in fp:
        return "接线孔", "hole", "接线时烙铁焊", ""
    if ref.startswith("TP"):
        return "测试点", "tp", "不用焊，量电压用", ""
    if ref[0] == "H":
        return "安装孔", "mount", "不用焊", ""
    if ref[0] == "R":
        return "电阻", "chip-r", "加热台", ""
    if ref == "C2":
        return "电解电容", "ecap", "加热台", "要分正负。顶部黑色标记是负极；地图上的亮色焊盘（1 脚）接正极。"
    if ref[0] == "C":
        return "陶瓷电容", "chip-c", "加热台", ""
    if ref[0] == "L":
        return "电感", "ind", "加热台", ""
    if ref[0] == "F":
        return "保险丝", "chip-f", "加热台", ""
    if ref in ("D4", "D5"):
        return "LED", "led", "加热台", "要分正负。地图上的亮色焊盘（1 脚）接负极。不同厂家标记不同，贴之前看卖家图，或用万用表二极管档确认。"
    if ref == "D1":
        return "肖特基二极管", "sod", "加热台", "色环一端是负极，对准地图上的亮色焊盘（1 脚）。"
    if ref[0] == "D":
        return "TVS 二极管", "sma", "加热台", "色环一端是负极，对准地图上的亮色焊盘（1 脚）。"
    if ref[0] == "Q" and "SOT-23" in fp:
        return "小型 MOS 管", "sot23", "加热台", "三个脚只有一种摆法，对准焊盘即可。"
    if ref[0] == "Q":
        return "功率 MOS 管", "soic", "加热台", "芯片上的圆点或斜边是 1 脚，对准地图上的亮色焊盘。"
    if ref == "U3":
        return "降压芯片", "sot26", "加热台", "芯片上的圆点是 1 脚，对准地图上的亮色焊盘。"
    if ref == "U2":
        return "降压芯片", "qfn", "加热台", "芯片上的圆点是 1 脚，对准地图上的亮色焊盘。底部焊盘也要上锡。"
    if ref == "U4":
        return "充电芯片", "qfn", "加热台", "芯片上的圆点是 1 脚，对准地图上的亮色焊盘。底部散热焊盘也要上锡，锡膏不要太多。"
    raise ValueError("没有分类: " + ref)


def main():
    board = pcbnew.LoadBoard(BOARD)
    fps = {f.GetReference(): f for f in board.GetFootprints()}
    bom = read_bom()
    parts = []
    errors = []
    design_refs = {p["ref"] for p in design.PARTS}
    if set(fps) != design_refs:
        errors.append("PCB 和 design.py 不一致: %s" % sorted(set(fps) ^ design_refs))
    for ref in set(bom) - design_refs:
        errors.append("bom.csv 有多余位号: " + ref)
    missing_text = design_refs - set(TEXT)
    if missing_text:
        errors.append("缺说明: %s" % sorted(missing_text))
    for ref in set(TEXT) - design_refs:
        errors.append("说明里有多余位号: " + ref)

    used_nets = set()
    for p in design.PARTS:
        ref = p["ref"]
        f = fps[ref]
        kind, art, how, orient = classify(p)
        spec = bom.get(ref)
        if how == "加热台" and spec is None:
            errors.append("贴片元件不在 bom.csv: " + ref)
        pads = []
        pcb_nets = {}
        for pad in f.Pads():
            pos = pad.GetPosition()
            size = pad.GetSize()
            shape = "c" if pad.GetShape() in (pcbnew.PAD_SHAPE_CIRCLE, pcbnew.PAD_SHAPE_OVAL) else "r"
            net = pad.GetNetname() or ""
            num = pad.GetNumber()
            if num:
                pcb_nets.setdefault(num, net)
            pads.append(dict(n=num, x=mm(pos.x), y=mm(pos.y), w=mm(size.x), h=mm(size.y), s=shape,
                             a=round(pad.GetOrientationDegrees(), 1), net=net,
                             th=pad.GetAttribute() == pcbnew.PAD_ATTRIB_PTH))
        for pin, net in p["pins"].items():
            have = pcb_nets.get(pin, "")
            if (net or "") != have and not (net is None and have.startswith("unconnected")):
                errors.append("%s.%s 设计是 %s，PCB 是 %s" % (ref, pin, net, have))
        nets = sorted({n for n in p["pins"].values() if n})
        used_nets.update(nets)
        box = f.GetBoundingBox(False, False)
        spec_text = ""
        lcsc = ""
        if spec:
            spec_text = " · ".join(x for x in (spec["名称"], spec["规格"]) if x)
            m = re.search(r"C\d{4,}", spec["备注"] or "")
            lcsc = m.group(0) if m else ""
        pos = f.GetPosition()
        parts.append(dict(
            ref=ref, value=p["value"], group=p["group"], kind=kind, art=art, how=how, orient=orient,
            role=TEXT[ref][0], why=TEXT[ref][1], spec=spec_text, lcsc=lcsc,
            note=(spec["备注"] if spec else ""), nets=nets, x=mm(pos.x), y=mm(pos.y),
            bx=mm(box.GetLeft()), by=mm(box.GetTop()), bw=mm(box.GetWidth()), bh=mm(box.GetHeight()),
            back=p.get("side") == "B", pads=pads,
        ))
    missing_nets = used_nets - set(NET_NAMES)
    if missing_nets:
        errors.append("缺网络白话名: %s" % sorted(missing_nets))
    if errors:
        print("\n".join(errors))
        sys.exit(1)

    tracks = []
    for t in board.GetTracks():
        if t.Type() == pcbnew.PCB_TRACE_T and t.GetLayer() == pcbnew.F_Cu:
            a, b = t.GetStart(), t.GetEnd()
            tracks.append([mm(a.x), mm(a.y), mm(b.x), mm(b.y), mm(t.GetWidth())])
    bb = board.GetBoardEdgesBoundingBox()
    outline = dict(x=mm(bb.GetLeft()), y=mm(bb.GetTop()), w=mm(bb.GetWidth()), h=mm(bb.GetHeight()))
    data = dict(parts=parts, tracks=tracks, outline=outline, nets=NET_NAMES,
                groups={k: dict(title=v[0], text=v[1]) for k, v in GROUPS.items()})
    # 给 AIMech 的元件说明：放在板子旁边，导入 PCB 时一起读进去，点元件就能看到和这个页面一样的说明。
    notes = dict(
        parts={p["ref"]: {k: p[k] for k in ("value", "kind", "group", "role", "why", "how", "orient", "spec", "lcsc")}
               for p in parts},
        nets=NET_NAMES,
        groups={k: dict(title=v[0], text=v[1]) for k, v in GROUPS.items()},
    )
    with open(NOTES, "w", encoding="utf-8") as f:
        json.dump(notes, f, ensure_ascii=False, indent=1, sort_keys=True)
        f.write("\n")
    with open(TEMPLATE, encoding="utf-8") as f:
        html = f.read()
    html = html.replace("/*DATA*/null", json.dumps(data, ensure_ascii=False, separators=(",", ":")))
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(html)
    print("元件 %d 个，走线 %d 段，页面 %d KB" % (len(parts), len(tracks), len(html.encode()) // 1024))
    print("板框", outline)
    print("加热台元件 %d 个" % sum(p["how"] == "加热台" for p in parts))


if __name__ == "__main__":
    main()
