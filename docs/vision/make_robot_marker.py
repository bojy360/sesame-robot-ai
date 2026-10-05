"""Draws docs/vision/aruco-robot-marker-a4.png. Run from the repo root with
opencv-python-headless and pillow installed (uses a macOS system font)."""
import cv2
from PIL import Image, ImageDraw, ImageFont

DPI = 300
mm = lambda v: round(v / 25.4 * DPI)
W, H = 2480, 3508
page = Image.new("L", (W, H), 255)
d = ImageDraw.Draw(page)
font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 50, index=1)
small = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 44, index=1)
d.text((mm(12), mm(10)), "Sesame robot marker - ArUco 4x4_50 ID 10 - print at 100% (black square = 40 mm)", font=font, fill=0)

dictionary = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)
side = mm(40)
marker = Image.fromarray(cv2.aruco.generateImageMarker(dictionary, 10, 600)).resize((side, side), Image.NEAREST)

def place(cx, cy):
    x, y = cx - side // 2, cy - side // 2
    page.paste(marker, (x, y))
    # Cut line one module (40/6 mm) outside the black square.
    m = side // 6
    box = (x - m, y - m, x + side + m, y + side + m)
    for i in range(box[0], box[2], 30):
        d.line((i, box[1], min(i + 15, box[2]), box[1]), fill=120, width=3)
        d.line((i, box[3], min(i + 15, box[2]), box[3]), fill=120, width=3)
    for j in range(box[1], box[3], 30):
        d.line((box[0], j, box[0], min(j + 15, box[3])), fill=120, width=3)
        d.line((box[2], j, box[2], min(j + 15, box[3])), fill=120, width=3)
    # Arrow above the top edge: this edge points to the robot's front.
    ax, ay = cx, box[1] - mm(4)
    d.line((ax, ay, ax, ay - mm(14)), fill=0, width=8)
    d.polygon([(ax, ay - mm(20)), (ax - mm(4), ay - mm(13)), (ax + mm(4), ay - mm(13))], fill=0)
    d.text((ax + mm(6), ay - mm(16)), "FRONT", font=small, fill=0)

place(W // 4 + mm(5), mm(85))
place(3 * W // 4 - mm(5), mm(85))
place(W // 4 + mm(5), mm(175))
place(3 * W // 4 - mm(5), mm(175))

y = mm(245)
d.text((mm(12), y), "Stick one flat on the robot's back, arrow toward the robot's front (camera side).", font=small, fill=0)
d.text((mm(12), y + mm(8)), "Keep the white border. Spare copies are for replacements.", font=small, fill=0)

# 100 mm scale bar.
x0, x1, by = (W - mm(100)) // 2, (W + mm(100)) // 2, mm(275)
d.line((x0, by, x1, by), fill=0, width=6)
d.line((x0, by - 25, x0, by + 25), fill=0, width=6)
d.line((x1, by - 25, x1, by + 25), fill=0, width=6)
d.text(((W - 160) // 2, by - mm(9)), "100 mm", font=small, fill=0)
page.save("docs/vision/aruco-robot-marker-a4.png", dpi=(DPI, DPI), optimize=True)
