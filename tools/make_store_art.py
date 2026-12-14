#!/usr/bin/env python3
"""Draw the Meta Horizon Store artwork into store/, and the app's own icons into godot/.

Needs Pillow:   pip install pillow && python tools/make_store_art.py
Sizes follow https://developers.meta.com/vr/resources/asset-guidelines/
"""
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "store"
FONT = ROOT / "godot" / "fonts" / "Jost.ttf"
SS = 3                      # supersampling for smooth edges
TRACKING = 0.20             # letter spacing, as a share of the type size
TAU = 2 * math.pi


def font(size):
    f = ImageFont.truetype(str(FONT), size)
    f.set_variation_by_axes([500])
    return f


def text_width(text, size):
    f = font(size)
    return sum(f.getlength(c) for c in text) + TRACKING * size * (len(text) - 1)


def size_for_width(text, width):
    return round(100 * width / text_width(text, 100))


def draw_text(draw, x, y, text, size, fill):
    """Tracked capitals, left edge at x, vertically centred on y."""
    f = font(size)
    top, bottom = f.getbbox("H", anchor="ls")[1], 0
    baseline = y - (top + bottom) / 2
    for c in text:
        draw.text((x, baseline), c, font=f, fill=fill, anchor="ls")
        x += f.getlength(c) + TRACKING * size


def spiral(draw, cx, cy, r0, pitch, r_max, stretch=1.0, duty=0.46, taper=0.9, angle=-math.pi / 2, fill=255):
    """One stripe winding outward from radius r0, growing in from a point over `taper` turns."""
    inner, outer = [], []
    psi = 0.0
    while True:
        r = r0 + pitch * psi / TAU
        t = min(1.0, psi / (TAU * taper)) if taper else 1.0
        band = pitch * duty * t * t * (3 - 2 * t)
        c, s = math.cos(psi + angle), math.sin(psi + angle)
        inner.append((cx + stretch * r * c, cy + r * s))
        outer.append((cx + stretch * (r + band) * c, cy + (r + band) * s))
        if r > r_max:
            break
        psi += min(0.05, 6.0 / max(r * stretch, 1))
    draw.polygon(inner + outer[::-1], fill=fill)
    if not taper:                                   # round off the inner end
        half = pitch * duty / 2
        x = cx + stretch * (r0 + half) * math.cos(angle)
        y = cy + (r0 + half) * math.sin(angle)
        draw.ellipse([x - half * stretch, y - half, x + half * stretch, y + half], fill=fill)


def vignette(size, edge):
    """White in the middle, fading to `edge` (0-255) in the corners."""
    ramp = Image.radial_gradient("L").resize(size, Image.BICUBIC)       # 0 at centre, 255 at the corners
    return ramp.point(lambda v: round(255 - (255 - edge) * min(1.0, max(0.0, (v - 70) / 185)) ** 1.2))


def cover(w, h, lines, title_share, stretch, turns, min_pitch=0.055):
    """A spiral with the title in its eye. `turns` is how many stripes fit from the eye to the top edge."""
    W, H = w * SS, h * SS
    size = size_for_width(max(lines, key=len), W * title_share)
    leading = size * 1.34
    block_w = max(text_width(line, size) for line in lines)
    block_h = size * 0.72 + leading * (len(lines) - 1)
    r0 = 1.22 * math.hypot(block_w / 2 / stretch, block_h / 2)
    pitch = max((H / 2 - r0) / turns, H * min_pitch)

    im = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(im)
    spiral(d, W / 2, H / 2, r0, pitch, math.hypot(W / 2 / stretch, H / 2) + pitch, stretch, taper=0)
    im = ImageChops.multiply(im, vignette((W, H), 140))
    d = ImageDraw.Draw(im)
    for i, line in enumerate(lines):
        y = H / 2 + (i - (len(lines) - 1) / 2) * leading
        draw_text(d, (W - text_width(line, size)) / 2, y, line, size, 255)
    return im.resize((w, h), Image.LANCZOS).convert("RGB")


