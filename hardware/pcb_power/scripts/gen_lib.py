"""生成电源板的封装、符号和 SuperMini 简化 3D 模型。贴片封装和部分符号直接取自 ../pcb_ai 的库。"""
import os
import re
import shutil

from kicad_common import block_text

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "..", "kicad", "lib")
FP_DIR = os.path.join(LIB, "sesame_power.pretty")
MODEL_DIR = os.path.join(LIB, "sesame_power.3dshapes")

BLACK = (0.04, 0.04, 0.05)
PCB_BLUE = (0.05, 0.16, 0.42)
PCB_GREEN = (0.05, 0.30, 0.16)
GREY = (0.32, 0.32, 0.34)
METAL = (0.42, 0.42, 0.45)
GOLD = (0.85, 0.68, 0.22)
WHITE = (0.6, 0.6, 0.58)
PINK = (0.85, 0.45, 0.48)
RED = (0.8, 0.1, 0.1)


def box(x0, y0, z0, x1, y1, z1, rgb):
    """坐标单位 mm，x 向右、y 向下（和封装坐标一致），z 向上。VRML 里 1 单位 = 2.54mm。"""
    a = [(x, -y, z) for z in (z0, z1) for y in (y0, y1) for x in (x0, x1)]
    pts = ", ".join(f"{p[0] / 2.54:.4f} {p[1] / 2.54:.4f} {p[2] / 2.54:.4f}" for p in a)
    faces = "0,1,3,2,-1,4,6,7,5,-1,0,4,5,1,-1,2,3,7,6,-1,0,2,6,4,-1,1,5,7,3,-1"
    return ("Shape { appearance Appearance { material Material { ambientIntensity 0.4 diffuseColor %.2f %.2f %.2f "
            "specularColor 0.25 0.25 0.25 shininess 0.3 transparency 0 } } geometry IndexedFaceSet { creaseAngle 0.1 "
            "coord Coordinate { point [ %s ] } coordIndex [ %s ] } }\n" % (*rgb, pts, faces))


def write_model(name, boxes):
    with open(os.path.join(MODEL_DIR, name + ".wrl"), "w") as f:
        f.write("#VRML V2.0 utf8\n")
        for b in boxes:
            f.write(box(*b))


def pad(num, x, y, drill, size, square=False):
    shape = "rect" if square else "circle"
    return (f'  (pad "{num}" thru_hole {shape} (at {x:.3f} {y:.3f}) (size {size} {size}) (drill {drill}) '
            f'(layers "*.Cu" "*.Mask"))\n')


def rect_lines(x0, y0, x1, y1, layer):
    return f'  (fp_rect (start {x0} {y0}) (end {x1} {y1}) (stroke (width 0.12) (type solid)) (fill no) (layer "{layer}"))\n'


def write_fp(name, body, model=None, board_only=False):
    with open(os.path.join(FP_DIR, name + ".kicad_mod"), "w") as f:
        f.write(f'(footprint "{name}" (version 20240108) (generator "pcb_power") (layer "F.Cu")\n')
        f.write('  (property "Reference" "REF**" (at 0 -1) (layer "F.SilkS") (effects (font (size 0.8 0.8) (thickness 0.12))))\n')
        f.write(f'  (property "Value" "{name}" (at 0 1) (layer "F.Fab") (effects (font (size 0.8 0.8) (thickness 0.12))))\n')
        f.write('  (attr %s exclude_from_pos_files)\n' % ("board_only" if board_only else "through_hole"))
        f.write(body)
        if model:
            f.write(f'  (model "${{KIPRJMOD}}/lib/sesame_power.3dshapes/{model}.wrl" (at (xyz 0 0 0)) (scale (xyz 1 1 1)) (rotate (xyz 0 0 0)))\n')
        f.write(")\n")


def supermini():
    # 原点在 5V 脚。排距 15.24mm 是从引脚图估算的，打板前必须用卡尺确认。
    body = ""
    for i in range(9):
        body += pad(i + 1, 2.54 * i, 0, 1.0, 1.7, square=i == 0)
    for i in range(9):
        body += pad(i + 10, 2.54 * i, 15.24, 1.0, 1.7)
    body += rect_lines(-1.1, -1.38, 21.42, 16.62, "F.SilkS")
    write_fp("SuperMini_S3_THT", body, "SuperMini_S3")
    b = [(-1.1, -1.38, 2.5, 21.42, 16.62, 3.5, BLACK)]
    for y in (0, 15.24):
        b.append((-1.27, y - 1.25, 0, 21.59, y + 1.25, 2.5, BLACK))           # 排针塑料座
        for i in range(9):
            x = 2.54 * i
            b.append((x - 0.32, y - 0.32, -2.8, x + 0.32, y + 0.32, 4.2, GOLD))
            b.append((x - 0.75, y - 0.75, 3.5, x + 0.75, y + 0.75, 3.56, GOLD))
    b += [(-2.5, 3.2, 3.5, 5.0, 12.0, 6.7, METAL),                             # USB-C
          (6.8, 4.8, 3.5, 7.9, 6.2, 4.4, WHITE), (6.8, 9.0, 3.5, 7.9, 10.4, 4.4, WHITE),  # BOOT / RST
          (8.5, 4.0, 3.5, 15.5, 11.2, 4.3, GREY),                              # ESP32-S3
          (16.5, 12.0, 3.5, 17.9, 13.4, 4.1, WHITE),                           # RGB 灯
          (18.3, 2.8, 3.5, 20.5, 9.6, 4.0, PINK)]                              # 陶瓷天线
    write_model("SuperMini_S3", b)


