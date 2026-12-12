#!/usr/bin/env python3
"""Join snapshots into one labelled contact sheet.

    python3 tools/snap/sheet.py out.png cols a.png b.png c.png ...
Labels are the file names (without extension). Needs Pillow."""
import sys
from PIL import Image, ImageDraw

out, cols, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
cell_w = 1920 // cols
cell_h = cell_w * 9 // 16
rows = (len(files) + cols - 1) // cols
sheet = Image.new("RGB", (cell_w * cols, cell_h * rows))
for i, f in enumerate(files):
    im = Image.open(f).convert("RGB").resize((cell_w, cell_h), Image.LANCZOS)
    d = ImageDraw.Draw(im)
    label = f.rsplit("/", 1)[-1].rsplit(".", 1)[0]
    d.rectangle((0, 0, 8 + 6 * len(label), 16), fill=(0, 0, 0))
    d.text((4, 2), label, fill=(255, 255, 255))
    sheet.paste(im, ((i % cols) * cell_w, (i // cols) * cell_h))
sheet.save(out)
