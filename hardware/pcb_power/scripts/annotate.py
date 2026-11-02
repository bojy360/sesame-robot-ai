"""给渲染图加中文标注，输出 docs/annotated.png。需要 Pillow 和 macOS 自带字体。"""
import os

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
DOCS = os.path.join(HERE, "..", "docs")
FONT = ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", 25)
FONT_T = ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", 30)
S = 15.07                     # 每 mm 多少像素
X0, Y0 = 900 - 32.5 * S, 500 - 14.5 * S
CROP = (340, 220, 1460, 780)  # 只保留板子附近
W, MARGIN = 1120 + 80, 40
ROW = 44                      # 每行标注的高度
BLUE, INK = (24, 95, 165), (40, 40, 40)

TOP = (
    [("屏幕 / PCA9685 信号线孔", 21, 3.6), ("1000uF 舵机储能", 33.4, 9.7), ("防反接 MOS（唯一贴片）", 44, 3),
     ("7A 保险丝", 46, 7.4), ("电池 XH2.54", 58.5, 3)],
    [("1N5819 隔离二极管", 2.4, 11), ("47uF", 2.6, 20.9), ("电压检测分压", 10, 25), ("S3 SuperMini", 18, 20),
     ("舵机电 V+ V-", 25.8, 27.4), ("CAM+", 36.9, 18.6), ("CAM-", 33.6, 27.4), ("220uF", 32.2, 18.6), ("舵机模块 OUT", 36.3, 22.8),
     ("充电模块 CHG", 43.3, 27.4), ("2S 充电模块", 47, 20), ("开关", 51.3, 27.4), ("USB-C 充电口", 64, 20)],
)
BOTTOM = (
    [("舵机 5V 降压 Mini560", 46.5, 10.2), ("逻辑 5V 降压 MP1584", 15, 12)],
    [("舵机模块 IN（S+ S-）", 59.3, 21), ("开关线孔", 51.3, 27.4), ("逻辑模块 IN（LI+ LI-）", 8.3, 27.4)],
)


def panel(img_path, labels, title, mirror):
    src = Image.open(img_path).convert("RGB").crop(CROP)
    above, below = labels
    h = 60 + ROW * len(above) + src.height + ROW * len(below) + 20
    out = Image.new("RGB", (W, h), (255, 255, 255))
    d = ImageDraw.Draw(out)
    d.text((MARGIN, 8), title, font=FONT_T, fill=INK)
    top = 60 + ROW * len(above)
    out.paste(src, (MARGIN, top))

    def px(x, y):
        if mirror:
            x = 65 - x
        return MARGIN + X0 + x * S - CROP[0], top + Y0 + y * S - CROP[1]

    def callouts(items, upper):
        # 距离板子最近的一行放最靠中间的标注，引线就不会互相压字
        items = sorted(items, key=lambda it: px(it[1], it[2])[0])
        for i, (text, x, y) in enumerate(items):
            bx, by = px(x, y)
            row = i if upper else len(items) - 1 - i
            ty = 60 + ROW * row if upper else top + src.height + ROW * row
            tw = d.textlength(text, font=FONT)
            tx = min(max(MARGIN, bx - tw / 2), W - MARGIN - tw)
            d.line([(bx, by), (bx, ty + (ROW - 8 if upper else 2))], fill=BLUE, width=2)
            d.ellipse([bx - 5, by - 5, bx + 5, by + 5], fill=BLUE)
            d.rectangle([tx - 4, ty, tx + tw + 4, ty + ROW - 8], fill=(255, 255, 255))
            d.text((tx, ty + 3), text, font=FONT, fill=BLUE)

    callouts(above, True)
    callouts(below, False)
    return out


def main():
    a = panel(os.path.join(DOCS, "render-top.png"), TOP, "正面（从上往下看）", False)
    b = panel(os.path.join(DOCS, "render-bottom.png"), BOTTOM, "背面（翻过来看，左右镜像）", True)
    out = Image.new("RGB", (W, a.height + b.height), (255, 255, 255))
    out.paste(a, (0, 0))
    out.paste(b, (0, a.height))
    out.save(os.path.join(DOCS, "annotated.png"))


if __name__ == "__main__":
    main()