def wire_holes():
    for name, drill, size in (("Wire_D1.0", 1.0, 1.8), ("Wire_D1.4", 1.4, 2.6)):
        write_fp(name, pad(1, 0, 0, drill, size))
    write_fp("MountHole_M2", '  (pad "" np_thru_hole circle (at 0 0) (size 2.2 2.2) (drill 2.2) (layers "*.Cu" "*.Mask"))\n')


AI_LIB = os.path.join(HERE, "..", "..", "pcb_ai", "kicad", "lib")
AI_FOOTPRINTS = {"VQFN-HR-10_L3.0-W3.0_RPA": "VQFN-HR-10_L3.0-W3.0_RPA",
                 "SOT-23-6_L2.9-W1.6-P0.95-LS2.8-BR": "SOT-23-6_L2.9-W1.6-H1.5-LS2.8-P0.95",
                 "IND-SMD_ASPI-0630LR-R47M-T15": "IND-SMD_ASPI-0630LR-R47M-T15",
                 "IND-SMD_L4.0-W4.0": "IND-SMD_L4.0-W4.0-H1.9",
                 "CAP-SMD_BD6.3-L6.6-W6.6-FD": "CAP-SMD_BD6.3-L6.6-W6.6-FD"}


def copy_ai():
    for fp, model in AI_FOOTPRINTS.items():
        text = open(os.path.join(AI_LIB, "sesame.pretty", fp + ".kicad_mod"), encoding="utf-8").read()
        text = text.replace("/lib/sesame.3dshapes/", "/lib/sesame_power.3dshapes/")
        open(os.path.join(FP_DIR, fp + ".kicad_mod"), "w", encoding="utf-8").write(text)
        shutil.copy(os.path.join(AI_LIB, "sesame.3dshapes", model + ".wrl"), MODEL_DIR)


def box_symbol(name, ref, left, right, half_w=12.7):
    """left/right: [(号, 名字), ...]，从上往下。"""
    n = max(len(left), len(right))
    h = n * 2.54 / 2 + 1.27
    pin = '      (pin passive line (at {x} {y} {a}) (length 2.54) (name "{name}" (effects (font (size 1.27 1.27)))) (number "{num}" (effects (font (size 1.27 1.27)))))\n'
    body = ""
    for side, a, x in ((left, 0, -half_w - 2.54), (right, 180, half_w + 2.54)):
        for i, (num, label) in enumerate(side):
            body += pin.format(x=x, y=round(h - 2.54 * (i + 1), 2), a=a, name=label, num=num)
    return (f'  (symbol "{name}" (in_bom yes) (on_board yes)\n'
            f'    (property "Reference" "{ref}" (at 0 {h + 1.27} 0) (effects (font (size 1.27 1.27))))\n'
            f'    (property "Value" "{name}" (at 0 {-h - 1.27} 0) (effects (font (size 1.27 1.27))))\n'
            f'    (property "Footprint" "" (at 0 0 0) (effects (font (size 1.27 1.27)) (hide yes)))\n'
            f'    (property "Datasheet" "" (at 0 0 0) (effects (font (size 1.27 1.27)) (hide yes)))\n'
            f'    (symbol "{name}_0_1"\n'
            f'      (rectangle (start {-half_w} {h}) (end {half_w} {-h}) (stroke (width 0.254) (type default)) (fill (type background)))\n'
            f'    )\n    (symbol "{name}_1_1"\n{body}    )\n  )\n')


def symbols():
    ai = open(os.path.join(AI_LIB, "sesame.kicad_sym"), encoding="utf-8").read()
    out = '(kicad_symbol_lib (version 20231120) (generator "pcb_power")\n'
    for name in ("AO4407A", "TPS56637RPAR", "AP63200WU-7"):
        out += block_text(ai, re.search(r'\(symbol "' + name + '"', ai).start()) + "\n"
    out += box_symbol("IP2326", "U",
                      [("1", "DM"), ("2", "DP"), ("3", "VSET"), ("4", "NTC"), ("5", "BAT_STAT"), ("6", "LED"),
                       ("7", "TIME_SET"), ("8", "VIN_UVSET"), ("9", "VIN_OVSET"), ("10", "CON_SEL"), ("11", "ISET"),
                       ("12", "EN"), ("25", "EP")],
                      [("13", "VIN"), ("14", "BST"), ("15", "LX"), ("16", "LX"), ("17", "LX"), ("18", "PGND"),
                       ("19", "VSYS"), ("20", "VSYS"), ("21", "VOUT"), ("22", "VOUT"), ("23", "VBATM"), ("24", "VBAT_GND")])
    out += box_symbol("NMOS", "Q", [("1", "G")], [("3", "D"), ("2", "S")], 5.08)
    out += box_symbol("PMOS", "Q", [("1", "G")], [("2", "S"), ("3", "D")], 5.08)
    out += ")\n"
    open(os.path.join(LIB, "sesame_power.kicad_sym"), "w", encoding="utf-8").write(out)


if __name__ == "__main__":
    os.makedirs(FP_DIR, exist_ok=True)
    os.makedirs(MODEL_DIR, exist_ok=True)
    for old in os.listdir(FP_DIR) + os.listdir(MODEL_DIR):
        for d in (FP_DIR, MODEL_DIR):
            if os.path.exists(os.path.join(d, old)):
                os.remove(os.path.join(d, old))
    supermini()
    wire_holes()
    copy_ai()
    symbols()
    print("lib ok")
