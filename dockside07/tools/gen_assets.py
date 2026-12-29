#!/usr/bin/env python3
"""Generate the lightweight, game-ready texture set for DOCKSIDE 07.

Sources (all CC0):
  * ambientCG materials cached in $ASSET_CACHE_TEX (default /tmp/opencode/tex)
  * Poly Haven sky, decoded tonemap cached in /tmp/opencode/sky/sky.hdr
Fonts (SIL OFL) are cached in $ASSET_CACHE_FONTS (default /tmp/opencode/fonts).

The output is intentionally small: 512px tiling materials, a 1024px sign atlas,
a 512px alpha decal atlas and a 1024x512 sky. No normal maps are used; the
compatibility renderer gets readable stylized materials with a handful of
draw calls.
"""
from __future__ import annotations

import json
import math
import os
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "textures"
TEX_CACHE = Path(os.environ.get("ASSET_CACHE_TEX", "/tmp/opencode/tex"))
FONT_CACHE = Path(os.environ.get("ASSET_CACHE_FONTS", "/tmp/opencode/fonts"))
SKY_SRC = Path(os.environ.get("ASSET_CACHE_SKY", "/tmp/opencode/sky/sky.hdr"))
OUT.mkdir(parents=True, exist_ok=True)

RNG = np.random.default_rng(7)
random.seed(7)

# Palette ------------------------------------------------------------------
NAVY = (13, 23, 36)
NAVY_2 = (21, 36, 54)
SLATE = (38, 57, 78)
CREAM = (243, 234, 216)
WHITE = (250, 247, 240)
ORANGE = (255, 91, 31)
ORANGE_DARK = (203, 60, 16)
TEAL = (22, 205, 194)
TEAL_DARK = (12, 126, 131)
YELLOW = (255, 196, 46)
RED = (240, 58, 46)
GREEN = (86, 172, 92)
PINK = (255, 72, 138)
MUTED = (156, 176, 194)


def font(name: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(FONT_CACHE / name), size)


BOLD = "BarlowCondensed-Bold.ttf"
SEMI = "BarlowCondensed-SemiBold.ttf"
MED = "BarlowCondensed-Medium.ttf"
RAJ_B = "Rajdhani-Bold.ttf"
RAJ_S = "Rajdhani-SemiBold.ttf"


def load_color(asset_id: str) -> Image.Image:
    folder = TEX_CACHE / asset_id
    candidates = list(folder.glob("*Color.jpg")) + list(folder.glob("*Color.png"))
    if not candidates:
        raise FileNotFoundError(f"Missing ambientCG source for {asset_id} in {folder}")
    return Image.open(candidates[0]).convert("RGB")


def save_jpg(img: Image.Image, name: str, quality: int = 86) -> None:
    img.convert("RGB").save(OUT / name, quality=quality, optimize=True, progressive=False)


def tint_image(gray: np.ndarray, color: tuple[int, int, int], contrast: float = 1.0) -> np.ndarray:
    """Map a 0..1 luminance field onto a tinted color ramp."""
    g = (gray - gray.mean()) * contrast + 0.86
    g = np.clip(g, 0.0, 1.35)
    c = np.array(color, dtype=np.float32) / 255.0
    out = np.clip(g[..., None] * c[None, None, :], 0, 1)
    return (out * 255).astype(np.uint8)


def large_noise(shape: tuple[int, int], seed: int = 1, octaves=(4, 16, 48)) -> np.ndarray:
    rng = np.random.default_rng(seed)
    h, w = shape
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 1.0
    for o in octaves:
        base = rng.random((o, o)).astype(np.float32)
        im = Image.fromarray((base * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
        acc += (np.asarray(im, dtype=np.float32) / 255.0) * amp
        amp *= 0.5
    acc -= acc.min()
    acc /= acc.max() + 1e-6
    return acc


# 1. Tiling materials -------------------------------------------------------
def make_floor():
    src = load_color("Concrete042A").resize((512, 512), Image.LANCZOS)
    arr = np.asarray(src.convert("L"), dtype=np.float32) / 255.0
    arr = np.clip((arr - arr.mean()) * 0.95 + 0.57, 0, 1)
    rgb = tint_image(arr, (188, 179, 163), contrast=0.85).astype(np.float32)
    # Warm sunlight / dusty patches and a couple of large stains.
    noise = large_noise((512, 512), seed=3, octaves=(3, 9, 32))
    rgb *= (0.90 + 0.16 * noise)[..., None]
    stains = Image.new("L", (512, 512), 0)
    sd = ImageDraw.Draw(stains)
    for _ in range(11):
        x, y = random.randint(0, 511), random.randint(0, 511)
        r = random.randint(18, 58)
        sd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=random.randint(12, 36))
    stains = stains.filter(ImageFilter.GaussianBlur(11))
    st = np.asarray(stains, dtype=np.float32) / 255.0
    rgb *= (1.0 - st[..., None] * 0.62)
    img = Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")
    # 2x2 cast concrete slabs; joints wrap seamlessly at the edges.
    for p in (0, 256):
        for off, col in ((0, (60, 55, 48, 150)), (2, (228, 220, 204, 80))):
            x = (p + off) % 512
            d.line([(x - 1, 0), (x - 1, 512)], fill=col, width=2)
            d.line([(x + 1, 0), (x + 1, 512)], fill=col, width=2)
            y = (p + off) % 512
            d.line([(0, y - 1), (512, y - 1)], fill=col, width=2)
            d.line([(0, y + 1), (512, y + 1)], fill=col, width=2)
    # Subtle paint scuffs.
    for _ in range(28):
        x, y = random.randint(0, 511), random.randint(0, 511)
        ln = random.randint(8, 42)
        ang = random.random() * math.pi
        a = random.randint(10, 26)
        d.line([(x, y), (x + math.cos(ang) * ln, y + math.sin(ang) * ln)], fill=(30, 28, 25, a), width=1)
    save_jpg(img, "floor_slab.jpg", 88)


def make_wall():
    src = load_color("Concrete034").resize((512, 512), Image.LANCZOS)
    lum = np.asarray(src.convert("L"), dtype=np.float32) / 255.0
    lum = (lum - lum.mean()) * 0.80 + 0.79
    rgb = tint_image(lum, (212, 200, 179), contrast=0.78).astype(np.float32)
    noise = large_noise((512, 512), seed=9, octaves=(3, 10, 36))
    rgb *= (0.93 + 0.11 * noise)[..., None]
    img = Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")
    # Form-work seams every half tile; wrap seamlessly.
    for y in (0, 256):
        d.line([(0, y), (512, y)], fill=(85, 78, 68, 100), width=3)
        d.line([(0, y + 3), (512, y + 3)], fill=(250, 242, 226, 62), width=1)
    # Soft vertical rain streaks.
    for _ in range(18):
        x = random.randint(0, 511)
        y0 = random.randint(0, 511)
        ln = random.randint(15, 70)
        d.line([(x, y0), (x + random.randint(-3, 3), y0 + ln)], fill=(64, 59, 52, random.randint(8, 22)), width=random.randint(1, 3))
    save_jpg(img, "wall_panel.jpg", 86)


def make_concrete_trim():
    # Painted/reinforced concrete for the central plinth, stairs and cover.
    src = load_color("Concrete042A").resize((512, 512), Image.LANCZOS)
    lum = np.asarray(src.convert("L"), dtype=np.float32) / 255.0
    lum = (lum - lum.mean()) * 0.85 + 0.56
    rgb = tint_image(lum, (148, 153, 156), contrast=0.9).astype(np.float32)
    noise = large_noise((512, 512), seed=21)
    rgb *= (0.90 + 0.14 * noise)[..., None]
    save_jpg(Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8)), "concrete_trim.jpg", 86)


