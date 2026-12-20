#!/usr/bin/env python3
"""Builds the foliage card atlas for the 3D roadside trees (scripts/tree_gen.gd).

Leaves and twigs are cut out of Poly Haven (CC0) leaf sheets and composed into dense, self-shaded
foliage cards: fir branch sprays, broadleaf clumps and feathery fronds. Usage:

    python3 tools/paint_foliage.py <dir with the Poly Haven 1k PNGs>

Needs, from polyhaven.com (Models, 1k PNG):
  fir_tree_01_twig_diff/_alpha, fir_tree_01_bark_diff, island_tree_02_leaves_diff/_alpha,
  jacaranda_tree_leaves_diff
Writes assets/vegetation/trees/foliage.png (2048x2048 RGBA; bark tiles in the 1024px cell at 1024,1024).
Atlas cells (pixels, x y w h) are mirrored in scripts/tree_gen.gd (CELLS).
"""
import math
import os
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage

SRC = sys.argv[1] if len(sys.argv) > 1 else "."
OUT = "assets/vegetation/trees"
os.makedirs(OUT, exist_ok=True)
rng = random.Random(11)

CELLS = {
    "fir0": (0, 0, 1024, 512), "fir1": (0, 512, 1024, 512),
    "broad0": (1024, 0, 512, 512), "broad1": (1536, 0, 512, 512),
    "frond0": (1024, 512, 512, 512), "frond1": (1536, 512, 512, 512),
    "firtop": (0, 1024, 512, 1024), "bush": (512, 1024, 512, 512),
}


def rgba(diff, alpha=None, alpha_ch=0):
    d = Image.open(os.path.join(SRC, diff)).convert("RGBA")
    if alpha:
        a = np.array(Image.open(os.path.join(SRC, alpha)))
        if a.ndim == 3:
            a = a[..., alpha_ch]
        a = (a.astype(float) / max(a.max(), 1) * 255).astype(np.uint8)
        d.putalpha(Image.fromarray(a))
    return d


def sprites(img, min_px=800, pad=4):
    a = np.array(img)[..., 3] > 100
    lab, _ = ndimage.label(a)
    out = []
    for i, sl in enumerate(ndimage.find_objects(lab)):
        if sl is None:
            continue
        ys, xs = sl
        if (ys.stop - ys.start) * (xs.stop - xs.start) < min_px:
            continue
        x0, y0 = max(xs.start - pad, 0), max(ys.start - pad, 0)
        x1, y1 = min(xs.stop + pad, img.size[0]), min(ys.stop + pad, img.size[1])
        m = np.array(img.crop((x0, y0, x1, y1)))
        m[..., 3] = np.where(lab[y0:y1, x0:x1] == i + 1, m[..., 3], 0)
        out.append(Image.fromarray(m))
    return out


def shade(sp, k, tint=(1, 1, 1)):
    m = np.array(sp).astype(float)
    m[..., :3] *= np.array(tint) * k
    return Image.fromarray(np.clip(m, 0, 255).astype(np.uint8))


def put(canvas, sp, x, y, rot, scale, k=1.0, tint=(1, 1, 1), anchor_bottom=True):
    """Pastes sprite sp with its base (bottom centre, or centre) at (x, y), rotated rot degrees
    (0 = pointing up, positive = clockwise)."""
    w, h = sp.size
    s = sp.resize((max(2, int(w * scale)), max(2, int(h * scale))), Image.LANCZOS)
    s = shade(s, k, tint)
    # Pad so that the anchor is at the centre, then rotate about it.
    sw, sh = s.size
    if anchor_bottom:
        big = Image.new("RGBA", (sw, sh * 2), (0, 0, 0, 0))
        big.paste(s, (0, 0))
    else:
        big = s
    r = big.rotate(-rot, resample=Image.BICUBIC, expand=True)
    canvas.alpha_composite(r, (int(x - r.size[0] / 2), int(y - r.size[1] / 2)))


def dilate_rgb(img, n=24):
    """Bleeds colour into transparent texels so mip-mapped edges don't go dark."""
    m = np.array(img).astype(float)
    a = m[..., 3] > 8
    rgb = m[..., :3] * a[..., None]
    w = a.astype(float)
    for _ in range(n):
        rgb_b = ndimage.uniform_filter(rgb, size=(5, 5, 1))
        w_b = ndimage.uniform_filter(w, size=5)
        fill = (~a) & (w_b > 1e-4)
        rgb[fill] = rgb_b[fill] / w_b[fill][:, None]
        w = np.where(fill, 1.0, w)
        a = a | fill
    m[..., :3] = rgb
    return Image.fromarray(np.clip(m, 0, 255).astype(np.uint8))


twig_sheet = rgba("fir_tree_01_twig_diff.png", "fir_tree_01_twig_alpha.png")
twigs = [t for t in sprites(twig_sheet) if t.size[0] < 500 and t.size[1] < 500 and t.size[1] > 120]
leaf_sheet = rgba("island_tree_02_leaves_diff.png", "island_tree_02_leaves_alpha.png")
leaves = sprites(leaf_sheet, 5000)
frond_sheet = Image.open(os.path.join(SRC, "jacaranda_tree_leaves_diff.png")).convert("RGBA")
fronds = sprites(frond_sheet, 20000)
print("twigs", len(twigs), "leaves", len(leaves), "fronds", len(fronds))
# Leaves in the sheet point up (stem at the bottom); fronds lie roughly horizontal.

