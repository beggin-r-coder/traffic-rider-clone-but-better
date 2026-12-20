#!/usr/bin/env python3
"""Brush UI kit for Throttle Rush: dry-brush banners, slashes, ink splatter, edge bursts and
halftone, generated procedurally (original artwork, deterministic seeds).

    python3 tools/paint_ui.py            # writes assets/ui/brush/*.png

Every texture is white/colour on transparent so Godot can tint or use it as is.
"""
import os
import numpy as np
import cv2

OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "ui", "brush")

RED = (0.89, 0.09, 0.12)
BLACK = (0.035, 0.03, 0.035)
CREAM = (0.97, 0.94, 0.86)


def noise1d(n, rng, scales=(64, 16, 5), amps=(1.0, 0.45, 0.2)):
    """Smooth 1D value noise in [-1, 1]-ish, length n."""
    out = np.zeros(n)
    for s, a in zip(scales, amps):
        k = max(2, n // s + 2)
        pts = rng.uniform(-1, 1, k)
        x = np.linspace(0, k - 1, n)
        i = np.floor(x).astype(int).clip(0, k - 2)
        f = x - i
        f = f * f * (3 - 2 * f)
        out += a * (pts[i] * (1 - f) + pts[i + 1] * f)
    return out / sum(amps)


def bristles(h, rng, density=0.55):
    """Per-row bristle strength (dry brush streaks run along the stroke)."""
    b = 0.78 + 0.22 * noise1d(h, rng, (40, 9, 3), (0.6, 0.6, 0.5))
    gaps = noise1d(h, rng, (25, 7), (1.0, 0.6))
    return b, gaps


def save(name, rgba):
    rgba = np.clip(rgba, 0, 1)
    img = (rgba * 255 + 0.5).astype(np.uint8)
    bgra = img[..., [2, 1, 0, 3]]
    cv2.imwrite(os.path.join(OUT, name), bgra)
    print("wrote", name, img.shape[1], "x", img.shape[0])


def banner(w, h, col, seed, dry=0.5, pad=0.1):
    """A horizontal dry-brush stroke filling most of w x h: ragged top/bottom edges, a blobby
    start on the left, bristle streaks breaking up towards the right end."""
    rng = np.random.default_rng(seed)
    y = np.arange(h)[:, None].astype(float)
    x = np.arange(w)[None, :].astype(float)
    top = h * pad + noise1d(w, rng, (90, 24, 7), (1, 0.5, 0.35))[None, :] * h * 0.06
    bot = h * (1 - pad) + noise1d(w, rng, (90, 24, 7), (1, 0.5, 0.35))[None, :] * h * 0.06
    edge = np.minimum(y - top, bot - y)
    a = np.clip(edge / 2.0, 0, 1)
    # Start: rounded, slightly ragged.
    cy = (top + bot) * 0.5
    half = (bot - top) * 0.5
    ry = np.clip(np.abs(y - cy) / np.maximum(half, 1), 0, 1)
    sx = w * 0.012 + (1 - np.sqrt(1 - ry ** 2)) * h * 0.35 + noise1d(h, rng, (12, 4), (1, 0.5))[:, None] * h * 0.06
    a *= np.clip((x - sx) / 3.0, 0, 1)
    # End: bristle rows stop at different points (dry brush).
    b, gaps = bristles(h, rng)
    stop = w * (0.93 + 0.05 * noise1d(h, rng, (30, 6), (1, 0.8)))[:, None]
    dry_rows = (gaps[:, None] < (dry - 0.55))
    stop = np.where(dry_rows, stop - w * (0.03 + 0.09 * rng.uniform(0, 1, (h, 1))), stop)
    a *= np.clip((stop - x) / (w * 0.02), 0, 1)
    # Interior streaks: thin dry gaps along the length.
    streak = np.clip(1.0 - np.clip(-gaps[:, None] - 0.62, 0, 1) * 6.0 * np.clip((x / w - 0.8) / 0.2, 0, 1), 0, 1)
    a *= streak
    shade = (0.9 + 0.1 * b[:, None]) * (0.97 + 0.03 * noise1d(w, rng, (120, 30), (1, 0.5))[None, :])
    rgb = np.ones((h, w, 3)) * np.array(col)[None, None, :]
    rgb *= np.clip(shade, 0, 1.15)[..., None]
    a = cv2.GaussianBlur(a.astype(np.float32), (0, 0), 0.6)
    return np.dstack([rgb, a])


def rimmed(rgba, rim_col, px=4):
    """Stroke with a thin paper rim (reads on dark backgrounds too)."""
    a = rgba[..., 3].astype(np.float32)
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * px + 1, 2 * px + 1))
    big = cv2.dilate(a, k)
    out = np.zeros_like(rgba)
    out[..., :3] = np.array(rim_col)[None, None, :]
    out[..., 3] = big
    sa = a[..., None]
    out[..., :3] = rgba[..., :3] * sa + out[..., :3] * (1 - sa)
    return out


