"""Writes the launcher icon and the Quick Settings tile: the petal wheel of lib/app/widgets/petal_wheel.dart.

    python tool/icon.py      (needs Pillow; run it from the app's folder)

A vector for Android 8 and later, which cuts its own shape, and PNGs for older versions.
The tile is a vector in one colour, which Android tints.
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

RES = Path("android/app/src/main/res")
BACKGROUND = "#12141A"
COLORS = ["#11EACB", "#0CCEE4", "#5FC2FF", "#8BAAFF", "#BA98FE", "#E882E5",
          "#FE8FB7", "#FE796B", "#FF9C47", "#F9C206", "#C1D93D", "#6FE986"]
LONG, SHORT, INNER, GAP = 172, 126, 64, 2.2
RADII = [SHORT if pitch in (1, 3, 6, 8, 10) else LONG for pitch in range(12)]


def corners(pitch, radius, gap=GAP):
    """(radius, angle) of the petal's corners around the centre: inner, outer, outer, inner."""
    a = math.radians(pitch * 30 - 105)
    b = a + math.pi / 6
    return [(INNER, a + gap / INNER), (radius, a + gap / radius), (radius, b - gap / radius), (INNER, b - gap / INNER)]


def petals(colors, gap=GAP):
    paths = []
    for pitch, radius in enumerate(RADII):
        p = [f"{r * math.cos(t):.1f},{r * math.sin(t):.1f}" for r, t in corners(pitch, radius, gap)]
        data = f"M{p[0]}L{p[1]}A{radius},{radius} 0 0 1 {p[2]}L{p[3]}A{INNER},{INNER} 0 0 0 {p[0]}Z"
        paths.append(f'        <path android:fillColor="{colors[pitch]}" android:pathData="{data}" />')
    return paths


def vector():
    paths = petals(COLORS)
    scale = 32.5 / LONG  # inside the 66 dp circle that every launcher shows
    return "\n".join([
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Written by tool/icon.py. -->",
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
        '    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">',
        f'    <group android:translateX="54" android:translateY="54" android:scaleX="{scale:.4f}" android:scaleY="{scale:.4f}">',
        *paths, "    </group>", "</vector>", ""])


def tile():
    # At 24 dp the launcher's gaps would close up, so they are wider here.
    paths = petals(["#FFFFFFFF"] * 12, gap=10)
    scale = 11 / LONG
    return "\n".join([
        '<?xml version="1.0" encoding="utf-8"?>',
        "<!-- Written by tool/icon.py. -->",
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
        '    android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">',
        f'    <group android:translateX="12" android:translateY="12" android:scaleX="{scale:.4f}" android:scaleY="{scale:.4f}">',
        *paths, "    </group>", "</vector>", ""])


def picture(size):
    big = size * 8
    image = Image.new("RGBA", (big, big))
    draw = ImageDraw.Draw(image)
    edge = big * 0.04
    draw.rounded_rectangle([edge, edge, big - edge, big - edge], radius=big * 0.2, fill=BACKGROUND)
    scale = big * 0.39 / LONG

    def arc(radius, start, end):
        return [(big / 2 + scale * radius * math.cos(start + (end - start) * i / 24),
                 big / 2 + scale * radius * math.sin(start + (end - start) * i / 24)) for i in range(25)]

    for pitch, radius in enumerate(RADII):
        c = corners(pitch, radius)
        draw.polygon(arc(radius, c[1][1], c[2][1]) + arc(INNER, c[3][1], c[0][1]), fill=COLORS[pitch])
    return image.resize((size, size), Image.LANCZOS)


for folder, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    picture(size).save(RES / f"mipmap-{folder}" / "ic_launcher.png")
(RES / "drawable" / "ic_launcher_foreground.xml").write_text(vector(), encoding="utf-8", newline="\n")
(RES / "drawable" / "ic_tile.xml").write_text(tile(), encoding="utf-8", newline="\n")
