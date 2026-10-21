"""把板子和元件的占用空间放进原版机身 3D 模型，检查有没有碰到上盖、框架、开关、OLED。

需要 OCP（pip install cadquery-ocp），用普通 Python 3.10+ 运行：
    python fit_check.py
坐标换算来自 hardware/cad/Sesame-ESP32-v122.step：板子左上角在机身坐标 (x=-1.05, z=-12.27)，
板子底面在 y=25.5（框架顶面 y=22.0 + 3.5mm 隔离柱）。
"""
import json
import os
import sys

from OCP.BRepAlgoAPI import BRepAlgoAPI_Common
from OCP.BRepPrimAPI import BRepPrimAPI_MakeBox
from OCP.GProp import GProp_GProps
from OCP.BRepGProp import BRepGProp
from OCP.STEPCAFControl import STEPCAFControl_Reader
from OCP.TCollection import TCollection_ExtendedString
from OCP.TDataStd import TDataStd_Name
from OCP.TDF import TDF_Label
from OCP.TDocStd import TDocStd_Document
from OCP.XCAFDoc import XCAFDoc_DocumentTool
from OCP.collections import Sequence_TDF_Label
from OCP.gp import gp_Pnt

HERE = os.path.dirname(os.path.abspath(__file__))
STEP = os.path.join(HERE, "..", "..", "cad", "Sesame-ESP32-v122.step")
BOXES = os.path.join(HERE, "..", "kicad", "freerouting", "fit_boxes.json")
X0, Z0 = -1.05, -12.27
BOARD_BOTTOM, THICK, TAIL = 25.5, 1.6, 3.0
W, H = 65.0, 29.0
CHECK = {"COMPOUND": "上盖", "Internal-Frame": "内框架", "KCD1-B2-3P-On v1": "船型开关",
         "Display_OLED_0.96_128x64 v5": "OLED"}


def load():
    doc = TDocStd_Document(TCollection_ExtendedString("d"))
    r = STEPCAFControl_Reader()
    r.SetNameMode(True)
    r.ReadFile(STEP)
    r.Transfer(doc)
    st = XCAFDoc_DocumentTool.ShapeTool_s(doc.Main())
    roots = Sequence_TDF_Label()
    st.GetFreeShapes(roots)
    comps = Sequence_TDF_Label()
    st.GetComponents_s(roots.Value(1), comps)
    out = {}
    for i in range(1, comps.Length() + 1):
        c = comps.Value(i)
        rl = TDF_Label()
        st.GetReferredShape_s(c, rl)
        n = TDataStd_Name()
        name = n.Get().ToExtString() if rl.FindAttribute(TDataStd_Name.GetID_s(), n) else "?"
        if name in CHECK:
            out[name] = st.GetShape_s(rl).Moved(st.GetLocation_s(c))
    return out


def box(x1, y1, x2, y2, ylo, yhi):
    # 板子坐标 (x, y) -> 机身坐标 (X=x+X0, Z=y+Z0)，高度方向是机身 Y
    return BRepPrimAPI_MakeBox(gp_Pnt(x1 + X0, ylo, y1 + Z0), gp_Pnt(x2 + X0, yhi, y2 + Z0)).Shape()


def volume(a, b):
    c = BRepAlgoAPI_Common(a, b)
    c.Build()
    p = GProp_GProps()
    BRepGProp.VolumeProperties_s(c.Shape(), p)
    return p.Mass()


def main():
    shapes = load()
    top = BOARD_BOTTOM + THICK
    items = [("板子本体", box(0, 0, W, H, BOARD_BOTTOM, top))]
    for b in json.load(open(BOXES)):
        x1, y1, x2, y2 = b["box"]
        if b["side"] == "T":
            items.append((b["ref"], box(x1, y1, x2, y2, top, top + b["h"])))
            if b["tht"]:
                items.append((b["ref"] + " 背面引脚", box(x1, y1, x2, y2, BOARD_BOTTOM - TAIL, BOARD_BOTTOM)))
        else:
            items.append((b["ref"], box(x1, y1, x2, y2, BOARD_BOTTOM - b["h"], BOARD_BOTTOM)))
    bad = 0
    for ref, s in items:
        for name, label in CHECK.items():
            if name in shapes:
                v = volume(s, shapes[name])
                if v > 0.05:
                    print(f"  干涉：{ref} 碰到 {label}，重叠体积 {v:.1f} mm³")
                    bad += 1
    print("没有干涉" if bad == 0 else f"共 {bad} 处干涉")
    return bad


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
