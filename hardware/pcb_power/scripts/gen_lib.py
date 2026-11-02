"""生成成品模块的封装和简化 3D 模型（只用来看位置，不是厂家模型）。模块尺寸是占位值，打板前要按实物改。"""
import os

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


def buck():
    # 原点在模块中心。尺寸来自商品页，焊盘位置各家不同，所以模块不直接落在焊盘上，用短线跳到板上的孔。
    # 背面贴约 2mm 泡棉胶，让开引脚尾巴，所以模型从 z=2 开始。
    body = rect_lines(-14.5, -9, 14.5, 9, "F.SilkS")
    write_fp("Mini560_Outline", body, "Mini560", board_only=True)
    z = 2.0
    b = [(-14.5, -9, z, 14.5, 9, z + 1.0, PCB_BLUE),
         (-4.5, -4.5, z + 1.0, 4.5, 4.5, z + 5.4, GREY),
         (6, -6, z + 1.0, 12, 0, z + 2.4, (0.35, 0.25, 0.15)),
         (7, 2, z + 1.0, 11, 7, z + 1.8, BLACK),
         (-12.5, -7, z + 1.0, -8.5, 7, z + 2.6, (0.35, 0.25, 0.15))]
    for x in (-13.2, 13.2):
        for y in (-6.5, 6.5):
            b.append((x - 0.9, y - 0.9, z + 1.0, x + 0.9, y + 0.9, z + 1.05, GOLD))
    write_model("Mini560", b)
    body = rect_lines(-8.5, -11, 8.5, 11, "F.SilkS")
    write_fp("MP1584_Outline", body, "MP1584", board_only=True)
    b = [(-8.5, -11, z, 8.5, 11, z + 1.0, PCB_GREEN),
         (-3.5, -6, z + 1.0, 3.5, 1, z + 4.0, GREY),
         (-1.2, 3.5, z + 1.0, 1.2, 6, z + 2.0, BLACK),
         (3.5, 6, z + 1.0, 6.5, 8.5, z + 3.5, (0.15, 0.2, 0.6)),
         (-6.5, 7.5, z + 1.0, -3.5, 9.5, z + 2.0, (0.35, 0.25, 0.15))]
    for x in (-7.2, 7.2):
        for y in (-9.8, 9.8):
            b.append((x - 0.8, y - 0.8, z + 1.0, x + 0.8, y + 0.8, z + 1.05, GOLD))
    write_model("MP1584", b)


def charger():
    # 原点在模块中心。25x17mm 是占位尺寸，等选定具体模块后按实物改。
    body = rect_lines(-12.5, -8.5, 12.5, 8.5, "F.SilkS")
    write_fp("IP2326_Module_Outline", body, "IP2326_Module", board_only=True)
    b = [(-12.5, -8.5, 1.0, 12.5, 8.5, 2.0, PCB_GREEN),
         (6.0, -4.5, 2.0, 13.5, 4.5, 5.2, METAL),                              # USB-C
         (-4.5, -3, 2.0, 1, 3, 2.9, BLACK),                                    # IP2326
         (-11, -6.5, 2.0, -5.5, -1, 5.0, GREY),                                # 电感
         (2, -7, 2.0, 5, -5, 2.5, RED),
         (-11, 3, 2.0, -9, 6.5, 2.05, GOLD), (-7.5, 3, 2.0, -5.5, 6.5, 2.05, GOLD)]
    write_model("IP2326_Module", b)


def wire_holes():
    for name, drill, size in (("Wire_D1.0", 1.0, 1.8), ("Wire_D1.4", 1.4, 2.6)):
        write_fp(name, pad(1, 0, 0, drill, size))
    write_fp("MountHole_M2", '  (pad "" np_thru_hole circle (at 0 0) (size 2.2 2.2) (drill 2.2) (layers "*.Cu" "*.Mask"))\n')


if __name__ == "__main__":
    os.makedirs(FP_DIR, exist_ok=True)
    os.makedirs(MODEL_DIR, exist_ok=True)
    supermini()
    buck()
    charger()
    wire_holes()
    print("lib ok")
