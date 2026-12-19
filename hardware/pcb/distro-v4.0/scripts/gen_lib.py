"""生成 Distro Board V4.0 的本地封装库和符号库。

- 模组、按键封装和 ESP32 / PCA9685 符号直接取自 ../../pcb_ai 的库（与 V3.1 的焊盘一致）。
- 排针用自制的紧凑外框版本：舵机排针间距 2.54mm 并排 10 个，KiCad 自带封装的外框会互相重叠。
- 芯片符号是简单的方框符号，引脚号和封装焊盘号一致。
"""
import os
import re
import shutil

from kicad_common import block_text

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "..", "kicad", "lib")
NICK = "sesame_distro"
FP_DIR = os.path.join(LIB, NICK + ".pretty")
MODEL_DIR = os.path.join(LIB, NICK + ".3dshapes")
AI_LIB = os.path.join(HERE, "..", "..", "..", "pcb_ai", "kicad", "lib")
HDR_MODEL = "${KICAD10_3DMODEL_DIR}/Connector_PinHeader_2.54mm.3dshapes/PinHeader_1x%02d_P2.54mm_Vertical.step"


def line(x1, y1, x2, y2, layer, w=0.05):
    return (f'  (fp_line (start {x1:.3f} {y1:.3f}) (end {x2:.3f} {y2:.3f}) '
            f'(stroke (width {w}) (type solid)) (layer "{layer}"))\n')


def rect(x1, y1, x2, y2, layer, w=0.05):
    return (f'  (fp_rect (start {x1:.3f} {y1:.3f}) (end {x2:.3f} {y2:.3f}) '
            f'(stroke (width {w}) (type solid)) (fill no) (layer "{layer}"))\n')


def tht_pad(num, x, y, drill, size, square=False, sx=None):
    shape = "rect" if square else "circle"
    return (f'  (pad "{num}" thru_hole {shape} (at {x:.3f} {y:.3f}) (size {sx or size} {size}) (drill {drill}) '
            f'(layers "*.Cu" "*.Mask"))\n')


def write_fp(name, body, attr="through_hole", model=None, descr=""):
    with open(os.path.join(FP_DIR, name + ".kicad_mod"), "w", encoding="utf-8") as f:
        f.write(f'(footprint "{name}" (version 20240108) (generator "distro_v4") (layer "F.Cu")\n')
        if descr:
            f.write(f'  (descr "{descr}")\n')
        f.write('  (property "Reference" "REF**" (at 0 -2 0) (layer "F.SilkS") (effects (font (size 0.8 0.8) (thickness 0.12))))\n')
        f.write(f'  (property "Value" "{name}" (at 0 2 0) (layer "F.Fab") (effects (font (size 0.8 0.8) (thickness 0.12))))\n')
        f.write(f'  (attr {attr})\n')
        f.write(body)
        if model:
            f.write(f'  (model "{model}" (offset (xyz 0 0 0)) (scale (xyz 1 1 1)) (rotate (xyz 0 0 0)))\n')
        f.write(")\n")


def header(name, n, pad, half, descr):
    """单排 2.54mm 排针：1 脚在原点，其余沿 +y。half 是外框半宽（自带封装是 1.81）。"""
    body = "".join(tht_pad(i + 1, 0, 2.54 * i, 1.0, pad, square=i == 0) for i in range(n))
    end = 2.54 * (n - 1)
    body += rect(-half, -half, half, end + half, "F.CrtYd")
    body += rect(-1.27, -1.27, 1.27, end + 1.27, "F.Fab", 0.1)
    write_fp(name, body, "through_hole exclude_from_pos_files", HDR_MODEL % n, descr)


def footprints():
    header("ServoHeader_1x03_Dense", 3, 1.6, 1.1, "3 pin servo header, 2.54mm pitch, courtyard trimmed for side by side placement")
    header("PinHeader_1x10_Dense", 10, 1.7, 1.25, "1x10 pin header, 2.54mm pitch, courtyard trimmed")
    # 电源开关焊线孔，尺寸与 V3.1 的 H3 / H4 相同
    body = tht_pad(1, 0, 0, 1.5, 3.0, square=True) + rect(-1.75, -1.75, 1.75, 1.75, "F.CrtYd")
    write_fp("WirePad_3.0x3.0_D1.5", body, "through_hole exclude_from_pos_files", descr="Solder pad for the power switch wire")
    body = ('  (pad "" np_thru_hole circle (at 0 0) (size 2.2 2.2) (drill 2.2) (layers "*.Cu" "*.Mask"))\n'
            '  (fp_circle (center 0 0) (end 1.35 0) (stroke (width 0.05) (type solid)) (fill no) (layer "F.CrtYd"))\n')
    write_fp("MountHole_M2_NPTH", body, "exclude_from_pos_files exclude_from_bom", descr="M2 mounting hole, 2.2mm, not plated")