def slash(w, h, col, seed):
    """A long tapered stroke, heavy at the start and splitting into bristles at the tip."""
    rng = np.random.default_rng(seed)
    y = np.arange(h)[:, None].astype(float)
    x = np.arange(w)[None, :].astype(float)
    t = x / w
    curve = h * 0.5 + (t - 0.5) ** 2 * h * 0.25 * rng.uniform(-1, 1)
    thick = h * 0.42 * np.sin(np.clip(t * 1.15, 0, 1) * np.pi * 0.95 + 0.12) ** 0.7 * (1 - t) ** 0.35
    thick = thick * (1 + 0.15 * noise1d(w, rng, (60, 14), (1, 0.5))[None, :])
    d = np.abs(y - curve)
    a = np.clip((thick - d) / 1.5, 0, 1)
    b, gaps = bristles(h, rng)
    rows = (gaps[:, None] < -0.2) & (t > 0.55 + 0.3 * rng.uniform(0, 1, (h, 1)))
    a = np.where(rows, a * 0.0, a)
    rgb = np.ones((h, w, 3)) * np.array(col)[None, None, :] * np.clip(b[:, None, None], 0, 1.1)
    a = cv2.GaussianBlur(a.astype(np.float32), (0, 0), 0.6)
    return np.dstack([rgb, a])


def splatter(s, col, seed, n_big=5, n_drops=70):
    rng = np.random.default_rng(seed)
    a = np.zeros((s, s), np.float32)
    c = s / 2
    for _ in range(n_big):
        r = rng.uniform(0.06, 0.16) * s
        p = (c + rng.normal(0, 0.08 * s), c + rng.normal(0, 0.08 * s))
        cv2.circle(a, (int(p[0]), int(p[1])), int(r), 1.0, -1, cv2.LINE_AA)
    for _ in range(n_drops):
        ang = rng.uniform(0, 2 * np.pi)
        dist = abs(rng.normal(0.25, 0.12)) * s
        r = max(1, rng.uniform(0.004, 0.025) * s * (1.2 - dist / s))
        p = (c + np.cos(ang) * dist, c + np.sin(ang) * dist)
        cv2.circle(a, (int(p[0]), int(p[1])), int(r), 1.0, -1, cv2.LINE_AA)
        if rng.uniform() < 0.3:     # a streak flung outwards
            q = (c + np.cos(ang) * (dist - r * 6), c + np.sin(ang) * (dist - r * 6))
            cv2.line(a, (int(q[0]), int(q[1])), (int(p[0]), int(p[1])), 1.0, max(1, int(r * 0.8)), cv2.LINE_AA)
    a = cv2.GaussianBlur(a, (0, 0), 0.8)
    rgb = np.ones((s, s, 3)) * np.array(col)[None, None, :]
    return np.dstack([rgb, np.clip(a, 0, 1)])


def paste(dst, src, cx, cy, angle_deg, scale=1.0, opacity=1.0):
    """Alpha-composite src (RGBA float) rotated about its centre onto dst at (cx, cy)."""
    h, w = src.shape[:2]
    H, W = dst.shape[:2]
    m = cv2.getRotationMatrix2D((w / 2, h / 2), angle_deg, scale)
    m[0, 2] += cx - w / 2
    m[1, 2] += cy - h / 2
    warped = cv2.warpAffine(src.astype(np.float32), m, (W, H), flags=cv2.INTER_LINEAR, borderValue=(0, 0, 0, 0))
    sa = warped[..., 3:4] * opacity
    out_a = sa + dst[..., 3:4] * (1 - sa)
    out_rgb = (warped[..., :3] * sa + dst[..., :3] * dst[..., 3:4] * (1 - sa)) / np.maximum(out_a, 1e-6)
    dst[..., :3] = out_rgb
    dst[..., 3:4] = out_a


