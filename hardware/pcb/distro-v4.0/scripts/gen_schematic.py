"""根据 design.py 生成 KiCad 原理图（标签连接风格：每个引脚引出一小段导线加网络标签）。

用法：python3 scripts/gen_schematic.py
"""
import math
import os

import design
from kicad_common import KICAD_DIR, PROJECT, symbol_bbox, symbol_pins, symbol_text, uid

GRID = 2.54
STUB = 2.54  # 引脚到标签的导线长度
ROOT_UUID = uid("root")


def snap(v):
    return round(v / GRID) * GRID


def q(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') + '"'


def fmt(v):
    return f"{v:.4f}".rstrip("0").rstrip(".")


out_items = []
lib_ids = set()


def add_label(net, x, y, outward):
    """outward: 导线伸出方向 (dx, dy)，schematic 坐标（y 向下）。"""
    dx, dy = outward
    ex, ey = x + dx * STUB, y + dy * STUB
    out_items.append(
        f'\t(wire (pts (xy {fmt(x)} {fmt(y)}) (xy {fmt(ex)} {fmt(ey)}))'
        f' (stroke (width 0) (type default)) (uuid {q(uid("w", net, x, y))}))')
    if dx < 0:
        ang, just = 180, "right bottom"
    elif dx > 0:
        ang, just = 0, "left bottom"
    elif dy < 0:
        ang, just = 90, "left bottom"
    else:
        ang, just = 270, "right bottom"
    # 用全局标签：网络名不带 "/" 前缀，和 PCB 里的网络名完全一致
    out_items.append(
        f'\t(global_label {q(net)} (shape passive) (at {fmt(ex)} {fmt(ey)} {ang}) (fields_autoplaced yes)'
        f' (effects (font (size 1.27 1.27)) (justify {just.split()[0]})) (uuid {q(uid("l", net, ex, ey))})'
        f' (property "Intersheetrefs" "${{INTERSHEET_REFS}}" (at {fmt(ex)} {fmt(ey)} 0)'
        f' (effects (font (size 1.27 1.27)) (hide yes))))')


def add_nc(x, y):
    out_items.append(f'\t(no_connect (at {fmt(x)} {fmt(y)}) (uuid {q(uid("nc", x, y))}))')


def outward_of(angle):
    # 库里 pin 的角度是“从连接点指向器件本体”的方向；向外 = 反方向。库 y 向上，原理图 y 向下。
    a = int(round(angle)) % 360
    return {0: (-1, 0), 180: (1, 0), 90: (0, 1), 270: (0, -1)}[a]


def place_symbol(ref, lib_id, value, footprint, pins, x, y, lcsc="", note="", in_bom=True):
    lib_ids.add(lib_id)
    x, y = snap(x), snap(y)
    bb = symbol_bbox(lib_id)
    top, bottom = y - bb[3], y - bb[1]
    is_power = ref.startswith("#")
    hide_ref = " (hide yes)" if is_power else ""
    props = [
        ("Reference", ref, x, top - 1.5, hide_ref),
        ("Value", value, x, bottom + 2.2, ""),
        ("Footprint", footprint, x, bottom + 4.5, " (hide yes)"),
        ("Datasheet", "", x, bottom + 4.5, " (hide yes)"),
        ("Description", "", x, bottom + 4.5, " (hide yes)"),
    ]
    if lcsc:
        props.append(("LCSC", lcsc, x, bottom + 4.5, " (hide yes)"))
    if note:
        props.append(("Note", note, x, bottom + 4.5, " (hide yes)"))
    lines = [f'\t(symbol (lib_id {q(lib_id)}) (at {fmt(x)} {fmt(y)} 0) (unit 1)'
             f' (exclude_from_sim no) (in_bom {"yes" if in_bom else "no"}) (on_board {"no" if is_power else "yes"})'
             f' (dnp no) (fields_autoplaced yes) (uuid {q(uid("sym", ref))})']
    for name, val, px, py, hide in props:
        lines.append(f'\t\t(property {q(name)} {q(val)} (at {fmt(px)} {fmt(py)} 0){hide}'
                     f' (effects (font (size 1.27 1.27))))')
    sp = symbol_pins(lib_id)
    for num in sp:
        lines.append(f'\t\t(pin {q(num)} (uuid {q(uid("pin", ref, num))}))')
    lines.append(f'\t\t(instances (project {q(PROJECT)} (path {q("/" + ROOT_UUID)}'
                 f' (reference {q(ref)}) (unit 1))))')
    lines.append("\t)")
    out_items.append("\n".join(lines))
    # 引脚标签
    for num, (px, py, ang) in sp.items():
        sx, sy = x + px, y - py
        if num not in pins and not is_power:
            raise KeyError(f"{ref} 引脚 {num} 未在 design.py 中定义")
        net = pins.get(num)
        if net:
            add_label(net, sx, sy, outward_of(ang))
        else:
            add_nc(sx, sy)


def cell_size(p):
    bb = symbol_bbox(p["lib_id"])
    longest = max([len(n or "") for n in p["pins"].values()] + [4])
    label = STUB + longest * 0.85 + 2
    sp = symbol_pins(p["lib_id"])
    has_lr = any(int(a) % 180 == 0 for _, _, a in sp.values())
    has_ud = any(int(a) % 180 == 90 for _, _, a in sp.values())
    w = (bb[2] - bb[0]) + (2 * label if has_lr else 8) + 6
    h = (bb[3] - bb[1]) + (2 * label if has_ud else 0) + 10
    return w, h, bb


def text(s, x, y, size=1.27, bold=False):
    b = " (bold yes)" if bold else ""
    out_items.append(f'\t(text {q(s)} (exclude_from_sim no) (at {fmt(x)} {fmt(y)} 0)'
                     f' (effects (font (size {size} {size}){b}) (justify left bottom)) (uuid {q(uid("t", s, x, y))}))')


def rect(x1, y1, x2, y2):
    out_items.append(f'\t(rectangle (start {fmt(x1)} {fmt(y1)}) (end {fmt(x2)} {fmt(y2)})'
                     f' (stroke (width 0.3) (type dash)) (fill (type none)) (uuid {q(uid("r", x1, y1))}))')


def layout():
    groups = {}
    for p in design.PARTS:
        groups.setdefault(p["group"], []).append(p)
    columns = [["usb", "mux"], ["buck5", "buck3"], ["mcu", "conn"], ["servo", "mech"]]
    col_w = [150, 150, 150, 150]
    x0 = 20
    max_y = 0
    for col, width in zip(columns, col_w):
        y = 30
        for g in col:
            parts = groups[g]
            gx, gy = x0, y
            text(design.GROUP_TITLES[g], gx + 2, gy + 6, size=3, bold=True)
            for i, line in enumerate(design.GROUP_NOTES.get(g, [])):
                text(line, gx + 2, gy + 11 + i * 4, size=2)
            nl = len(design.GROUP_NOTES.get(g, []))
            cx, cy, row_h = gx + 4, gy + 12 + nl * 4, 0
            for p in parts:
                w, h, bb = cell_size(p)
                if cx + w > gx + width and cx > gx + 4:
                    cx, cy, row_h = gx + 4, cy + row_h, 0
                # 符号原点 = 单元格中心附近
                sx = cx + w / 2 - (bb[0] + bb[2]) / 2
                sy = cy + h / 2 + (bb[1] + bb[3]) / 2
                place_symbol(p["ref"], p["lib_id"], p["value"], p["footprint"], p["pins"],
                             sx, sy, p["lcsc"], p["note"],
                             in_bom=not p["lib_id"].startswith("Mechanical:"))
                cx += w
                row_h = max(row_h, h)
            gh = cy + row_h - gy + 4
            rect(gx, gy, gx + width, gy + gh)
            y += gh + 12
        max_y = max(max_y, y)
        x0 += width + 12
    # PWR_FLAG 区域
    fx, fy = 20, max_y + 10
    text("PWR_FLAG：告诉 ERC 这些电源网络由外部/稳压器供电", fx, fy, size=2)
    for i, net in enumerate(design.POWER_FLAGS):
        place_symbol(f"#FLG{i + 1:02d}", "power:PWR_FLAG", "PWR_FLAG", "", {"1": net},
                     fx + 10 + i * 28, fy + 12, in_bom=False)
    return x0, fy + 30


def main():
    w, h = layout()
    paper = "A0" if (w > 841 or h > 594) else "A1"
    head = [
        "(kicad_sch",
        "\t(version 20250114)",
        '\t(generator "sesame_gen")',
        '\t(generator_version "9.0")',
        f"\t(uuid {q(ROOT_UUID)})",
        f'\t(paper "{paper}")',
        "\t(title_block",
        '\t\t(title "Sesame Distro Board")',
        '\t\t(rev "V4.0")',
        '\t\t(comment 1 "ESP32-S3-WROOM-1, PCA9685 + 10 servo headers, USB-C PD 12V / 2S battery power path, 5.76V servo buck, 3.3V buck")',
        '\t\t(comment 2 "由 scripts/gen_schematic.py 生成；改连接请改 scripts/design.py")',
        "\t)",
        "\t(lib_symbols",
    ]
    for lid in sorted(lib_ids):
        head.append("\t\t" + symbol_text(lid).replace("\n", "\n\t\t"))
    head.append("\t)")
    tail = ['\t(sheet_instances (path "/" (page "1")))', "\t(embedded_fonts no)", ")"]
    path = os.path.join(KICAD_DIR, PROJECT + ".kicad_sch")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(head + out_items + tail) + "\n")
    print("wrote", path, "paper", paper, f"extent {w:.0f}x{h:.0f}mm")


if __name__ == "__main__":
    main()