atlas = Image.new("RGBA", (2048, 2048), (0, 0, 0, 0))


def fir_spray(w, h, seed):
    r = random.Random(seed)
    c = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(c)
    y0 = h * 0.5
    pts = [(10 + t * (w - 40), y0 + math.sin(t * 2.4) * 14 + t * t * 30) for t in [i / 40 for i in range(41)]]
    # Layers back to front: darker underside sprigs, then the main sprays, then bright tips.
    for layer, (count, k) in enumerate([(70, 0.45), (95, 0.75), (55, 1.0)]):
        for _ in range(count):
            t = r.random() ** 0.8
            px, py = pts[int(t * 40)]
            side = r.choice([-1, 1])
            ang = side * r.uniform(35, 80) + 90          # angled toward the tip, both sides
            sc = r.uniform(0.32, 0.55) * (1.15 - 0.55 * t) * (0.85 if layer == 0 else 1.0)
            put(c, r.choice(twigs), px, py, ang, sc, k * r.uniform(0.85, 1.1),
                (r.uniform(0.9, 1.0), r.uniform(1.0, 1.08), r.uniform(0.85, 0.95)))
        if layer == 0:
            d.line(pts, fill=(52, 40, 30, 255), width=4)
    return c


def clump(w, h, seed, src, n, scale, outward=True, tint=(1, 1, 1), lobes=4):
    r = random.Random(seed)
    c = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    cx, cy = w / 2, h / 2
    lobe = [(cx + r.uniform(-0.18, 0.18) * w, cy + r.uniform(-0.15, 0.15) * h, r.uniform(0.2, 0.3) * w) for _ in range(lobes)]
    items = []
    for _ in range(n):
        lx, ly, lr = r.choice(lobe)
        a = r.uniform(0, math.tau)
        rr = lr * math.sqrt(r.random())
        x, y = lx + math.cos(a) * rr, ly + math.sin(a) * rr
        z = 1.0 - math.hypot(x - cx, y - cy) / (0.5 * w) + r.uniform(-0.25, 0.25)
        items.append((z, x, y))
    items.sort()
    for z, x, y in items:
        # Outer leaves point outward (a clean silhouette); inner ones face any way (a full centre).
        f = min(1.0, math.hypot(x - cx, y - cy) / (0.36 * w))
        ang = math.degrees(math.atan2(x - cx, -(y - cy))) + r.uniform(-40, 40) if (outward and r.random() < f * f) else r.uniform(0, 360)
        k = 0.45 + 0.65 * max(0.0, min(1.0, z)) * r.uniform(0.85, 1.1)
        t = (tint[0] * r.uniform(0.9, 1.05), tint[1] * r.uniform(0.95, 1.08), tint[2] * r.uniform(0.85, 1.0))
        put(c, r.choice(src), x, y, ang, scale * r.uniform(0.75, 1.2), k, t, anchor_bottom=outward)
    return c


def fir_top(w, h, seed):
    """Narrow young-fir silhouette for the crown: sprays radiating from a vertical stem."""
    r = random.Random(seed)
    c = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(c)
    d.line([(w / 2, h - 4), (w / 2, 90)], fill=(70, 52, 38, 255), width=5)
    for layer, k in enumerate([0.5, 0.8, 1.0]):
        for _ in range(110):
            t = r.random()
            y = 40 + t * (h - 80)
            spread = 0.15 + 0.85 * t
            side = r.choice([-1, 1])
            put(c, r.choice(twigs), w / 2 + side * r.uniform(0, 30) * spread, y, side * r.uniform(55, 100),
                r.uniform(0.25, 0.45) * (0.4 + 0.8 * spread), k * r.uniform(0.85, 1.1), (0.95, 1.04, 0.9))
    put(c, r.choice(twigs), w / 2, 60, 0, 0.45, 1.0)
    return c


cards = {
    "fir0": fir_spray(1024, 512, 1),
    "fir1": fir_spray(1024, 512, 2),
    "broad0": clump(512, 512, 3, leaves, 300, 0.15, tint=(0.82, 1.05, 0.7)),
    "broad1": clump(512, 512, 4, leaves, 300, 0.15, tint=(0.88, 1.02, 0.66)),
    "frond0": clump(512, 512, 5, fronds, 30, 0.3, outward=False, tint=(0.9, 1.05, 0.8)),
    "frond1": clump(512, 512, 6, fronds, 30, 0.3, outward=False, tint=(1.0, 1.04, 0.72)),
    "firtop": fir_top(512, 1024, 7),
    "bush": clump(512, 512, 8, leaves, 300, 0.12, tint=(0.8, 1.0, 0.66), lobes=6),
}
for k, (x, y, w, h) in CELLS.items():
    atlas.alpha_composite(cards[k], (x, y))
atlas = dilate_rgb(atlas)
# Bark shares the atlas (one material, one draw call per tree group): the shader tiles it
# inside its cell.
bark = Image.open(os.path.join(SRC, "fir_tree_01_bark_diff.png")).convert("RGBA").resize((1024, 1024), Image.LANCZOS)
atlas.paste(bark, (1024, 1024))
atlas.save(os.path.join(OUT, "foliage.png"))
print("wrote", OUT)
