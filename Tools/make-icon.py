#!/usr/bin/env python3
"""Draws the Local Model Chat app icon (1024x1024, light and dark) into the asset catalog.

    python3 Tools/make-icon.py

Needs Pillow (pip install pillow). iOS masks the square to its own shape, so the art is full-bleed.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
OUT = Path(__file__).resolve().parent.parent / "App/Resources/Assets.xcassets/AppIcon.appiconset"


def gradient(top, bottom):
    image = Image.new("RGB", (SIZE, SIZE))
    draw = ImageDraw.Draw(image)
    for y in range(SIZE):
        t = y / (SIZE - 1)
        draw.line([(0, y), (SIZE, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return image


def bubble(draw, box, fill, tail_left=True):
    x0, y0, x1, y1 = box
    draw.rounded_rectangle(box, radius=(y1 - y0) // 2.4, fill=fill)
    if tail_left:
        draw.polygon([(x0 + 70, y1 - 60), (x0 + 10, y1 + 70), (x0 + 190, y1 - 30)], fill=fill)
    else:
        draw.polygon([(x1 - 70, y1 - 60), (x1 - 10, y1 + 70), (x1 - 190, y1 - 30)], fill=fill)


def make(dark):
    background = gradient((14, 20, 38), (28, 40, 82)) if dark else gradient((40, 122, 246), (92, 64, 222))
    layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    # Back bubble (the model), front bubble (you).
    back = (150, 210, 760, 600)
    front = (330, 470, 880, 790)
    shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((front[0], front[1] + 24, front[2], front[3] + 24), radius=130, fill=(0, 0, 0, 90))
    bubble(draw, back, (255, 255, 255, 235) if not dark else (88, 150, 255, 255), tail_left=True)
    layer = Image.alpha_composite(layer, shadow.filter(ImageFilter.GaussianBlur(28)))
    draw = ImageDraw.Draw(layer)
    bubble(draw, front, (255, 196, 64, 255), tail_left=False)
    # Three "streaming" dots in the front bubble.
    cy = (front[1] + front[3]) // 2
    for i, cx in enumerate((470, 605, 740)):
        r = 46
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(30, 36, 60, 255 - i * 55))
    image = Image.alpha_composite(background.convert("RGBA"), layer).convert("RGB")
    name = "AppIcon-1024-dark.png" if dark else "AppIcon-1024.png"
    image.save(OUT / name)
    print("wrote", OUT / name)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    make(dark=False)
    make(dark=True)
