#!/usr/bin/env python3
"""Draws the ClipVoice icon and writes Resources/AppIcon.icns.

Original artwork: a clipboard whose lines of text are the bars of a sound wave.
Only needed after changing the drawing; the result is committed, and scripts/build_app.sh copies it.
Needs Pillow (python3 -m pip install pillow). Works on any system.

Usage: scripts/make_icon.py [preview.png]
"""
import io
import struct
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024     # design units
SCALE = 4       # drawn larger, then reduced, for smooth edges
OUTPUT = Path(__file__).resolve().parent.parent / "Resources" / "AppIcon.icns"

BACKGROUND = ((23, 128, 126), (9, 52, 74))      # top, bottom
PAPER = ((255, 253, 247), (232, 238, 236))
CLIP = ((255, 190, 92), (240, 142, 48))
BAR = (12, 74, 92)
BAR_ACCENT = (238, 108, 60)

# Entry types of an .icns file and their sizes in pixels. The two smallest types are left out because
# macOS does not read PNG data in them reliably; it scales "ic11" (16 points at 2x) instead.
ENTRIES = (("ic11", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256),
           ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024))


def rounded(box, radius):
    """A mask with one white rounded rectangle, in design units."""
    mask = Image.new("L", (SIZE * SCALE, SIZE * SCALE), 0)
    ImageDraw.Draw(mask).rounded_rectangle([round(v * SCALE) for v in box], round(radius * SCALE), fill=255)
    return mask


def gradient(colors, top, bottom):
    column = Image.new("RGB", (1, SIZE * SCALE))
    for y in range(SIZE * SCALE):
        part = min(max((y / SCALE - top) / (bottom - top), 0), 1)
        column.putpixel((0, y), tuple(round(a + (b - a) * part) for a, b in zip(*colors)))
    return column.resize((SIZE * SCALE, SIZE * SCALE))


def shadow(image, mask, blur, drop, strength, inside=None):
    """Darkens `image` around `mask`. The blur is done small, because it is wide."""
    small = mask.resize((SIZE, SIZE), Image.BOX).filter(ImageFilter.GaussianBlur(blur))
    moved = Image.new("L", small.size, 0)
    moved.paste(small, (0, drop))
    alpha = moved.point(lambda v: round(v * strength)).resize(mask.size, Image.BILINEAR)
    if inside:
        alpha = ImageChops.multiply(alpha, inside)
    image.alpha_composite(Image.merge("RGBA", [Image.new("L", mask.size, 0)] * 3 + [alpha]))


def draw():
    canvas = Image.new("RGBA", (SIZE * SCALE, SIZE * SCALE), (0, 0, 0, 0))

    # Apple's grid for macOS icons: an 824 body in a 1024 canvas.
    body = rounded((100, 100, 924, 924), 186)
    shadow(canvas, body, 12, 10, 0.30)
    canvas.paste(gradient(BACKGROUND, 100, 924), (0, 0), body)

    paper = rounded((272, 250, 752, 806), 64)
    shadow(canvas, paper, 22, 18, 0.42, inside=body)
    canvas.paste(gradient(PAPER, 250, 806), (0, 0), paper)

    clip = ImageChops.lighter(rounded((392, 206, 632, 312), 36), rounded((452, 164, 572, 270), 60))
    hole = rounded((489, 196, 535, 242), 23)
    clip = ImageChops.subtract(clip, hole)
    shadow(canvas, clip, 8, 7, 0.30, inside=ImageChops.lighter(paper, body))
    canvas.paste(gradient(CLIP, 164, 312), (0, 0), clip)

    # The wave.
    width, gap, middle = 48, 32, 562
    heights = (116, 236, 340, 188, 92)
    left = SIZE / 2 - (len(heights) * width + (len(heights) - 1) * gap) / 2
    for index, height in enumerate(heights):
        x = left + index * (width + gap)
        bar = rounded((x, middle - height / 2, x + width, middle + height / 2), width / 2)
        canvas.paste(BAR_ACCENT if index == 2 else BAR, (0, 0), bar)

    return canvas.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    icon = draw()
    chunks = b""
    for kind, pixels in ENTRIES:
        data = io.BytesIO()
        icon.resize((pixels, pixels), Image.LANCZOS).save(data, "PNG")
        chunks += struct.pack(">4sI", kind.encode(), len(data.getvalue()) + 8) + data.getvalue()
    OUTPUT.write_bytes(struct.pack(">4sI", b"icns", len(chunks) + 8) + chunks)
    print(f"Wrote {OUTPUT}")
    if len(sys.argv) > 1:
        icon.save(sys.argv[1])


if __name__ == "__main__":
    main()
