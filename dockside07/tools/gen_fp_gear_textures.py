#!/usr/bin/env python3
"""Generate the first-person glove/sleeve gear atlas used by fp_hand_* and fp_arm_*.

The UV layout and camo recipe follow Riposte: Frontline's procedural gear atlas
(MIT, BenDBSS): 1024x1024 atlas with a 768x768 tiled camouflage region, a
256x128 knit glove region and a 256x128 synthetic palm region.  Images are
stored vertically flipped so Godot's top-left UVs match the glTF UVs baked into
the skinned GLBs.

Usage: python3 tools/gen_fp_gear_textures.py
"""
from __future__ import annotations

import math
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "textures"
N = 1024

ATLAS_R = {
    "camo": (0, 0, 768, 768),
    "glove": (0, 768, 256, 128),
    "leath": (0, 896, 256, 128),
    "web": (256, 768, 256, 256),
    "face": (512, 768, 256, 256),
    "misc": (768, 768, 256, 256),
    "art": (768, 384, 256, 384),
}

# Riposte "Assault" palette (sRGB).
CAMO = {
    "base": "#8a8462",
    "soft": ["#9a9070", "#7a7652", "#86805c"],
    "mid": ["#a8987a", "#5f5e4c", "#45453b"],
    "n": [55, 45, 32],
    "branch": ["#34342c"],
}


class Mulberry32:
    def __init__(self, seed: int):
        self.a = seed & 0xFFFFFFFF

    def __call__(self) -> float:
        self.a = (self.a + 0x6D2B79F5) & 0xFFFFFFFF
        t = self.a
        t = ((t ^ (t >> 15)) * (1 | t)) & 0xFFFFFFFF
        t = (t + (((t ^ (t >> 7)) * (61 | t)) & 0xFFFFFFFF)) ^ t
        t &= 0xFFFFFFFF
        return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0


def hex_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


TAU = math.pi * 2.0


def wrap_shape(draw_fn, W: int, H: int, x: float, y: float, rad: float, fn) -> None:
    for dx in (-W, 0, W):
        for dy in (-H, 0, H):
            if x + dx + rad < 0 or x + dx - rad > W or dy + y + rad < 0 or dy + y - rad > H:
                continue
            fn(draw_fn, x + dx, y + dy)


def camo_shape(d: ImageDraw.ImageDraw, x: float, y: float, r: float, R: Mulberry32,
               stretch: float, rot: float, rag: float) -> None:
    n = 24
    ph = [R() * TAU, R() * TAU, R() * TAU]
    am = [0.22 + R() * 0.2, 0.12 + R() * 0.1, 0.06 + R() * 0.05]
    pts = []
    c, s = math.cos(rot), math.sin(rot)
    for k in range(n):
        a = k / n * TAU
        rr = r * (1 + am[0] * math.sin(a * 2 + ph[0]) + am[1] * math.sin(a * 3 + ph[1])
                  + am[2] * math.sin(a * 5 + ph[2])) * (1 - rag * 0.5 + R() * rag)
        lx = math.cos(a) * rr * stretch
        ly = math.sin(a) * rr
        pts.append((x + lx * c - ly * s, y + lx * s + ly * c))

    # Quadratic-smoothed closed outline (same shape as canvas quadraticCurveTo).
    out = []
    for k in range(n):
        p = pts[k]
        q = pts[(k + 1) % n]
        mid = ((p[0] + q[0]) * 0.5, (p[1] + q[1]) * 0.5)
        out.append(mid)
        out.append(p)
    # Use high-resolution polygon; smooth enough at this scale.
    d.polygon(out, fill=d._fill)  # type: ignore[attr-defined]


def camo_facet(d: ImageDraw.ImageDraw, x: float, y: float, r: float, R: Mulberry32,
               stretch: float, rot: float, col) -> None:
    n = 4 + int(R() * 4)
    c, s = math.cos(rot), math.sin(rot)
    a0 = R() * TAU
    pts = []
    for k in range(n):
        a = a0 + (k + (R() - 0.5) * 0.6) / n * TAU
        rr = r * (0.55 + R() * 0.65)
        lx = math.cos(a) * rr * stretch
        ly = math.sin(a) * rr
        pts.append((x + lx * c - ly * s, y + lx * s + ly * c))
    d.polygon(pts, fill=col)


