#!/usr/bin/env python3
"""Removes manufacturer names, logos and emblems from the bike textures (unbranded bikes).

Every spot has an explicit mask; masked pixels are refilled from the paint around them with a
normalised convolution (the average of nearby unmasked pixels, so flat paint stays flat and
gentle shading carries through). Stripes and colour blocks of the livery are kept.

Run once from the repository root on the original textures: python3 tools/debrand_textures.py
"""
import cv2
import numpy as np

R1 = "assets/bike/textures/"
ZX = "assets/bikes/zx6r/tex/"
RIDER = "assets/rider2/"


def fill(img, mask, sigma=6.0, src=None):
    """Replace masked pixels with the blurred average of unmasked (and src-allowed) pixels."""
    m = mask.astype(bool)
    w = (~m).astype(np.float32)
    if src is not None:
        w *= src.astype(np.float32)
    rgb = img[:, :, :3].astype(np.float32)
    k = int(sigma * 6) | 1
    num = cv2.GaussianBlur(rgb * w[:, :, None], (k, k), sigma)
    den = cv2.GaussianBlur(w, (k, k), sigma)[:, :, None]
    est = num / np.maximum(den, 1e-4)
    # Where the support is thin, widen the search.
    weak = (den[:, :, 0] < 0.05) & m
    if weak.any():
        k2 = int(sigma * 18) | 1
        num2 = cv2.GaussianBlur(rgb * w[:, :, None], (k2, k2), sigma * 3)
        den2 = cv2.GaussianBlur(w, (k2, k2), sigma * 3)[:, :, None]
        est[weak] = (num2 / np.maximum(den2, 1e-4))[weak]
    out = img.copy()
    out[:, :, :3][m] = np.clip(est[m], 0, 255).astype(np.uint8)
    return out


def grow(mask, px=2):
    return cv2.dilate(mask.astype(np.uint8), np.ones((3, 3), np.uint8), iterations=px).astype(bool)


def box_mask(shape, box):
    m = np.zeros(shape[:2], bool)
    x0, y0, x1, y1 = box
    m[y0:y1, x0:x1] = True
    return m


def dist(img, color):
    return np.abs(img[:, :, :3].astype(np.int16) - np.array(color, np.int16)).max(axis=2)


def unlike(img, box, bg_xy, tol, px=2, sigma=6.0):
    """Mask = pixels in box that differ from the background colour sampled at bg_xy."""
    bg = img[bg_xy[1], bg_xy[0], :3]
    m = box_mask(img.shape, box) & (dist(img, bg) > tol)
    m = grow(m, px) & box_mask(img.shape, box)
    src = dist(img, bg) <= tol
    return fill(img, m, sigma, src)


def emboss(img, box, thr=7, px=2, sigma=5.0, circle=None, src_xy=None, src_tol=40):
    """Mask = fine detail (embossed lettering) that differs from a heavy median of the area."""
    x0, y0, x1, y1 = box
    med = cv2.medianBlur(np.ascontiguousarray(img[:, :, :3]), 31).astype(np.int16)
    dev = np.abs(img[:, :, :3].astype(np.int16) - med).max(axis=2)
    m = box_mask(img.shape, box) & (dev > thr)
    if circle:
        c = np.zeros(img.shape[:2], np.uint8)
        cv2.circle(c, circle[:2], circle[2], 1, -1)
        m &= c.astype(bool)
    m = grow(m, px) & box_mask(img.shape, box)
    src = dist(img, img[src_xy[1], src_xy[0], :3]) <= src_tol if src_xy else None
    return fill(img, m, sigma, src)


def disc(img, cx, cy, r, bg_xy, tol=40, sigma=14.0):
    m = np.zeros(img.shape[:2], np.uint8)
    cv2.circle(m, (cx, cy), r, 1, -1)
    src = dist(img, img[bg_xy[1], bg_xy[0], :3]) <= tol
    return fill(img, m.astype(bool), sigma, src)


def stripe_logo(img, box, stripe_xy, below=True):
    """Logo shapes of the stripe colour lying beside a stripe: per column, everything of the
    stripe colour that is further from the box's stripe side than the stripe's thickness."""
    x0, y0, x1, y1 = box
    col = img[stripe_xy[1], stripe_xy[0], :3]
    cls = dist(img, col) <= 38
    sub = cls[y0:y1, x0:x1]
    h, w = sub.shape
    # Stripe thickness per column, measured at the box edges and interpolated.
    def lowest_run(c):
        ys = np.nonzero(sub[:, c])[0]
        if len(ys) == 0:
            return None
        bot = ys.max()
        top = bot
        while top - 1 >= 0 and sub[top - 1, c]:
            top -= 1
        return top, bot
    edges = []
    for c in list(range(0, 6)) + list(range(w - 6, w)):
        r = lowest_run(c)
        if r:
            edges.append((c, r[1] - r[0] + 1))
    cs = np.array([e[0] for e in edges], float)
    ts = np.array([e[1] for e in edges], float)
    m = np.zeros(img.shape[:2], bool)
    for c in range(w):
        r = lowest_run(c)
        if r is None:
            continue
        t = float(np.interp(c, cs, ts))
        stripe_top = r[1] - t + 1
        ys = np.nonzero(sub[:, c])[0]
        logo = ys[ys < stripe_top - 1]
        m[y0 + logo, x0 + c] = True
    m = grow(m, 2) & box_mask(img.shape, box)
    # Keep the stripe itself out of the fill sources so the logo becomes background paint.
    src = ~cls
    return fill(img, m, 5.0, src)