def make_corrugated():
    src = load_color("CorrugatedSteel009").rotate(90, expand=True).resize((512, 512), Image.LANCZOS)
    lum = np.asarray(src.convert("L"), dtype=np.float32) / 255.0
    lum = (lum - lum.mean()) / (lum.std() + 1e-5) * 0.13 + 0.82
    for name, col in (
        ("corrugated_orange.jpg", (222, 96, 40)),
        ("corrugated_teal.jpg", (24, 142, 143)),
        ("corrugated_navy.jpg", (40, 58, 76)),
        ("corrugated_cream.jpg", (214, 200, 172)),
    ):
        rgb = tint_image(np.clip(lum, 0, 1.25), col, contrast=1.0).astype(np.float32)
        noise = large_noise((512, 512), seed=14, octaves=(4, 12, 40))
        rgb *= (0.91 + 0.14 * noise)[..., None]
        # Grime collecting near the bottom third, wraps mid-tile so it tiles vertically.
        yy = np.linspace(0, 1, 512)[:, None]
        rgb *= (1.0 - 0.10 * np.exp(-((yy - 0.5) ** 2) / 0.015))[..., None]
        save_jpg(Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8)), name, 85)


def make_metal_deck():
    src = load_color("MetalPlates006").resize((512, 512), Image.LANCZOS)
    lum = np.asarray(src.convert("L"), dtype=np.float32) / 255.0
    lum = np.clip((lum - lum.mean()) * 1.35 + 0.47, 0, 1)
    rgb = tint_image(lum, (142, 151, 158), contrast=1.0).astype(np.float32)
    noise = large_noise((512, 512), seed=44)
    rgb *= (0.91 + 0.13 * noise)[..., None]
    save_jpg(Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8)), "metal_deck.jpg", 86)


def make_planks():
    src = load_color("Planks037A").resize((512, 512), Image.LANCZOS)
    arr = np.asarray(src, dtype=np.float32) / 255.0
    arr = np.clip((arr - arr.mean(axis=(0, 1))) * 0.95 + np.array([0.60, 0.47, 0.31]), 0, 1)
    # Make sure grain runs in a tile-friendly way; source is already seamless.
    save_jpg(Image.fromarray(np.clip(arr * 255, 0, 255).astype(np.uint8)), "planks.jpg", 86)


def make_hazard():
    w, h, scale = 128, 64, 2
    im = Image.new("RGB", (w * scale, h * scale), (26, 26, 26))
    d = ImageDraw.Draw(im)
    stripe = 32 * scale
    for x in range(-h * scale * 2, w * scale + h * scale * 2, stripe * 2):
        d.polygon([(x, 0), (x + stripe, 0), (x + stripe - h * scale, h * scale), (x - h * scale, h * scale)], fill=(249, 183, 31))
    im = im.resize((w, h), Image.LANCZOS)
    # scuffing
    arr = np.asarray(im, dtype=np.float32)
    n = large_noise((h, w), seed=12, octaves=(5, 16))
    arr *= (0.86 + 0.18 * n)[..., None]
    im = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    im.save(OUT / "hazard_stripe.png", optimize=True)


# 2. Sky -------------------------------------------------------------------
def read_hdr(path: Path) -> np.ndarray:
    data = path.read_bytes()
    pos = 0
    while True:
        e = data.index(b"\n", pos)
        line = data[pos:e]
        pos = e + 1
        if line.strip() == b"":
            break
    e = data.index(b"\n", pos)
    res = data[pos:e].decode()
    pos = e + 1
    parts = res.split()
    h, w = int(parts[1]), int(parts[3])
    rgbe = np.zeros((h, w, 4), dtype=np.uint8)
    for y in range(h):
        # RLE scanline (Poly Haven HDRs use flat/RLE per channel).
        if w >= 8 and w < 32768 and data[pos] == 2 and data[pos + 1] == 2 and (data[pos + 2] & 0x80) == 0:
            pos += 4
            for c in range(4):
                x = 0
                while x < w:
                    n = data[pos]
                    pos += 1
                    if n > 128:
                        n -= 128
                        rgbe[y, x:x + n, c] = data[pos]
                        pos += 1
                    else:
                        rgbe[y, x:x + n, c] = np.frombuffer(data[pos:pos + n], dtype=np.uint8)
                        pos += n
                    x += n
        else:
            rgbe[y] = np.frombuffer(data[pos:pos + w * 4], dtype=np.uint8).reshape(w, 4)
            pos += w * 4
    e = rgbe[..., 3].astype(np.float32)
    scale = np.where(e > 0, np.exp2(e - 136.0), 0).astype(np.float32)
    return rgbe[..., :3].astype(np.float32) * scale[..., None]


def make_sky():
    if not SKY_SRC.exists():
        print("Sky source missing; keeping existing sky.jpg")
        return
    img = read_hdr(SKY_SRC) * 0.80
    # ACES filmic curve then sRGB.
    x = (img * (2.51 * img + 0.03)) / (img * (2.43 * img + 0.59) + 0.14)
    x = np.clip(x, 0, 1)
    srgb = np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055)
    out = (srgb * 255).astype(np.uint8)
    im = Image.fromarray(out).resize((1024, 512), Image.LANCZOS)
    im.save(OUT / "sky.jpg", quality=85, optimize=True, progressive=True)