def menu_strokes(W=1920, H=1080):
    """Big diagonal strokes for the left side of the menus (black under red, cream accents)."""
    dst = np.zeros((H, W, 4), np.float32)
    rng = np.random.default_rng(7)
    for i in range(9):
        st = banner(1900, 300, BLACK, 100 + i, dry=0.6, pad=0.05)
        paste(dst, st, rng.uniform(150, 520), 20 + i * 125, rng.uniform(13, 18), rng.uniform(1.0, 1.25), 0.95)
    for i in range(4):
        st = banner(1700, 150, RED, 200 + i, dry=0.8, pad=0.1)
        paste(dst, st, rng.uniform(100, 520), 120 + i * 260 + rng.uniform(-40, 40), rng.uniform(13, 19), rng.uniform(0.7, 1.0), 0.95)
    for i in range(3):
        st = slash(1500, 70, CREAM, 300 + i)
        paste(dst, st, rng.uniform(300, 700), 200 + i * 330, rng.uniform(14, 18), 1.0, 0.85)
    for i in range(3):
        sp = splatter(420, RED if i % 2 else BLACK, 400 + i)
        paste(dst, sp, rng.uniform(600, 950), rng.uniform(150, 950), 0, 1.0, 0.9)
    # Fade towards the right so the art shows through.
    x = np.arange(W)[None, :]
    fade = np.clip((1300 - x) / 500.0, 0, 1)
    dst[..., 3] *= fade
    return dst


def edge_burst(W=1600, H=900, col=BLACK, seed=11, n=170, inner=(0.55, 0.9)):
    """Speed strokes from the screen edges towards the centre (transparent middle)."""
    rng = np.random.default_rng(seed)
    a = np.zeros((H, W), np.float32)
    c = np.array([W / 2, H / 2])
    R = np.hypot(W, H) / 2
    for _ in range(n):
        ang = rng.uniform(0, 2 * np.pi)
        r0 = rng.uniform(*inner) * R
        r1 = R * 1.1
        width = rng.uniform(0.006, 0.04) * R
        d = np.array([np.cos(ang), np.sin(ang)])
        p = np.array([-d[1], d[0]])
        tip = c + d * r0
        base = c + d * r1
        poly = np.array([tip, base + p * width, base - p * width], np.int32)
        cv2.fillPoly(a, [poly], 1.0, cv2.LINE_AA)
    a = cv2.GaussianBlur(a, (0, 0), 1.0)
    rgb = np.ones((H, W, 3)) * np.array(col)[None, None, :]
    return np.dstack([rgb, np.clip(a, 0, 1)])


def halftone(s=512, col=RED, cell=18):
    """Dots shrinking from the bottom-left corner."""
    a = np.zeros((s, s), np.float32)
    for gy in range(0, s + cell, cell):
        for gx in range(0, s + cell, cell):
            ox = gx + (cell / 2 if (gy // cell) % 2 else 0)
            d = np.hypot(ox, s - gy) / (s * 1.1)
            r = (1 - d) * cell * 0.55
            if r > 0.6:
                cv2.circle(a, (int(ox), int(gy)), int(round(r)), 1.0, -1, cv2.LINE_AA)
    rgb = np.ones((s, s, 3)) * np.array(col)[None, None, :]
    return np.dstack([rgb, a])


def main():
    os.makedirs(OUT, exist_ok=True)
    save("stroke_red.png", banner(1024, 192, RED, 1))
    save("stroke_black.png", banner(1024, 192, BLACK, 2))
    save("stroke_cream.png", banner(1024, 192, CREAM, 3))
    save("stroke_ink.png", rimmed(banner(1024, 192, BLACK, 13), CREAM, 4))
    save("stroke_red_rim.png", rimmed(banner(1024, 192, RED, 14), CREAM, 5))
    save("stroke_white.png", banner(1024, 192, (1, 1, 1), 4))      # tinted in Godot
    save("slash_red.png", slash(1024, 128, RED, 5))
    save("slash_white.png", slash(1024, 128, (1, 1, 1), 6))
    save("splatter_red.png", splatter(512, RED, 8))
    save("splatter_black.png", splatter(512, BLACK, 9))
    save("menu_strokes.png", menu_strokes())
    save("edge_burst.png", edge_burst())
    save("edge_burst_red.png", edge_burst(col=RED, seed=12, n=26, inner=(0.75, 0.95)))
    save("halftone_red.png", halftone())


if __name__ == "__main__":
    main()