AI_FOOTPRINTS = ["WIRELM-SMD_ESP32-S3-WROOM-1", "KEY-SMD_L4.0-W3.0-LS4.9-1"]


def copy_ai():
    for fp in AI_FOOTPRINTS:
        text = open(os.path.join(AI_LIB, "sesame.pretty", fp + ".kicad_mod"), encoding="utf-8").read()
        text = text.replace("/lib/sesame.3dshapes/", f"/lib/{NICK}.3dshapes/")
        open(os.path.join(FP_DIR, fp + ".kicad_mod"), "w", encoding="utf-8").write(text)
        shutil.copy(os.path.join(AI_LIB, "sesame.3dshapes", fp + ".wrl"), MODEL_DIR)


def box_symbol(name, ref, left, right, half_w=10.16):
    """left/right: [(号, 名字), ...]，从上往下。"""
    n = max(len(left), len(right))
    h = n * 2.54 / 2 + 1.27
    pin = ('      (pin passive line (at {x} {y} {a}) (length 2.54) (name "{name}" (effects (font (size 1.27 1.27)))) '
           '(number "{num}" (effects (font (size 1.27 1.27)))))\n')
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
    out = '(kicad_symbol_lib (version 20231120) (generator "distro_v4")\n'
    for name in ("ESP32-S3-WROOM-1-N16R8", "PCA9685PW"):
        out += block_text(ai, re.search(r'\(symbol "' + name + '"', ai).start()) + "\n"
    out += box_symbol("TPS54531DDA", "U",
                      [("2", "VIN"), ("3", "EN"), ("4", "SS"), ("6", "COMP"), ("5", "VSENSE")],
                      [("1", "BOOT"), ("8", "PH"), ("7", "GND"), ("9", "EP")])
    out += box_symbol("SY8120B1ABC", "U", [("5", "IN"), ("4", "EN"), ("2", "GND")], [("1", "BS"), ("6", "LX"), ("3", "FB")])
    out += box_symbol("LTC4416EMS", "U",
                      [("9", "V1"), ("10", "G1"), ("2", "E1"), ("1", "H1"), ("3", "GND")],
                      [("7", "V2"), ("6", "G2"), ("4", "E2#"), ("5", "H2#"), ("8", "VS")])
    out += box_symbol("CH224K", "U",
                      [("8", "VBUS"), ("1", "VDD"), ("7", "CC1"), ("6", "CC2"), ("4", "DP"), ("5", "DM")],
                      [("9", "CFG1"), ("2", "CFG2"), ("3", "CFG3"), ("10", "PG"), ("11", "GND")])
    # 1~3 脚源极、4 脚栅极、5 脚（底部大焊盘）漏极，与 KiCad 自带的 NexFET 封装一致
    out += box_symbol("CSD25402Q3A", "Q", [("4", "G")], [("5", "D"), ("1", "S"), ("2", "S"), ("3", "S")], 6.35)
    out += box_symbol("USB_C_16P", "J",
                      [("A4", "VBUS"), ("B9", "VBUS"), ("A9", "VBUS"), ("B4", "VBUS"), ("A5", "CC1"), ("B5", "CC2"),
                       ("A6", "D+"), ("B6", "D+"), ("A7", "D-"), ("B7", "D-")],
                      [("A8", "SBU1"), ("B8", "SBU2"), ("A1", "GND"), ("B12", "GND"), ("A12", "GND"), ("B1", "GND"),
                       ("SH", "SHIELD")])
    out += ")\n"
    open(os.path.join(LIB, NICK + ".kicad_sym"), "w", encoding="utf-8").write(out)


def lib_tables():
    kicad = os.path.join(LIB, "..")
    open(os.path.join(kicad, "fp-lib-table"), "w").write(
        f'(fp_lib_table\n  (version 7)\n  (lib (name "{NICK}")(type "KiCad")(uri "${{KIPRJMOD}}/lib/{NICK}.pretty")(options "")(descr ""))\n)\n')
    open(os.path.join(kicad, "sym-lib-table"), "w").write(
        f'(sym_lib_table\n  (version 7)\n  (lib (name "{NICK}")(type "KiCad")(uri "${{KIPRJMOD}}/lib/{NICK}.kicad_sym")(options "")(descr ""))\n)\n')


if __name__ == "__main__":
    for d in (FP_DIR, MODEL_DIR):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
    footprints()
    copy_ai()
    symbols()
    lib_tables()
    print("lib ok")