def glyphs_above_stripe(img, x0, x1, y0, stripe_xy, thickness, keep_left_of=None):
    """Logo glyphs of the stripe colour drawn just above a diagonal stripe. Per column the stripe
    is the bottom `thickness` px of the lowest run of that colour; anything above it is logo.
    keep_left_of: ((xa, ya), (xb, yb)) edge of a neighbouring panel to leave untouched."""
    cls = dist(img, img[stripe_xy[1], stripe_xy[0], :3]) <= 38
    m = np.zeros(img.shape[:2], bool)
    for x in range(x0, x1):
        ys = np.nonzero(cls[y0:y0 + 120, x])[0] + y0
        if len(ys) == 0:
            continue
        bottom = ys.max()
        top = bottom
        while cls[top - 1, x] and top - 1 >= y0:
            top -= 1
        for y in ys[ys < bottom - thickness]:
            if keep_left_of:
                (xa, ya), (xb, yb) = keep_left_of
                if x < xa + (y - ya) * (xb - xa) / float(yb - ya) + 3:
                    continue
            m[y, x] = True
    m = grow(m, 2) & ~(grow(m, 6) & cls & ~grow(m, 2))
    return fill(img, m, 5.0, ~cls)


def rebuild_vstripe(img, x0, x1, y0, y1, ref_rows):
    """A vertical stripe with a logo cut into it: repaint it from clean rows above."""
    ref = img[ref_rows[0]:ref_rows[1], x0:x1, :3].astype(np.float32).mean(axis=0)
    out = img.copy()
    out[y0:y1, x0:x1, :3] = ref.astype(np.uint8)[None, :, :]
    return out


def ring(img, cx, cy, r0, r1):
    """Tyre sidewall lettering: smooth the band r0..r1 along the circle (keeps the shading)."""
    h, w = img.shape[:2]
    R = r1 + 8
    polar = cv2.warpPolar(img, (R, 2048), (cx, cy), R, cv2.WARP_POLAR_LINEAR)
    polar[:, r0:r1] = cv2.blur(polar[:, r0:r1], (1, 151))
    back = cv2.warpPolar(polar, (w, h), (cx, cy), R, cv2.WARP_POLAR_LINEAR | cv2.WARP_INVERSE_MAP)
    m = np.zeros((h, w), np.uint8)
    cv2.circle(m, (cx, cy), r1, 1, -1)
    cv2.circle(m, (cx, cy), r0, 0, -1)
    out = img.copy()
    out[m > 0] = back[m > 0]
    return out


def clear_alpha(img, box):
    """Decal sheets carry the lettering in alpha: make the box fully transparent."""
    x0, y0, x1, y1 = box
    out = img.copy()
    out[y0:y1, x0:x1, 3] = 0
    out[y0:y1, x0:x1, :3] = out[5, 5, :3]
    return out


def on_light(img, box, thr=150, red=25, px=2, sigma=5.0, pad=24):
    """Logo printed on a light panel: mask = dark or red pixels in box; refill from the panel's
    light pixels around it."""
    x0, y0, x1, y1 = box
    c = img[:, :, :3].astype(int)
    lum = c.mean(axis=2)
    redness = c[:, :, 2] - np.maximum(c[:, :, 0], c[:, :, 1])
    m = box_mask(img.shape, box) & ((lum < thr) | (redness > red))
    m = grow(m, px) & box_mask(img.shape, box)
    src = box_mask(img.shape, (x0 - pad, y0 - 4, x1 + pad, y1 + 4)) & (lum >= thr) & (redness <= red) & ~m
    return fill(img, m, sigma, src)


def on_knit(img, box, thr=150, red=25, px=2):
    """Logo on a horizontally striped knit band: mask dark/red pixels in box, then copy each masked
    pixel from the same row further out (left half from the left, right half from the right), so
    the knit stripes carry straight through."""
    x0, y0, x1, y1 = box
    c = img[:, :, :3].astype(int)
    lum = c.mean(axis=2)
    redness = c[:, :, 2] - np.maximum(c[:, :, 0], c[:, :, 1])
    m = box_mask(img.shape, box) & ((lum < thr) | (redness > red))
    m = grow(m, px) & box_mask(img.shape, box)
    out = img.copy()
    for y in range(y0, y1):
        xs = np.nonzero(m[y])[0]
        if xs.size == 0:
            continue
        # The clean knit pixels of this row near the logo, tiled across the masked run.
        cand = [x for x in range(x0 - 20, x1 + 20) if 0 <= x < img.shape[1] and not m[y, x]
                and lum[y, x] >= thr and redness[y, x] <= red]
        if len(cand) < 8:
            continue
        for k, x in enumerate(xs):
            out[y, x] = img[y, cand[(k * 7) % len(cand)]]
    return out