def make_building_facade():
    """Stylized 2-bay x 2-floor stucco facade; neutral so materials can tint it."""
    S = 2
    W = H = 512
    im = Image.new("RGB", (W * S, H * S), (196, 189, 178))
    d = ImageDraw.Draw(im)
    # subtle stucco mottling
    base = np.asarray(im, dtype=np.float32)
    n = large_noise((H, W), seed=31, octaves=(4, 12, 36))
    n = np.asarray(Image.fromarray((n * 255).astype(np.uint8)).resize((W * S, H * S), Image.BICUBIC), dtype=np.float32) / 255.0
    base *= (0.88 + 0.22 * n)[..., None]
    im = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(im)
    # floor string courses
    for y in (0, 256):
        d.rectangle((0, y * S, W * S, (y + 5) * S), fill=(150, 143, 133))
        d.rectangle((0, (y + 5) * S, W * S, (y + 8) * S), fill=(225, 219, 208))
    # pilasters at bay edges
    for x in (0, 256):
        d.rectangle((x * S, 0, (x + 10) * S, H * S), fill=(170, 163, 152))
        d.rectangle(((x + 10) * S, 0, (x + 13) * S, H * S), fill=(220, 214, 202))
    for row in range(2):
        for col in range(2):
            cx = (col * 256 + 128) * S
            oy = row * 256
            # window recess + frame
            wx, wy = 76 * S, 150 * S
            x0, y0 = cx - wx // 2, (oy + 48) * S
            d.rectangle((x0 - 10 * S, y0 - 10 * S, x0 + wx + 10 * S, y0 + wy + 12 * S), fill=(232, 225, 212))
            d.rectangle((x0 - 6 * S, y0 - 6 * S, x0 + wx + 6 * S, y0 + wy + 8 * S), fill=(52, 49, 46))
            # glass gradient drawn in strips
            for gx in range(0, wx, 4 * S):
                t = gx / wx
                c = (int(24 + 34 * t), int(56 + 46 * t), int(78 + 50 * t))
                d.rectangle((x0 + gx, y0, x0 + min(wx, gx + 4 * S), y0 + wy), fill=c)
            # highlight reflection
            d.polygon([(x0 + 8 * S, y0 + wy - 10 * S), (x0 + 60 * S, y0 + 10 * S), (x0 + 82 * S, y0 + 10 * S), (x0 + 30 * S, y0 + wy - 10 * S)], fill=(120, 165, 184))
            # mullions
            d.rectangle((cx - 4 * S, y0, cx + 4 * S, y0 + wy), fill=(42, 40, 38))
            d.rectangle((x0, y0 + wy // 2 - 4 * S, x0 + wx, y0 + wy // 2 + 4 * S), fill=(42, 40, 38))
            # sill
            d.rectangle((x0 - 18 * S, y0 + wy + 12 * S, x0 + wx + 18 * S, y0 + wy + 24 * S), fill=(160, 151, 139))
            # shutters / awning on some windows
            if (row + col) % 2 == 0:
                aw_y = y0 - 26 * S
                for i, colr in enumerate(((232, 122, 54), (238, 230, 212))):
                    for k in range(4):
                        if (i + k) % 2 == 0:
                            d.rectangle((x0 - 14 * S + (i * 4 + k) * 20 * S, aw_y, x0 - 14 * S + (i * 4 + k + 1) * 20 * S, aw_y + 22 * S), fill=colr)
                d.rectangle((x0 - 20 * S, aw_y + 22 * S, x0 + wx + 26 * S, aw_y + 28 * S), fill=(70, 66, 62))
            else:
                # small AC box under the window
                d.rectangle((x0 + wx - 44 * S, y0 + wy - 28 * S, x0 + wx + 30 * S, y0 + wy + 4 * S), fill=(196, 199, 195))
                for k in range(4):
                    d.line((x0 + wx - 36 * S, y0 + wy - 21 * S + k * 6 * S, x0 + wx + 8 * S, y0 + wy - 21 * S + k * 6 * S), fill=(120, 124, 122), width=2 * S)
    im = im.resize((W, H), Image.LANCZOS)
    im.save(OUT / "building_facade.jpg", quality=86, optimize=True)


# 3. Sign helpers -----------------------------------------------------------
def new_canvas(w: int, h: int, bg=None, scale: int = 2):
    im = Image.new("RGBA", (w * scale, h * scale), (0, 0, 0, 0) if bg is None else (*bg, 255))
    return im, ImageDraw.Draw(im), scale


def finish_canvas(im: Image.Image, scale: int, wear: str | None = None) -> Image.Image:
    """Downsample a 2x supersampled canvas. wear: None | 'stencil'."""
    if wear == "stencil":
        w, h = im.size
        alpha = im.getchannel("A")
        d = ImageDraw.Draw(alpha)
        rng = random.Random(w * 131 + h)
        for _ in range(max(6, (w * h) // 24000)):
            x, y = rng.randint(0, w - 1), rng.randint(0, h - 1)
            ln = rng.randint(4, 22)
            d.line([(x, y), (x + rng.randint(-ln, ln), y + rng.randint(-3, 3))], fill=rng.randint(110, 185), width=rng.randint(1, 2))
        for _ in range(max(3, (w * h) // 52000)):
            x, y = rng.randint(0, w - 1), rng.randint(0, h - 1)
            rx, ry = rng.randint(2, 6), rng.randint(1, 3)
            d.ellipse((x - rx, y - ry, x + rx, y + ry), fill=0)
        im.putalpha(alpha)
    return im.resize((im.width // scale, im.height // scale), Image.LANCZOS)


def fitted(draw: ImageDraw.ImageDraw, text: str, fnt_name: str, max_w: int, max_h: int, fill, xy, anchor="la", stroke=0, stroke_fill=None):
    """Draw text with the largest font size fitting max_w/max_h inside the box."""
    lo, hi = 8, 2000
    best = None
    while lo <= hi:
        mid = (lo + hi) // 2
        f = font(fnt_name, mid)
        bbox = draw.textbbox((0, 0), text, font=f, stroke_width=stroke)
        tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        if tw <= max_w and th <= max_h:
            best = (f, bbox)
            lo = mid + 1
        else:
            hi = mid - 1
    if best is None:
        raise RuntimeError(f"Text does not fit: {text!r}")
    f, bbox = best
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    x, y = xy
    if anchor[0] == "m":
        x -= tw / 2
    elif anchor[0] == "r":
        x -= tw
    if anchor[1] == "m":
        y -= th / 2
    elif anchor[1] == "b":
        y -= th
    x -= bbox[0]
    y -= bbox[1]
    draw.text((x, y), text, font=f, fill=fill, stroke_width=stroke, stroke_fill=stroke_fill)
    return tw, th


def hazard_band(d: ImageDraw.ImageDraw, x0, y0, x1, y1, stripe=None, c1=(249, 183, 31), c2=(20, 24, 30)):
    h = y1 - y0
    stripe = stripe or h
    d.rectangle((x0, y0, x1, y1), fill=c2)
    x = x0 - h
    while x < x1:
        d.polygon([(x, y1), (x + stripe, y1), (x + stripe + h, y0), (x + h, y0)], fill=c1)
        x += stripe * 2


def crosshair(d, cx, cy, r, color, width):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=color, width=width)
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        d.line([(cx + dx * (r - r * 0.34), cy + dy * (r - r * 0.34)), (cx + dx * (r + r * 0.36), cy + dy * (r + r * 0.36))], fill=color, width=width)


# --- individual sign painters ---------------------------------------------
def sign_team_banner(team: str, color, gate: str, num: str):
    W, H = 504, 184
    im, d, s = new_canvas(W, H, NAVY)
    # geometric backdrop (solid tones only; ImageDraw does not alpha-blend on RGBA)
    d.polygon([(0, 0), (318 * s, 0), (268 * s, H * s), (0, H * s)], fill=NAVY_2)
    for i in range(5):
        d.line([(i * 72 * s, H * s), ((i * 72 + 150) * s, 0)], fill=(29, 48, 70), width=5 * s)
    # giant ghost number
    fitted(d, num, BOLD, 156 * s, 152 * s, (27, 44, 64), (426 * s, 98 * s), "mm")
    # team double bar
    d.polygon([(0, 0), (18 * s, 0), (10 * s, H * s), (0, H * s)], fill=color)
    d.polygon([(22 * s, 0), (30 * s, 0), (22 * s, H * s), (14 * s, H * s)], fill=color)
    # header
    d.rectangle((46 * s, 19 * s, 54 * s, 32 * s), fill=color)
    fitted(d, f"SPAWN GATE  //  {gate}", SEMI, 280 * s, 19 * s, color, (62 * s, 25 * s), "lm")
    # main title
    fitted(d, team, BOLD, 322 * s, 92 * s, CREAM, (46 * s, 91 * s), "lm")
    # underline + footer
    d.rectangle((46 * s, 146 * s, 356 * s, 150 * s), fill=color)
    fitted(d, f"STRIKE TEAM {num}  ·  DOCKSIDE 07  ·  1V1 DUEL", SEMI, 368 * s, 17 * s, MUTED, (46 * s, 164 * s), "lm")
    # corner brackets
    for (cx, cy, fx, fy) in ((W - 14, 14, -1, 1), (W - 14, H - 14, -1, -1)):
        d.line([(cx * s, cy * s), ((cx + 28 * fx) * s, cy * s)], fill=CREAM, width=3 * s)
        d.line([(cx * s, cy * s), (cx * s, (cy + 28 * fy) * s)], fill=CREAM, width=3 * s)
    return finish_canvas(im, s)


def sign_pylon_front():
    W, H = 240, 352
    im, d, s = new_canvas(W, H, NAVY)
    hazard_band(d, 0, 0, W * s, 28 * s, stripe=24 * s)
    # panel lines
    d.line([(0, 206 * s), (W * s, 206 * s)], fill=(51, 78, 103), width=2 * s)
    d.line([(0, 256 * s), (W * s, 256 * s)], fill=(51, 78, 103), width=2 * s)
    # header strip
    d.rectangle((14 * s, 42 * s, 96 * s, 48 * s), fill=ORANGE)
    fitted(d, "SECTOR 07", SEMI, 86 * s, 18 * s, MUTED, (226 * s, 45 * s), "rm")
    # big 07 (orange shadow + cream face)
    fitted(d, "07", BOLD, 200 * s, 138 * s, ORANGE_DARK, (126 * s, 130 * s), "mm")
    fitted(d, "07", BOLD, 200 * s, 138 * s, CREAM, (120 * s, 125 * s), "mm")
    # DUEL SECTOR
    fitted(d, "DUEL SECTOR", BOLD, 210 * s, 32 * s, ORANGE, (120 * s, 231 * s), "mm")
    # bottom info
    crosshair(d, 42 * s, 289 * s, 25 * s, TEAL, 4 * s)
    fitted(d, "1V1  //  BLOCK 07", BOLD, 138 * s, 24 * s, CREAM, (80 * s, 276 * s), "lm")
    fitted(d, "DOCKSIDE FOUNDRY", SEMI, 138 * s, 17 * s, MUTED, (80 * s, 302 * s), "lm")
    hazard_band(d, 0, 328 * s, W * s, 352 * s, stripe=22 * s)
    return finish_canvas(im, s)


def sign_pylon_side():
    W, H = 240, 352
    im, d, s = new_canvas(W, H, (11, 95, 101))
    d.polygon([(0, 0), (W * s, 0), (W * s, 44 * s), (0, 100 * s)], fill=(15, 122, 126))
    for i in range(-4, 10):
        d.line([(i * 46 * s, 0), (i * 46 * s + 120 * s, H * s)], fill=(18, 132, 136), width=10 * s)
    # ghost crosshair (subtle lighter teal)
    crosshair(d, W * s / 2, 142 * s, 82 * s, (31, 161, 163), 8 * s)
    # header
    d.rectangle((14 * s, 18 * s, 84 * s, 23 * s), fill=YELLOW)
    fitted(d, "DOCKSIDE 07", BOLD, 180 * s, 26 * s, CREAM, (14 * s, 39 * s), "lm")
    # main
    fitted(d, "1V1", BOLD, 138 * s, 58 * s, YELLOW, (W * s / 2, 106 * s), "mm")
    fitted(d, "DUEL", BOLD, 198 * s, 86 * s, CREAM, (W * s / 2, 172 * s), "mm")
    d.rectangle((20 * s, 223 * s, 76 * s, 228 * s), fill=ORANGE)
    d.rectangle((84 * s, 223 * s, 220 * s, 228 * s), fill=CREAM)
    # bottom band
    d.rectangle((0, 250 * s, W * s, H * s), fill=NAVY)
    fitted(d, "ONLY ONE", BOLD, 190 * s, 30 * s, CREAM, (W * s / 2, 278 * s), "mm")
    fitted(d, "WALKS OUT", BOLD, 190 * s, 30 * s, ORANGE, (W * s / 2, 312 * s), "mm")
    hazard_band(d, 0, 332 * s, W * s, 350 * s, stripe=22 * s)
    return finish_canvas(im, s)


def sign_bodega():
    W, H = 512, 104
    im, d, s = new_canvas(W, H, CREAM)
    d.rectangle((0, 0, W * s, 8 * s), fill=TEAL_DARK)
    d.rectangle((0, (H - 7) * s, W * s, H * s), fill=ORANGE)
    d.rectangle((0, 0, 96 * s, H * s), fill=ORANGE)
    fitted(d, "07", BOLD, 78 * s, 70 * s, CREAM, (48 * s, 50 * s), "mm")
    d.polygon([(96 * s, 0), (110 * s, 0), (92 * s, H * s), (96 * s, H * s)], fill=ORANGE_DARK)
    fitted(d, "BODEGA", BOLD, 220 * s, 58 * s, NAVY, (122 * s, 32 * s), "lm")
    fitted(d, "SUPPLY CO.", SEMI, 110 * s, 21 * s, TEAL_DARK, (350 * s, 32 * s), "lm")
    fitted(d, "COLD DRINKS  ·  RATIONS  ·  OPEN 24H", SEMI, 350 * s, 19 * s, (73, 63, 55), (124 * s, 77 * s), "lm")
    # small sun icon
    cx, cy, r = 474 * s, 76 * s, 11 * s
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=YELLOW)
    return finish_canvas(im, s)


def sign_overlook():
    W, H = 512, 104
    im, d, s = new_canvas(W, H, NAVY)
    d.rectangle((0, 0, W * s, H * s), outline=YELLOW, width=4 * s)
    d.rectangle((8 * s, 8 * s, 108 * s, (H - 8) * s), fill=TEAL_DARK)
    cx = 58 * s
    d.polygon([(cx, 22 * s), (cx + 30 * s, 58 * s), (cx + 11 * s, 58 * s), (cx + 11 * s, 84 * s), (cx - 11 * s, 84 * s), (cx - 11 * s, 58 * s), (cx - 30 * s, 58 * s)], fill=CREAM)
    fitted(d, "OVERLOOK", BOLD, 300 * s, 56 * s, CREAM, (126 * s, 44 * s), "lm")
    d.rectangle((128 * s, 76 * s, 182 * s, 80 * s), fill=ORANGE)
    fitted(d, "UPPER DECK  //  2.6 M", SEMI, 200 * s, 19 * s, YELLOW, (194 * s, 81 * s), "lm")
    for i in range(5):
        d.rectangle(((W - 26 - i * 13) * s, 20 * s, (W - 18 - i * 13) * s, 34 * s), fill=TEAL)
    return finish_canvas(im, s)


def sign_container_logo(title: str, subtitle: str, color=WHITE):
    W, H = 512, 64
    im, d, s = new_canvas(W, H, None)
    tw, _ = fitted(d, title, BOLD, 250 * s, 46 * s, color, (6 * s, 28 * s), "lm")
    x = 6 + tw / s + 26
    # accent slash
    d.line([((x - 13) * s, 11 * s), ((x - 4) * s, 55 * s)], fill=color, width=4 * s)
    max_w = (W - x - 8) * s
    fitted(d, subtitle, BOLD, max_w, 24 * s, color, (x * s, 29 * s), "lm")
    # stencil bridges only through the big title
    alpha = im.getchannel("A")
    ad = ImageDraw.Draw(alpha)
    for bx in range(22, int(6 + tw) - 6, 58):
        ad.rectangle((bx * s, 0, (bx + 5) * s, 34 * s), fill=0)
    im.putalpha(alpha)
    return finish_canvas(im, s, wear="stencil")


def sign_caution():
    W, H = 176, 120
    im, d, s = new_canvas(W, H, (250, 188, 34))
    hazard_band(d, 0, 0, W * s, 12 * s, stripe=12 * s)
    hazard_band(d, 0, (H - 12) * s, W * s, H * s, stripe=12 * s)
    d.rectangle((5 * s, 17 * s, (W - 5) * s, (H - 17) * s), outline=(18, 18, 18), width=3 * s)
    cx = 88 * s
    d.polygon([(cx, 23 * s), (cx + 22 * s, 59 * s), (cx - 22 * s, 59 * s)], fill=(18, 18, 18))
    d.polygon([(cx, 32 * s), (cx + 14 * s, 54 * s), (cx - 14 * s, 54 * s)], fill=(250, 188, 34))
    d.rectangle((cx - 2.6 * s, 38 * s, cx + 2.6 * s, 48 * s), fill=(18, 18, 18))
    d.ellipse((cx - 3.4 * s, 49 * s, cx + 3.4 * s, 56 * s), fill=(18, 18, 18))
    fitted(d, "CAUTION", BOLD, 136 * s, 20 * s, (18, 18, 18), (cx, 72 * s), "mm")
    fitted(d, "LIVE FIRE ZONE", SEMI, 132 * s, 14 * s, (18, 18, 18), (cx, 91 * s), "mm")
    return finish_canvas(im, s)


def sign_arrow(label: str, bg, fg, accent):
    W, H = 216, 96
    im, d, s = new_canvas(W, H, bg)
    d.rectangle((0, 0, 10 * s, H * s), fill=accent)
    fitted(d, label, BOLD, 112 * s, 52 * s, fg, (24 * s, H * s / 2), "lm")
    for i in range(2):
        x = 146 + i * 28
        d.polygon([(x * s, 24 * s), ((x + 20) * s, 48 * s), (x * s, 72 * s), ((x + 11) * s, 72 * s), ((x + 31) * s, 48 * s), ((x + 11) * s, 24 * s)], fill=accent)
    d.rectangle((0, 0, W * s, H * s), outline=NAVY, width=3 * s)
    return finish_canvas(im, s)


def sign_graffiti():
    W, H = 384, 240
    im, d, s = new_canvas(W, H, NAVY)
    # sunburst in two teal tones
    cx, cy = 192 * s, 128 * s
    for i in range(18):
        a0 = i * (2 * math.pi / 18)
        a1 = a0 + (2 * math.pi / 18) * 0.5
        col = (18, 128, 131) if i % 2 == 0 else (12, 86, 94)
        d.polygon([(cx, cy), (cx + math.cos(a0) * 900 * s, cy + math.sin(a0) * 900 * s),
                   (cx + math.cos(a1) * 900 * s, cy + math.sin(a1) * 900 * s)], fill=col)
    # yellow wave at the bottom
    d.polygon([(0, 184 * s), (W * s, 148 * s), (W * s, H * s), (0, H * s)], fill=YELLOW)
    d.polygon([(0, 184 * s), (W * s, 148 * s), (W * s, 158 * s), (0, 194 * s)], fill=ORANGE)
    # halftone dots on yellow
    for gy in range(170, 238, 14):
        for gx in range(10, 380, 14):
            if gy > 200 - gx * 0.06:
                r = 3.0 * s
                d.ellipse((gx * s - r, gy * s - r, gx * s + r, gy * s + r), fill=(222, 160, 26))
    # corner tags
    d.polygon([(0, 0), (128 * s, 0), (0, 124 * s)], fill=PINK)
    d.polygon([(W * s, 0), (W * s, 108 * s), ((W - 112) * s, 0)], fill=ORANGE)
    d.polygon([(0, 0), (86 * s, 0), (0, 84 * s)], fill=(255, 105, 158))
    # dark banner
    d.polygon([(16 * s, 54 * s), (368 * s, 38 * s), (356 * s, 160 * s), (24 * s, 180 * s)], fill=CREAM)
    d.polygon([(22 * s, 60 * s), (362 * s, 44 * s), (351 * s, 153 * s), (30 * s, 172 * s)], fill=NAVY)
    fitted(d, "NO MERCY", BOLD, 304 * s, 76 * s, ORANGE, (200 * s, 114 * s), "mm")
    fitted(d, "NO MERCY", BOLD, 304 * s, 76 * s, CREAM, (193 * s, 108 * s), "mm")
    fitted(d, "DUEL 07  //  DOCKSIDE", BOLD, 256 * s, 23 * s, YELLOW, (192 * s, 149 * s), "mm")
    # paint splats
    for (sx, sy, r, c) in ((42, 40, 10, CREAM), (344, 186, 11, PINK), (352, 62, 8, TEAL), (36, 212, 8, ORANGE_DARK)):
        d.ellipse(((sx - r) * s, (sy - r) * s, (sx + r) * s, (sy + r) * s), fill=c)
    # drips on the yellow band
    for dx in (76, 138, 262, 318):
        d.rounded_rectangle((dx * s, 176 * s, (dx + 6) * s, (204 + (dx % 11)) * s), radius=3 * s, fill=CREAM)
    # thin frame
    d.rectangle((0, 0, W * s - 1, H * s - 1), outline=NAVY, width=6 * s)
    return finish_canvas(im, s)


def capsule_icon(d, x, y, w, h, color, outline=None):
    r = w / 2
    d.rounded_rectangle((x - r, y - h / 2, x + r, y + h / 2), radius=r, fill=color, outline=outline, width=3)


def sign_poster_duel():
    W, H = 192, 240
    im, d, s = new_canvas(W, H, CREAM)
    d.rectangle((0, 0, W * s, 20 * s), fill=ORANGE)
    d.rectangle((0, (H - 20) * s, W * s, H * s), fill=NAVY)
    fitted(d, "OFFICIAL DUEL NOTICE", SEMI, 168 * s, 13 * s, NAVY, (96 * s, 34 * s), "mm")
    fitted(d, "DUEL", BOLD, 100 * s, 42 * s, RED, (64 * s, 66 * s), "mm")
    fitted(d, "1V1", BOLD, 54 * s, 34 * s, TEAL_DARK, (154 * s, 67 * s), "mm")
    # dark diagonal arena band
    d.polygon([(0, 96 * s), (W * s, 88 * s), (W * s, 166 * s), (0, 174 * s)], fill=NAVY)
    # capsule icons facing off
    capsule_icon(d, 56 * s, 132 * s, 30 * s, 62 * s, ORANGE, CREAM)
    capsule_icon(d, 136 * s, 132 * s, 30 * s, 62 * s, TEAL, CREAM)
    d.rectangle((46 * s, 116 * s, 66 * s, 123 * s), fill=NAVY)
    d.rectangle((126 * s, 116 * s, 146 * s, 123 * s), fill=NAVY)
    d.line([(78 * s, 136 * s), (90 * s, 136 * s)], fill=YELLOW, width=3 * s)
    d.line([(102 * s, 136 * s), (114 * s, 136 * s)], fill=YELLOW, width=3 * s)
    d.polygon([(96 * s, 125 * s), (103 * s, 136 * s), (96 * s, 147 * s), (89 * s, 136 * s)], fill=YELLOW)
    fitted(d, "ONLY ONE WALKS OUT", BOLD, 170 * s, 21 * s, NAVY, (96 * s, 190 * s), "mm")
    fitted(d, "DOCKSIDE 07  ·  BLOCK 07", SEMI, 166 * s, 12 * s, MUTED, (96 * s, 224 * s), "mm")
    d.rectangle((0, 22 * s, W * s, 25 * s), fill=NAVY)
    d.rectangle((0, (H - 25) * s, W * s, (H - 22) * s), fill=ORANGE)
    return finish_canvas(im, s)


def sign_open():
    W, H = 160, 64
    im, d, s = new_canvas(W, H, NAVY)
    d.rounded_rectangle((4 * s, 4 * s, (W - 4) * s, (H - 4) * s), radius=8 * s, outline=TEAL, width=3 * s)
    fitted(d, "OPEN · 24H", BOLD, 132 * s, 32 * s, CREAM, (W * s / 2, H * s / 2), "mm")
    return finish_canvas(im, s)


def sign_stencil(team, color):
    W, H = 504, 80
    im, d, s = new_canvas(W, H, None)
    tw, _ = fitted(d, team, BOLD, 260 * s, 58 * s, color, (2 * s, 40 * s), "lm")
    x = 2 + tw / s + 22
    for j in range(2):
        ox = x + j * 34
        d.polygon([(ox * s, 26 * s), ((ox + 22) * s, 39 * s), (ox * s, 52 * s), ((ox + 11) * s, 52 * s), ((ox + 33) * s, 39 * s), ((ox + 11) * s, 26 * s)], fill=color)
    fitted(d, "SPAWN // 1V1 ARENA", SEMI, (W - x - 80) * s, 24 * s, color, ((x + 80) * s, 41 * s), "lm")
    alpha = im.getchannel("A")
    ad = ImageDraw.Draw(alpha)
    for bx in range(28, int(2 + tw) - 6, 62):
        ad.rectangle((bx * s, 0, (bx + 5) * s, 36 * s), fill=0)
    im.putalpha(alpha)
    return finish_canvas(im, s, wear="stencil")


def sign_soda_poster():
    W, H = 240, 160
    im, d, s = new_canvas(W, H, TEAL_DARK)
    cx, cy = 120 * s, 142 * s
    for i in range(24):
        a0 = i * math.pi / 12
        a1 = a0 + math.pi / 24
        col = (20, 156, 152) if i % 2 == 0 else (16, 133, 130)
        d.polygon([(cx, cy), (cx + math.cos(a0) * 500 * s, cy + math.sin(a0) * 500 * s),
                   (cx + math.cos(a1) * 500 * s, cy + math.sin(a1) * 500 * s)], fill=col)
    d.ellipse((18 * s, 76 * s, 222 * s, 280 * s), fill=YELLOW)
    d.rectangle((0, 0, W * s, 28 * s), fill=NAVY)
    fitted(d, "BODEGA 07  //  ICE COLD", SEMI, 212 * s, 17 * s, CREAM, (120 * s, 15 * s), "mm")
    fitted(d, "SODA", BOLD, 138 * s, 54 * s, CREAM, (82 * s, 66 * s), "mm", stroke=4 * s, stroke_fill=NAVY)
    fitted(d, "07", BOLD, 52 * s, 42 * s, ORANGE, (188 * s, 72 * s), "mm", stroke=3 * s, stroke_fill=NAVY)
    fitted(d, "ICE COLD · CRUSHED", BOLD, 196 * s, 22 * s, NAVY, (120 * s, 120 * s), "mm")
    d.rectangle((0, (H - 8) * s, W * s, H * s), fill=ORANGE)
    return finish_canvas(im, s)


def sign_tag():
    W, H = 256, 80
    im, d, s = new_canvas(W, H, None)
    d.rounded_rectangle((3 * s, 7 * s, 252 * s, 73 * s), radius=6 * s, outline=CREAM, width=4 * s)
    d.rectangle((8 * s, 13 * s, 72 * s, 67 * s), fill=ORANGE)
    fitted(d, "07", BOLD, 52 * s, 42 * s, CREAM, (40 * s, 40 * s), "mm")
    fitted(d, "DOCKSIDE", BOLD, 160 * s, 24 * s, CREAM, (82 * s, 29 * s), "lm")
    fitted(d, "DUEL SECTOR  ·  07", SEMI, 160 * s, 13 * s, (220, 208, 190), (82 * s, 56 * s), "lm")
    return finish_canvas(im, s, wear="stencil")


def sign_neon_duel():
    W, H = 240, 80
    im, d, s = new_canvas(W, H, NAVY)
    d.rectangle((0, 0, W * s - 1, H * s - 1), outline=CREAM, width=2 * s)
    fitted(d, "DOCKSIDE", BOLD, 112 * s, 36 * s, ORANGE, (10 * s, 37 * s), "lm")
    fitted(d, "DUEL", BOLD, 92 * s, 36 * s, TEAL, (130 * s, 37 * s), "lm")
    d.rectangle((12 * s, 60 * s, 190 * s, 65 * s), fill=YELLOW)
    return finish_canvas(im, s)


def build_sign_atlas():
    # Fixed, hand-packed layout (all coordinates in pixels at 1x).
    layout_specs = [
        ("alpha_banner", 4, 4, 504, 184, sign_team_banner("ALPHA", ORANGE, "SOUTH", "01")),
        ("bravo_banner", 516, 4, 504, 184, sign_team_banner("BRAVO", TEAL, "NORTH", "02")),
        ("pylon_07", 4, 196, 240, 352, sign_pylon_front()),
        ("pylon_side", 252, 196, 240, 352, sign_pylon_side()),
        ("bodega_sign", 504, 196, 512, 104, sign_bodega()),
        ("overlook_sign", 504, 304, 512, 104, sign_overlook()),
        ("kestrel_logo", 504, 412, 512, 64, sign_container_logo("KESTREL", "LOGISTICS // 07")),
        ("tideline_logo", 504, 480, 512, 64, sign_container_logo("TIDELINE", "PORT AUTH // 07")),
        ("graffiti_mural", 4, 556, 384, 240, sign_graffiti()),
        ("poster_duel", 392, 556, 192, 240, sign_poster_duel()),
        ("arrow_mid", 588, 556, 216, 96, sign_arrow("MID", (11, 95, 101), CREAM, YELLOW)),
        ("arrow_flank", 588, 656, 216, 96, sign_arrow("FLANK", (203, 60, 16), CREAM, YELLOW)),
        ("caution_plate", 808, 556, 176, 120, sign_caution()),
        ("open_24h", 808, 688, 160, 64, sign_open()),
        ("stencil_alpha", 4, 804, 504, 80, sign_stencil("ALPHA", CREAM)),
        ("stencil_bravo", 4, 888, 504, 80, sign_stencil("BRAVO", CREAM)),
        ("soda_poster", 516, 804, 240, 160, sign_soda_poster()),
        ("tag_07", 764, 804, 256, 80, sign_tag()),
        ("neon_duel", 764, 888, 256, 80, sign_neon_duel()),
    ]
    atlas = Image.new("RGBA", (1024, 1024), (13, 23, 36, 255))
    manifest = {}
    for name, x, y, w, h, im in layout_specs:
        if im.size != (w, h):
            im = im.resize((w, h), Image.LANCZOS)
        if x + w > 1024 or y + h > 1024:
            raise RuntimeError(f"Atlas overflow: {name} {x+w}x{y+h}")
        if x < 4 or y < 4:
            raise RuntimeError(f"Atlas margin violation: {name}")
        atlas.paste(im, (x, y))
        manifest[name] = {
            "x": x, "y": y, "w": w, "h": h,
            "uv": [round((x + 0.5) / 1024, 6), round((y + 0.5) / 1024, 6),
                   round((x + w - 0.5) / 1024, 6), round((y + h - 0.5) / 1024, 6)],
        }
    atlas.save(OUT / "signs_atlas.png", optimize=True)
    (OUT / "signs_atlas.json").write_text(json.dumps(manifest, indent=2))


# 4. Floor decal atlas (white + alpha; tinted in the mesh builder) ----------
def build_decals():
    S = 4  # supersample
    atlas = Image.new("RGBA", (512 * S, 512 * S), (0, 0, 0, 0))

    def cell(x, y, w, h):
        return Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0)), ImageDraw.Draw(Image.new("RGBA", (1, 1)))

    def paste(im, x, y):
        atlas.alpha_composite(im, (x * S, y * S))

    W = (255, 255, 255, 255)

    # spawn ring 256x256 at (0,0)
    im = Image.new("RGBA", (256 * S, 256 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c = 128 * S
    d.ellipse((c - 112 * S, c - 112 * S, c + 112 * S, c + 112 * S), outline=W, width=9 * S)
    d.ellipse((c - 88 * S, c - 88 * S, c + 88 * S, c + 88 * S), outline=(255, 255, 255, 190), width=4 * S)
    # broken inner ring
    for a0 in range(0, 360, 60):
        d.arc((c - 62 * S, c - 62 * S, c + 62 * S, c + 62 * S), a0 + 8, a0 + 48, fill=W, width=7 * S)
    # four arrow notches pointing inward
    for ang in (0, 90, 180, 270):
        a = math.radians(ang)
        dx, dy = math.cos(a), math.sin(a)
        px, py = -dy, dx
        r1, r2 = 128, 104
        tipx, tipy = c + dx * (r1 - 38) * S * 112 / 112, c + dy * (r1 - 38) * S
        # chevron pointing center placed on ring
        bx, by = c + dx * 128 * S, c + dy * 128 * S
        mx, my = c + dx * 100 * S, c + dy * 100 * S
        d.polygon([(mx, my), (bx + px * 24 * S, by + py * 24 * S), (bx - px * 24 * S, by - py * 24 * S)], fill=W)
    d.ellipse((c - 16 * S, c - 16 * S, c + 16 * S, c + 16 * S), fill=W)
    paste(im, 0, 0)

    # arrow 128x256 at (256,0) pointed "up" (towards -Z when yaw=0)
    im = Image.new("RGBA", (128 * S, 256 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = 64 * S
    d.polygon([(cx, 18 * S), (116 * S, 100 * S), (80 * S, 100 * S), (48 * S, 100 * S), (12 * S, 100 * S)], fill=W)
    d.rectangle((48 * S, 100 * S, 80 * S, 226 * S), fill=W)
    # cut gaps to suggest painted stencil
    for gy in (142, 176, 208):
        d.rectangle((0, gy * S, 128 * S, (gy + 8) * S), fill=(0, 0, 0, 0))
    # chevron tail
    d.polygon([(cx, 230 * S), (92 * S, 242 * S), (64 * S, 232 * S), (36 * S, 242 * S)], fill=(255, 255, 255, 210))
    paste(im, 256, 0)

    # stencil 07 128x256 at (384,0)
    im = Image.new("RGBA", (128 * S, 256 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    fitted(d, "07", BOLD, 238 * S, 102 * S, W, (128 * S // 2, 70 * S), "mm")
    d.rectangle((10 * S, 132 * S, 118 * S, 142 * S), fill=W)
    fitted(d, "DUEL", BOLD, 120 * S, 42 * S, W, (128 * S // 2, 172 * S), "mm")
    fitted(d, "SECTOR", SEMI, 120 * S, 28 * S, (255, 255, 255, 210), (128 * S // 2, 214 * S), "mm")
    paste(im, 384, 0)

    # DUEL // 1V1 256x128 at (0,256)
    im = Image.new("RGBA", (256 * S, 128 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rectangle((6 * S, 14 * S, 250 * S, 18 * S), fill=W)
    d.rectangle((6 * S, 110 * S, 250 * S, 114 * S), fill=W)
    fitted(d, "DUEL // 1V1", BOLD, 232 * S, 82 * S, W, (128 * S, 64 * S), "mm")
    paste(im, 0, 256)

    # chevrons strip 128x128 at (256,256)
    im = Image.new("RGBA", (128 * S, 128 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for i in range(3):
        y = (22 + i * 32) * S
        d.polygon([(64 * S, y), (108 * S, y + 44 * S), (82 * S, y + 44 * S), (64 * S, y + 22 * S), (46 * S, y + 44 * S), (20 * S, y + 44 * S)], fill=(255, 255, 255, 255 - i * 55))
    paste(im, 256, 256)

    # spawn tick / hazard bars at (384,256) 128x128
    im = Image.new("RGBA", (128 * S, 128 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for i in range(4):
        d.rectangle(((14 + i * 28) * S, 12 * S, (26 + i * 28) * S, 116 * S), fill=W)
    paste(im, 384, 256)

    out = atlas.resize((512, 512), Image.LANCZOS)
    out.save(OUT / "decals_atlas.png", optimize=True)
    manifest = {
        "spawn_ring": [0, 0, 256, 256],
        "arrow": [256, 0, 128, 256],
        "stencil_07": [384, 0, 128, 256],
        "duel_1v1": [0, 256, 256, 128],
        "chevrons": [256, 256, 128, 128],
        "spawn_ticks": [384, 256, 128, 128],
    }
    result = {}
    for k, (x, y, w, h) in manifest.items():
        result[k] = {"x": x, "y": y, "w": w, "h": h,
                     "uv": [round((x + 0.5) / 512, 6), round((y + 0.5) / 512, 6),
                            round((x + w - 0.5) / 512, 6), round((y + h - 0.5) / 512, 6)]}
    (OUT / "decals_atlas.json").write_text(json.dumps(result, indent=2))


def main():
    random.seed(7)
    make_floor()
    make_wall()
    make_concrete_trim()
    make_corrugated()
    make_metal_deck()
    make_planks()
    make_hazard()
    make_building_facade()
    make_sky()
    build_sign_atlas()
    build_decals()
    print("Generated textures:")
    for p in sorted(OUT.glob("*")):
        print(f"  {p.name:24s} {p.stat().st_size/1024:7.1f} KB")


if __name__ == "__main__":
    main()