def draw_camo() -> Image.Image:
    W = 768
    phys, ks = 0.34, 0.7
    R = Mulberry32(417)
    pm = W / phys * ks
    area = phys * phys / (ks * ks)
    cam = Image.new("RGB", (W, W), hex_rgb(CAMO["base"]))
    g = ImageDraw.Draw(cam)

    # Soft background washes drawn at low resolution and upscaled through a
    # wrapped 3x3 tile so the pattern tiles seamlessly.
    L = max(16, round(W / 8))
    lo = Image.new("RGB", (L, L), hex_rgb(CAMO["base"]))
    gl = ImageDraw.Draw(lo)
    lpm = L / phys * ks

    def set_fill(d: ImageDraw.ImageDraw, col):
        d._fill = col  # type: ignore[attr-defined]

    for col in CAMO["soft"]:
        set_fill(gl, hex_rgb(col))
        for _ in range(round(area * 60)):
            x = R() * L
            y = R() * L
            r = (0.035 + R() * 0.05) * lpm
            stretch = 0.8 + R() * 1.0
            rot = R() * TAU
            wrap_shape(gl, L, L, x, y, r * 2.4,
                       lambda dd, ax, ay: camo_shape(dd, ax, ay, r, R, stretch, rot, 0.35))

    tiled = Image.new("RGB", (L * 3, L * 3))
    for i in range(3):
        for j in range(3):
            tiled.paste(lo, (i * L, j * L))
    big = tiled.resize((W * 3, W * 3), Image.BICUBIC)
    cam.paste(big.crop((W, W, W * 2, W * 2)), (0, 0))
    g = ImageDraw.Draw(cam)

    # Mid-tone angular facets.
    for i, col in enumerate(CAMO["mid"]):
        rgb = hex_rgb(col)
        for _ in range(round(area * CAMO["n"][i])):
            x = R() * W
            y = R() * W
            r = (0.018 + R() * 0.038) * pm
            wrap_shape(g, W, W, x, y, r * 2.2,
                       lambda dd, ax, ay: camo_facet(dd, ax, ay, r, R,
                                                     1 + R() * 1.1, R() * TAU, rgb))

    for col in CAMO["branch"]:
        rgb = hex_rgb(col)
        for _ in range(round(area * 45)):
            x = R() * W
            y = R() * W
            r = (0.008 + R() * 0.016) * pm
            wrap_shape(g, W, W, x, y, r * 2.2,
                       lambda dd, ax, ay: camo_facet(dd, ax, ay, r, R,
                                                     1.2 + R() * 1.4, R() * TAU, rgb))

    # Subtle woven-cloth modulation (keeps the camo from looking like flat vinyl).
    px = cam.crop((0, 0, W, W))
    src = px.load()
    Rn = Mulberry32(7331)
    for y in range(W):
        for x in range(W):
            r, gg, b = src[x, y]
            weave = (math.sin(x * 1.73) * math.sin(y * 1.73) * 0.045
                     + math.sin((x + y) * 0.61) * 0.02)
            mottle = (math.sin(x * 0.039 + y * 0.017) * math.sin(y * 0.043 - x * 0.011)) * 0.035
            grain = (Rn() - 0.5) * 0.03
            k = 1.0 + weave + mottle + grain
            src[x, y] = (
                max(0, min(255, int(r * k))),
                max(0, min(255, int(gg * k))),
                max(0, min(255, int(b * k))),
            )
    return px


def draw_fabric_tile(w: int, h: int, seed: int, knit: bool) -> Image.Image:
    img = Image.new("RGB", (w, h), (222, 222, 222))
    px = img.load()
    R = Mulberry32(seed)
    for y in range(h):
        for x in range(w):
            if knit:
                v = (math.sin(x * 1.45 + math.sin(y * 0.42) * 0.9) * 0.055
                     + math.sin(y * 1.9 + math.sin(x * 0.31) * 0.5) * 0.045)
                # Knit V-ribs: small vertical columns with alternating highlights.
                col_phase = ((x % 4) / 4.0) * TAU
                v += math.sin(col_phase) * 0.035 * (0.6 + 0.4 * math.sin(y * 0.9))
            else:
                v = (math.sin(x * 0.9 + y * 0.55) * 0.028
                     + math.sin(y * 1.7 - x * 0.4) * 0.022)
            n = (R() - 0.5) * (0.075 if knit else 0.045)
            k = 1.0 + v + n
            c = max(0, min(255, int(222 * k)))
            px[x, y] = (c, c, c)
    d = ImageDraw.Draw(img)
    # Scattered darker fibre streaks / snags.
    for _ in range(900 if knit else 600):
        a = 0.05 + R() * 0.08
        c = int(222 * (1 - a))
        x = int(R() * w)
        y = int(R() * h)
        if knit:
            d.line((x, y, x, min(h - 1, y + 1 + int(R() * 3))), fill=(c, c, c))
        else:
            d.point((x, y), fill=(c, c, c))
    return img


def make_albedo() -> Image.Image:
    atlas = Image.new("RGB", (N, N), (255, 255, 255))
    cam = draw_camo()
    atlas.paste(cam, (0, 0))

    glove = draw_fabric_tile(256, 128, 12, knit=True)
    leath = draw_fabric_tile(256, 128, 37, knit=False)
    atlas.paste(glove, (0, 768))
    atlas.paste(leath, (0, 896))

    # Sangles MOLLE (unused by the FP meshes, kept for completeness of the atlas).
    web = Image.new("RGB", (256, 256), (150, 150, 150))
    wd = ImageDraw.Draw(web)
    for y in range(256):
        if (y % 38) < 25:
            wd.line((0, y, 255, y), fill=(236, 236, 236))
    for y in range(0, 256, 38):
        for x in range(0, 256, 38):
            wd.rectangle((x, y + 2, x + 2, y + 22), fill=(165, 165, 165))
    atlas.paste(web, (256, 768))

    # Rubber / misc tile (vertex-colored), neutral grey.
    atlas.paste(Image.new("RGB", (256, 256), (216, 216, 216)), (768, 768))
    return atlas