def fix(path, *ops):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    for op in ops:
        img = op(img)
    cv2.imwrite(path, img)
    print("cleaned", path)


if __name__ == "__main__":
    import os, shutil, sys
    # Always work from the untouched originals when given: python3 tools/debrand_textures.py ORIG_DIR
    if len(sys.argv) > 1:
        for f in os.listdir(sys.argv[1]):
            dst = (ZX if f.startswith("Decal_") else RIDER if f.startswith("Biker_") else R1) + f
            shutil.copy(os.path.join(sys.argv[1], f), dst)
    fix(R1 + "Main_Decals_baseColor.png",
        lambda i: unlike(i, (318, 46, 432, 92), (300, 70), 60, 3, 8),           # "YAMAHA" on the nose
        lambda i: emboss(i, (1090, 88, 1174, 126), 5),                          # small R1 emblems (trim)
        lambda i: stripe_logo(i, (1625, 585, 1815, 662), (1700, 645)),          # "R", right fairing
        lambda i: glyphs_above_stripe(i, 908, 1026, 582, (950, 630), 11, ((896, 584), (930, 612))),  # "R", left fairing
        lambda i: rebuild_vstripe(i, 1588, 1642, 893, 1004, (874, 888)),        # "R" in the tail stripe
        lambda i: unlike(i, (526, 586, 604, 604), (510, 596), 35, 2, 5),        # "R1" in the blue stripe
        lambda i: unlike(i, (1206, 588, 1304, 607), (1300, 598), 35, 2, 5),     # "R1" in the blue stripe
        lambda i: disc(i, 1618, 1157, 64, (1618, 1060)),                        # tuning-fork tank badge
        lambda i: unlike(i, (1192, 1890, 1408, 1972), (1300, 1880), 22, 3, 8),  # fork + "YAMAHA", plate
        lambda i: emboss(i, (40, 1920, 132, 2004), 6, 2, 6, (86, 1962, 40), (86, 1990), 30),  # embossed fork, cover
    )
    fix(R1 + "Display_baseColor.png", lambda i: unlike(i, (670, 316, 726, 362), (700, 370), 30, 2, 6))  # dash fork icon
    fix(R1 + "Front_End_baseColor.png", lambda i: emboss(i, (40, 594, 94, 626), 12))    # "KYB"
    fix(R1 + "Exhaust-Aluminum_baseColor.png",
        lambda i: emboss(i, (126, 236, 164, 294), 6),                    # "YAMAHA" engine cover
        lambda i: emboss(i, (320, 1126, 390, 1210), 6),                  # "YAMAHA" clutch cover
        lambda i: emboss(i, (450, 1391, 556, 1429), 5),                  # "R" logo
        lambda i: emboss(i, (878, 1204, 988, 1254), 6),                  # "CP4"
    )
    for t in ("Front_Tire_baseColor.png", "Rear_Tire_baseColor.png"):
        fix(R1 + t, lambda i: ring(i, 250, 257, 186, 252))              # tyre brand on the sidewall
    fix(ZX + "Decal_albedo.png",
        lambda i: clear_alpha(i, (488, 728, 608, 896)),                 # "Ninja"
        lambda i: clear_alpha(i, (668, 642, 788, 822)),                 # "Ninja"
        lambda i: clear_alpha(i, (55, 170, 175, 325)),                  # model name, tail
        lambda i: clear_alpha(i, (275, 240, 390, 390)),                 # model name, tail
        lambda i: clear_alpha(i, (520, 265, 580, 510)),                 # maker mark + name, tank
        lambda i: clear_alpha(i, (690, 195, 750, 440)),                 # maker mark + name, tank
        lambda i: clear_alpha(i, (800, 360, 835, 475)),                 # small name, dash
        lambda i: clear_alpha(i, (55, 465, 170, 805)),                 # name, lower fairing
        lambda i: clear_alpha(i, (255, 625, 360, 980)),                 # name, lower fairing
        lambda i: emboss(i, (978, 684, 1016, 722), 14),                 # maker's mark on the speedo face
    )
    # Rider suit: the star-and-wings emblem on the chest band (colours are set in the suit shader).
    fix(RIDER + "Biker_1443_T_CC_BIKER_C.png", lambda i: on_knit(i, (1746, 1288, 1938, 1332), px=3))
