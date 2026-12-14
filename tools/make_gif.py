#!/usr/bin/env python3
"""Render media/hypno-spiral.gif: one full turn of the drone spiral, which loops seamlessly.

Uses the geometry function from the original desktop script, so it needs only Pillow
(not GTK):   pip install pillow && python tools/make_gif.py
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
WIDTH, HEIGHT, SS = 800, 450, 3          # output size, supersampling for smooth edges
FPS, SECONDS = 20, 5                     # one turn every 5 seconds, same as the app

src = (ROOT / "desktop" / "bin" / "hypno-spiral").read_text(encoding="utf-8")
geometry = {"math": math}
exec(src[src.index("DEFAULT_SPEED ="):src.index("class Spiral")], geometry)

frames = []
for i in range(FPS * SECONDS):
    angle = math.tau * i / (FPS * SECONDS)
    im = Image.new("L", (WIDTH * SS, HEIGHT * SS), 0)          # white on black, the headset default
    pts = geometry["drone_polygon"](WIDTH * SS, HEIGHT * SS, angle)
    ImageDraw.Draw(im).polygon([(x + WIDTH * SS / 2, y + HEIGHT * SS / 2) for x, y in pts], fill=255)
    im = im.resize((WIDTH, HEIGHT), Image.LANCZOS)
    frames.append(im.point(lambda v: round(v / 17) * 17))      # 16 grey levels keeps the file small

out = ROOT / "media" / "hypno-spiral.gif"
out.parent.mkdir(exist_ok=True)
frames[0].save(out, save_all=True, append_images=frames[1:], duration=1000 // FPS, loop=0, optimize=True)
print(f"{out.name}: {len(frames)} frames, {out.stat().st_size / 1e6:.1f} MB")