# ---------- normal map ----------

def _hash2(ix: int, iy: int, seed: int) -> float:
    n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFFFF) / 0xFFFFFF


def value_noise(x: float, y: float, seed: int) -> float:
    ix = math.floor(x)
    iy = math.floor(y)
    fx = x - ix
    fy = y - iy
    ux = fx * fx * (3 - 2 * fx)
    uy = fy * fy * (3 - 2 * fy)
    a = _hash2(ix, iy, seed)
    b = _hash2(ix + 1, iy, seed)
    c = _hash2(ix, iy + 1, seed)
    d = _hash2(ix + 1, iy + 1, seed)
    return (a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy) * 2.0 - 1.0


def make_normal() -> Image.Image:
    H = [0.0] * (N * N)

    # Camouflage: cross weave + ripstop grid (~5 mm) + soft wrinkles.
    phys = 0.34
    pmm = 768 / (phys * 1000.0)
    rip = max(3, round(5 * pmm))
    for y in range(768):
        yb = y * N
        yw = y / 768.0 * 6.0
        yw2 = y / 768.0 * 13.0
        for x in range(768):
            weave = math.sin(x * 2.1) * math.sin(y * 2.1) * 0.35
            grid = (0.5 if (x % rip) < 1.2 else 0.0) + (0.5 if (y % rip) < 1.2 else 0.0)
            wr = value_noise(x / 768.0 * 6.0, yw, 6) * 4.0 + value_noise(x / 768.0 * 13.0, yw2, 13) * 1.5
            H[yb + x] = weave + grid + wr

    # Knit glove tile.
    for y in range(128):
        yb = (768 + y) * N
        for x in range(256):
            H[yb + x] = (math.sin(x * 1.45 + math.sin(y * 0.42) * 0.6) * 0.16
                         + math.sin(y * 1.9) * 0.14
                         + value_noise(x / 5.0, (768 + y) / 5.0, 21) * 0.18
                         + value_noise(x / 14.0, (768 + y) / 14.0, 6) * 0.45)

    # Synthetic palm/leather tile: fine grain + gentle folds.
    for y in range(128):
        yb = (896 + y) * N
        for x in range(256):
            H[yb + x] = (value_noise(x / 2.2, (896 + y) / 2.2, 3) * 0.40
                         + value_noise(x / 9.0, (896 + y) / 9.0, 8) * 0.55
                         + math.sin(x * 0.21 + value_noise(x / 30.0, (896 + y) / 30.0, 3) * 3.0) * 0.14)

    # Web region.
    for y in range(256):
        yb = (768 + y) * N
        for x in range(256):
            band = (y % 38) < 25
            edge = -0.4 if band and ((y % 38) < 2 or (y % 38) > 22) else 0.0
            stitch = -0.8 if band and (x % 38) < 3 else 0.0
            H[yb + 256 + x] = (1.2 if band else 0.0) + edge + stitch

    k = 0.6
    out = bytearray([128, 128, 255, 255] * (N * N))
    for y in range(N):
        ym = max(0, y - 1) * N
        yp = min(N - 1, y + 1) * N
        yb = y * N
        for x in range(N):
            xm = max(0, x - 1)
            xp = min(N - 1, x + 1)
            hx = H[yb + xp] - H[yb + xm]
            hy = H[yp + x] - H[ym + x]
            nx = -hx * k
            ny = hy * k
            l = math.sqrt(nx * nx + ny * ny + 1.0)
            i = (yb + x) * 4
            out[i] = int((nx / l * 0.5 + 0.5) * 255.0)
            out[i + 1] = int((ny / l * 0.5 + 0.5) * 255.0)
            out[i + 2] = int((1.0 / l * 0.5 + 0.5) * 255.0)
            out[i + 3] = 255
    return Image.frombytes("RGBA", (N, N), bytes(out)).convert("RGB")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    albedo = make_albedo()
    normal = make_normal()
    # Flip vertically: glTF UVs come from Three's v-up atlas coords; Godot
    # samples top-left origin without an extra flip.
    albedo.transpose(Image.FLIP_TOP_BOTTOM).save(OUT / "fp_gear_albedo.png", optimize=True)
    normal.transpose(Image.FLIP_TOP_BOTTOM).save(OUT / "fp_gear_normal.png", optimize=True)
    print("wrote", OUT / "fp_gear_albedo.png", OUT / "fp_gear_normal.png")


if __name__ == "__main__":
    main()