def mark(size, diameter, turns=3.0):
    """The bold little spiral used for the icon and logo, as a coverage mask."""
    big = size * SS
    im = Image.new("L", (big, big), 0)
    r_max = diameter * SS / 2
    duty = 0.54
    pitch = r_max / (turns + duty)
    spiral(ImageDraw.Draw(im), big / 2, big / 2, 0.0, pitch, r_max - pitch * duty, duty=duty, taper=1.0)
    end = math.ceil(turns) * TAU
    # a round cap where the stripe stops
    psi = (r_max - pitch * duty) / pitch * TAU - math.pi / 2
    r_mid = r_max - pitch * duty / 2
    cap = pitch * duty / 2
    x, y = big / 2 + r_mid * math.cos(psi), big / 2 + r_mid * math.sin(psi)
    ImageDraw.Draw(im).ellipse([x - cap, y - cap, x + cap, y + cap], fill=255)
    return im.resize((size, size), Image.LANCZOS)


def icon(size, diameter):
    return mark(size, diameter).convert("RGB")


def layer(size, diameter):
    """Transparent foreground for the spatialized icon."""
    out = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    out.putalpha(mark(size, diameter))
    return out


def logo(height=900):
    text = "HYPNO SPIRAL"
    size = round(height * 0.42)
    mark_d, gap = round(height * 0.86), round(height * 0.34)
    pad = (height - mark_d) // 2
    w = round(pad + mark_d + gap + text_width(text, size) + pad)
    alpha = Image.new("L", (w * SS, height * SS), 0)
    draw_text(ImageDraw.Draw(alpha), (pad + mark_d + gap) * SS, height * SS / 2, text, size * SS, 255)
    alpha = alpha.resize((w, height), Image.LANCZOS)
    alpha.paste(mark(mark_d, mark_d), (pad, pad))
    out = Image.new("RGBA", (w, height), (255, 255, 255, 0))
    out.putalpha(alpha)
    return out


def main():
    OUT.mkdir(exist_ok=True)
    title, stacked = ["HYPNO SPIRAL"], ["HYPNO", "SPIRAL"]
    art = {
        "hero_3000x900.png": cover(3000, 900, title, 0.34, 2.3, 3, 0.08),
        "cover_landscape_2560x1440.png": cover(2560, 1440, title, 0.42, 1.9, 4),
        "cover_square_1440x1440.png": cover(1440, 1440, stacked, 0.40, 1.15, 4),
        "cover_portrait_1008x1440.png": cover(1008, 1440, stacked, 0.52, 1.0, 5),
        "mini_landscape_1080x360.png": cover(1080, 360, title, 0.46, 2.4, 2, 0.095),
        "logo_transparent.png": logo(),
        "icon_512.png": icon(512, 404),
        "icon_background_512.png": Image.new("RGB", (512, 512), (0, 0, 0)),
        "icon_foreground_512.png": layer(512, 372),
        "icon_background_180.png": Image.new("RGB", (180, 180), (0, 0, 0)),
        "icon_foreground_180.png": layer(180, 132),
    }
    for name, im in art.items():
        im.save(OUT / name, optimize=True)
        print(f"store/{name}: {im.width}x{im.height} {im.mode}")
    # the icons built into the app
    icon(512, 404).save(ROOT / "godot" / "icon.png", optimize=True)
    icon(192, 152).save(ROOT / "godot" / "icon_192.png", optimize=True)
    # Android builds its adaptive icon from layers; only the middle two thirds is sure to show
    Image.new("RGB", (432, 432), (0, 0, 0)).save(ROOT / "godot" / "icon_background_432.png", optimize=True)
    layer(432, 244).save(ROOT / "godot" / "icon_foreground_432.png", optimize=True)


if __name__ == "__main__":
    main()
