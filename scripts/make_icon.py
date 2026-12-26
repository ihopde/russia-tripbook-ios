# -*- coding: utf-8 -*-
"""生成 iOS 应用图标 1024x1024（与安卓 APK 同款：深蓝渐变底 + 白字「俄」+ 底部白蓝红三色带）。

用法：python3 scripts/make_icon.py <输出路径.png>
macOS 上默认用系统自带中文字体（PingFang / Hiragino / STHeiti），Windows 上用微软雅黑（仅本地预览）。
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png"
S = 1024

FONTS = [
    "/System/Library/Fonts/PingFang.ttc",
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/Supplemental/Songti.ttc",
    "C:/Windows/Fonts/msyhbd.ttc",
    "C:/Windows/Fonts/msyh.ttc",
]


def pick_font():
    for p in FONTS:
        if os.path.exists(p):
            return p
    raise SystemExit("no Chinese font found; tried: " + ", ".join(FONTS))


def gradient(size, c1, c2):
    img = Image.new("RGB", (size, size), c1)
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x * 0.35 + y * 0.65) / size
            px[x, y] = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))
    return img


def main():
    img = gradient(S, (32, 78, 160), (12, 30, 68)).convert("RGBA")
    d = ImageDraw.Draw(img)
    font = ImageFont.truetype(pick_font(), int(S * 0.43))
    # 字：白色加粗（stroke 加粗），略偏上给三色带留位置
    cx = S / 2
    ty = S * 0.455
    d.text((cx, ty), "俄", font=font, fill=(255, 255, 255, 255), anchor="mm",
           stroke_width=int(S * 0.012), stroke_fill=(255, 255, 255, 255))

    # 三色带：白 / 亮蓝 / 红
    bw = S * 0.34
    bh = S * 0.075
    x0, y0 = cx - bw / 2, S * 0.775 - bh / 2
    cols = [(255, 255, 255, 255), (86, 150, 255, 255), (232, 72, 58, 255)]
    for i, c in enumerate(cols):
        d.rectangle([x0, y0 + bh / 3 * i, x0 + bw, y0 + bh / 3 * (i + 1) + 1], fill=c)

    # iOS 图标必须不透明、无圆角（系统自己裁圆角）
    out = img.convert("RGB")
    os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
    out.save(OUT, "PNG", optimize=True)
    print("icon saved:", OUT, out.size, os.path.getsize(OUT), "font:", pick_font())


if __name__ == "__main__":
    main()
