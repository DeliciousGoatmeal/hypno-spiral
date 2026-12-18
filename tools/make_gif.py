#!/usr/bin/env python3
"""Render media/hypno-spiral.gif: one full turn of the drone spiral, which loops seamlessly.

The spiral is built as a polygon with the same maths as the app's shader.
Needs Pillow:   pip install pillow && python tools/make_gif.py
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
WIDTH, HEIGHT, SS = 800, 450, 3          # output size, supersampling for smooth edges
FPS, SECONDS = 20, 5                     # one turn every 5 seconds, same as the app

# drone: a round spiral warped wide, with outer rings growing taller
# toward the sides (bow-tie). Stripes are filled so they warp too.
DRONE_STRETCH = 2.3    # horizontal stretch
DRONE_BOW = 0.9        # how much rings grow taller toward the sides
DRONE_TURNS_V = 8.0    # turns from center to top edge
DRONE_BAND = 0.42      # fraction of each turn that is stripe
DRONE_WOBBLE = 1.0     # 0 = rigid; 1 = default wobble; 1.5 = strong

# Wobble, all timed to the spin angle so one turn is a seamless loop:
WOBBLE_BOW = 0.30      # bow-tie bulge breathes +/- 30%
WOBBLE_STRETCH = 0.06  # width breathes +/- 6%
WOBBLE_RIPPLE = 0.25   # ripple height, as a fraction of ring spacing
TWO_PI = 2 * math.pi


def drone_polygon(w, h, angle, wobble=DRONE_WOBBLE):
    """Spiral stripe as one closed polygon, centered on 0,0."""
    p = (h / 2) / DRONE_TURNS_V
    half_w, half_h = w / 2, h / 2
    stretch = DRONE_STRETCH * (1 + WOBBLE_STRETCH * wobble * math.sin(angle + 1.3))
    bow = DRONE_BOW * (1 + WOBBLE_BOW * wobble * math.sin(angle))
    ripple = WOBBLE_RIPPLE * wobble * p

    def warp(r, phi):
        x = stretch * r * math.cos(phi)
        y = r * math.sin(phi)
        y *= 1 + bow * (x / half_w) ** 2
        nx, ny = x / half_w, y / half_h
        t = min(math.hypot(x, y) / (2.5 * p), 1.0)
        offset = ripple * t * t * (3 - 2 * t)
        return (x + offset * math.sin(3 * ny - 2 * angle + 0.7),
                y + offset * math.sin(3 * nx + 2 * angle))

    r_max = math.hypot(half_w / stretch, h / 2) + 3 * p
    edge_a, edge_b = [], []
    psi = 0.0
    while True:
        r = p * psi / TWO_PI
        phi = psi + angle
        edge_a.append(warp(r, phi))
        edge_b.append(warp(r + p * DRONE_BAND, phi))
        if r > r_max:
            break
        psi += min(0.1, 2.0 / max(r, 1))
    return edge_a + edge_b[::-1]


frames = []
for i in range(FPS * SECONDS):
    angle = math.tau * i / (FPS * SECONDS)
    im = Image.new("L", (WIDTH * SS, HEIGHT * SS), 0)          # white on black, the headset default
    pts = drone_polygon(WIDTH * SS, HEIGHT * SS, angle)
    ImageDraw.Draw(im).polygon([(x + WIDTH * SS / 2, y + HEIGHT * SS / 2) for x, y in pts], fill=255)
    im = im.resize((WIDTH, HEIGHT), Image.LANCZOS)
    frames.append(im.point(lambda v: round(v / 17) * 17))      # 16 grey levels keeps the file small

out = ROOT / "media" / "hypno-spiral.gif"
out.parent.mkdir(exist_ok=True)
frames[0].save(out, save_all=True, append_images=frames[1:], duration=1000 // FPS, loop=0, optimize=True)
print(f"{out.name}: {len(frames)} frames, {out.stat().st_size / 1e6:.1f} MB")
