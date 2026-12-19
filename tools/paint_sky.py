#!/usr/bin/env python3
"""Paints the illustrated sky panoramas for the Painted art style (original artwork, generated).

Each sky is an equirectangular image of the upper sky (polar angle 0..V_RANGE*180 deg, the same
layout as the photo skies, so shaders/sky_panorama.gdshader shows it unchanged):
  - a smooth zenith-to-horizon gradient with a warm glow around the sun and a pale horizon haze,
  - cumulus heaps built from overlapping puffs; each heap is shaded like a painted form: three
    tones (shadow / mid / light) with soft, brush-broken edges, a flat darker base and a bright rim
    on the side facing the sun,
  - thin brushed cirrus streaks high up,
  - a stable directional brush texture over everything.

Run from the repository root:  python3 tools/paint_sky.py
Writes assets/skies/painted/<id>.png and assets/skies/painted/skies.json.
"""
import json
import math
import os

import cv2
import numpy as np

OUT = "assets/skies/painted/"
W, H = 4096, 1066
V_RANGE = 0.52                     # image rows cover polar angle 0 .. 0.52*180 = 93.6 deg

# Elevation (deg) of every pixel row and azimuth (deg, -180..180) of every column.
ROW_ELEV = 90.0 - (np.arange(H) + 0.5) / H * V_RANGE * 180.0
COL_AZ = ((np.arange(W) + 0.5) / W - 0.5) * 360.0


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def noise(rng, h, w, scale, aniso=1.0):
    """Smooth value noise (0..1) of a given feature size (px); aniso > 1 stretches it horizontally."""
    gh = max(2, int(h / scale) + 3)
    gw = max(2, int(w / (scale * aniso)) + 3)
    g = rng.random((gh, gw)).astype(np.float32)
    n = cv2.resize(g, (w + int(scale * aniso) * 2, h + int(scale) * 2), interpolation=cv2.INTER_CUBIC)
    n = n[int(scale):int(scale) + h, int(scale * aniso):int(scale * aniso) + w]
    return np.clip(n, 0.0, 1.0)


def fbm(rng, h, w, scale, octaves=4, aniso=1.0):
    out = np.zeros((h, w), np.float32)
    amp, tot = 1.0, 0.0
    for _ in range(octaves):
        out += noise(rng, h, w, scale, aniso) * amp
        tot += amp
        amp *= 0.5
        scale = max(scale / 2.0, 1.5)
    return out / tot


def brush_field(rng, h, w):
    """Directional brush strokes: long horizontal streaks plus shorter dabs (centred on 0)."""
    a = fbm(rng, h, w, 6.0, 3, aniso=9.0)
    b = fbm(rng, h, w, 14.0, 3, aniso=3.0)
    return (a - 0.5) * 0.7 + (b - 0.5) * 0.5


def sky_gradient(p):
    e = np.clip(ROW_ELEV, -5.0, 90.0)
    t = np.clip(e / 90.0, 0.0, 1.0) ** 0.55
    zen = np.array(p["zenith"], np.float32)
    hor = np.array(p["horizon"], np.float32)
    mid = np.array(p.get("mid", (zen + hor) / 2), np.float32)
    col = np.where(t[:, None] < 0.5,
                   hor[None, :] + (mid - hor)[None, :] * (t[:, None] * 2.0),
                   mid[None, :] + (zen - mid)[None, :] * ((t[:, None] - 0.5) * 2.0))
    img = np.repeat(col[:, None, :], W, axis=1)
    # Pale haze band hugging the horizon.
    haze = smooth(9.0, 0.0, ROW_ELEV)[:, None, None] * p.get("haze_amt", 0.5)
    img = img * (1 - haze) + np.array(p["haze"], np.float32) * haze
    return img.astype(np.float32)


def sun_glow(img, p):
    """Warm glow around the sun (or moon), wide halo + tight disc."""
    saz, sel = p["sun_az"], p["sun_el"]
    daz = (COL_AZ[None, :] - saz + 180.0) % 360.0 - 180.0
    del_ = ROW_ELEV[:, None] - sel
    d = np.sqrt((daz * np.cos(np.radians(np.clip(ROW_ELEV[:, None], 0, 89)))) ** 2 + del_ ** 2)
    glow_c = np.array(p["glow"], np.float32)
    wide = np.exp(-(d / p.get("glow_w", 28.0)) ** 2) * p.get("glow_amt", 0.55)
    tight = np.exp(-(d / 6.0) ** 2) * p.get("glow_amt", 0.55) * 0.25
    img += glow_c * (wide + tight)[:, :, None]
    disc = smooth(p.get("disc_r", 1.3) + 0.25, p.get("disc_r", 1.3) - 0.25, d)
    img[:] = img * (1 - disc[:, :, None]) + np.array(p["disc"], np.float32) * disc[:, :, None]
    return d


def deg_to_px(az, el):
    x = (az / 360.0 + 0.5) * W
    y = (90.0 - el) / (V_RANGE * 180.0) * H
    return x, y


def cumulus(rng, img, cfg, p, sun_d, brush):
    """One heap of puffs. cfg: az, el (base, deg), width (deg), height (deg), puffs."""
    px_per_deg = W / 360.0
    az0, el0 = cfg["az"], cfg["el"]
    wdeg, hdeg = cfg["width"], cfg["height"]
    # Puffs: a broad base row, then rounder puffs stacked towards the top centre.
    puffs = []
    n = cfg.get("puffs", 14)
    for i in range(n):
        t = rng.random()
        lvl = rng.random() ** 1.6                    # 0 = base, 1 = top
        span = (1.0 - 0.65 * lvl) * wdeg * 0.5
        cx = az0 + (rng.random() * 2 - 1) * span
        r = (0.16 + 0.22 * rng.random()) * hdeg * (1.15 - 0.45 * lvl)
        cy = el0 + lvl * hdeg * 0.78 + r * 0.55
        puffs.append((cx, cy, r))
    # Billows: small puffs sitting on the upper rim of the big ones give the cauliflower outline.
    for cx, cy, r in list(puffs):
        for _ in range(3):
            ang = math.radians(20 + rng.random() * 140)
            rr = r * (0.3 + 0.25 * rng.random())
            puffs.append((cx + math.cos(ang) * r * 0.85, cy + math.sin(ang) * r * 0.85, rr))
    # Pixel window around the heap.
    x0, y1 = deg_to_px(az0 - wdeg * 0.75, el0 - 2.0)
    x1, y0 = deg_to_px(az0 + wdeg * 0.75, el0 + hdeg * 1.6)
    x0, x1 = int(max(0, x0)), int(min(W, x1))
    y0, y1 = int(max(0, y0)), int(min(H, y1))
    if x1 <= x0 or y1 <= y0:
        return
    az = COL_AZ[x0:x1][None, :]
    el = ROW_ELEV[y0:y1][:, None]
    # Smooth union of the puffs (log-sum-exp) so neighbouring puffs merge without creases.
    k = 0.35
    acc = np.zeros((y1 - y0, x1 - x0), np.float64)
    for cx, cy, r in puffs:
        dd = (az - cx) ** 2 + (el - cy) ** 2
        h = np.sqrt(np.maximum(r * r - dd, 0.0)) - (dd > r * r) * (np.sqrt(dd) - r)
        acc += np.exp(np.clip(h / k, -40, 40))
    hgt = (k * np.log(acc + 1e-12)).astype(np.float32)
    # Flat-ish base, slightly ragged.
    base = el0 + (fbm(rng, 1, x1 - x0, 40.0, 2)[0][None, :] - 0.5) * hdeg * 0.12
    hgt = np.minimum(hgt, (el - base) * 2.2)
    edge_n = brush[y0:y1, x0:x1] * 0.7 + (fbm(rng, y1 - y0, x1 - x0, 7.0, 3) - 0.5) * 0.9
    cover = smooth(-0.05, 0.25, hgt + edge_n * 0.35)
    if cover.max() <= 0.0:
        return
    # Normals of the puff heightfield (in degrees), light from the sun's side and above.
    hs = cv2.GaussianBlur(hgt, (0, 0), 9.0)
    gy, gx = np.gradient(hs * px_per_deg * 0.9)
    nz = np.ones_like(hgt) * 1.0
    nrm = np.stack([-gx, gy, nz], -1)
    nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True) + 1e-6
    daz_sun = ((p["sun_az"] - az0 + 180.0) % 360.0) - 180.0
    lx = float(np.clip(daz_sun / 50.0, -1.0, 1.0)) * 0.9
    ly = 0.55 + 0.4 * math.sin(math.radians(max(p["sun_el"], 0.0)))
    lz = p.get("front_light", 0.45)
    L = np.array([lx, ly, lz], np.float32)
    L /= np.linalg.norm(L)
    lam = (nrm @ L)
    lam += brush[y0:y1, x0:x1] * 0.12
    # Lower part of the heap sits in its own shadow; tops catch the light.
    rel = np.clip((el - el0) / max(hdeg, 1e-3), 0.0, 1.5)
    lam += (rel - 0.4) * 0.8
    s = p.get("band_soft", 0.05)
    mid_k = smooth(0.0 - s, 0.0 + s, lam)
    hi_k = smooth(0.42 - s, 0.42 + s, lam)
    cs = np.array(p["c_shadow"], np.float32)
    cm = np.array(p["c_mid"], np.float32)
    cl = np.array(p["c_light"], np.float32)
    col = cs[None, None] * (1 - mid_k[..., None]) + cm[None, None] * mid_k[..., None]
    col = col * (1 - hi_k[..., None]) + cl[None, None] * hi_k[..., None]
    # Rim: bright edge on the silhouette, strongest towards the sun (backlit near sunset).
    edge = smooth(0.25, 0.02, hgt + edge_n * 0.2) * cover
    toward = np.exp(-(sun_d[y0:y1, x0:x1] / p.get("rim_reach", 45.0)) ** 2)
    rim = edge * (0.35 + 0.65 * toward) * p.get("rim_amt", 0.6)
    col += np.array(p["c_rim"], np.float32) * rim[..., None]
    # Darker base.
    base_k = smooth(2.2, 0.0, el - base) * 0.35
    col = col * (1 - base_k[..., None]) + cs * 0.8 * base_k[..., None]
    # Aerial perspective: low clouds melt into the horizon haze.
    far = smooth(14.0, 0.0, el) * p.get("cloud_haze", 0.45)
    hz = np.array(p["haze"], np.float32)
    col = col * (1 - far[..., None]) + hz * far[..., None]
    a = cover[..., None] * cfg.get("opacity", 1.0)
    img[y0:y1, x0:x1] = img[y0:y1, x0:x1] * (1 - a) + col * a


def cirrus(rng, img, p, brush):
    if p.get("cirrus", 0.0) <= 0.0:
        return
    n = fbm(rng, H, W, 18.0, 4, aniso=12.0)
    region = smooth(0.55, 0.75, fbm(rng, H, W, 260.0, 2, aniso=2.0))
    m = smooth(0.55, 0.8, n) * region * smooth(10.0, 26.0, ROW_ELEV)[:, None] * p["cirrus"]
    m *= np.clip(1.0 + brush * 1.2, 0, 2)
    c = np.array(p.get("c_cirrus", p["c_light"]), np.float32)
    m = np.clip(m, 0, 1)[..., None]
    img[:] = img * (1 - m) + c * m


def overcast_layer(rng, img, p, brush):
    """Rain / overcast: a broad painted cloud deck with banded lighter and darker masses."""
    if p.get("deck", 0.0) <= 0.0:
        return
    n = fbm(rng, H, W, 220.0, 4, aniso=3.5)
    n2 = fbm(rng, H, W, 40.0, 4, aniso=6.0)
    v = n * 0.8 + n2 * 0.2 + brush * 0.1
    v = (v - v.mean()) / (v.std() + 1e-6) * 0.09 + 0.5
    s = 0.035
    k1 = smooth(0.42 - s, 0.42 + s, v)
    k2 = smooth(0.56 - s, 0.56 + s, v)
    cs, cm, cl = (np.array(p[k], np.float32) for k in ("c_shadow", "c_mid", "c_light"))
    col = cs * (1 - k1[..., None]) + cm * k1[..., None]
    col = col * (1 - k2[..., None]) + cl * k2[..., None]
    a = (smooth(2.0, 10.0, ROW_ELEV) * p["deck"])[:, None, None]
    img[:] = img * (1 - a) + col * a


PALETTES = {
    # Bright midday: pastel blue, cream cumulus with lavender undersides.
    "painted_day": dict(
        tod="day", sun_az=40.0, sun_el=48.0, seed=11,
        zenith=(0.24, 0.47, 0.84), mid=(0.42, 0.66, 0.93), horizon=(0.72, 0.85, 0.96),
        haze=(0.86, 0.91, 0.95), haze_amt=0.65,
        glow=(1.0, 0.95, 0.8), glow_amt=0.35, glow_w=22.0, disc=(1.0, 0.99, 0.94), disc_r=1.5,
        c_shadow=(0.58, 0.64, 0.84), c_mid=(0.9, 0.91, 0.96), c_light=(1.0, 0.99, 0.95),
        c_rim=(0.25, 0.22, 0.12), rim_amt=0.45, front_light=0.55, cloud_haze=0.5, cirrus=0.55,
        heaps=[(-155, 1, 60, 30), (-75, 2, 34, 16), (-20, 1, 70, 26), (60, 3, 30, 13), (125, 1, 64, 34),
               (-110, 20, 18, 5), (20, 30, 16, 4), (90, 24, 20, 6)],
    ),
    # Golden hour: warm low sun, peach-lit clouds, violet shadows.
    "painted_golden": dict(
        tod="sunset", sun_az=-10.0, sun_el=13.0, seed=23,
        zenith=(0.2, 0.36, 0.7), mid=(0.48, 0.6, 0.85), horizon=(1.0, 0.82, 0.6),
        haze=(1.0, 0.86, 0.7), haze_amt=0.6,
        glow=(1.0, 0.75, 0.4), glow_amt=0.75, glow_w=32.0, disc=(1.0, 0.98, 0.9), disc_r=1.8,
        c_shadow=(0.55, 0.5, 0.72), c_mid=(0.98, 0.78, 0.66), c_light=(1.0, 0.93, 0.76),
        c_rim=(0.6, 0.42, 0.15), rim_amt=0.75, rim_reach=55.0, front_light=0.2, cloud_haze=0.4, cirrus=0.45,
        c_cirrus=(1.0, 0.82, 0.62),
        heaps=[(-70, 1, 54, 24), (35, 1, 62, 26), (95, 3, 30, 12), (150, 1, 56, 28),
               (-150, 2, 40, 16), (-110, 18, 16, 5), (100, 22, 14, 4)],
    ),
    # Sunset: sun on the horizon, coral and magenta clouds, deep violet shadows.
    "painted_sunset": dict(
        tod="sunset", sun_az=5.0, sun_el=3.5, seed=37,
        zenith=(0.16, 0.2, 0.48), mid=(0.52, 0.42, 0.7), horizon=(1.0, 0.62, 0.42),
        haze=(1.0, 0.7, 0.5), haze_amt=0.55,
        glow=(1.0, 0.55, 0.25), glow_amt=0.9, glow_w=38.0, disc=(1.0, 0.97, 0.88), disc_r=2.0,
        c_shadow=(0.42, 0.32, 0.55), c_mid=(0.92, 0.52, 0.52), c_light=(1.0, 0.8, 0.55),
        c_rim=(0.7, 0.45, 0.15), rim_amt=0.9, rim_reach=60.0, front_light=0.05, cloud_haze=0.35, cirrus=0.6,
        c_cirrus=(1.0, 0.66, 0.5),
        heaps=[(-55, 2, 50, 20), (45, 2, 52, 18), (-130, 1, 64, 26), (120, 1, 56, 24), (175, 3, 30, 12),
               (-10, 16, 22, 5), (80, 22, 16, 4)],
    ),
    # Blue hour / night: deep blue, moon, clouds lit from below by the city's warm glow.
    "painted_night": dict(
        tod="night", sun_az=35.0, sun_el=28.0, seed=53, stars=900,
        zenith=(0.025, 0.04, 0.12), mid=(0.06, 0.08, 0.22), horizon=(0.22, 0.17, 0.32),
        haze=(0.3, 0.22, 0.36), haze_amt=0.6,
        glow=(0.55, 0.6, 0.8), glow_amt=0.18, glow_w=14.0, disc=(0.95, 0.95, 0.88), disc_r=1.4,
        c_shadow=(0.07, 0.07, 0.16), c_mid=(0.15, 0.13, 0.27), c_light=(0.3, 0.24, 0.4),
        c_rim=(0.25, 0.25, 0.32), rim_amt=0.35, front_light=0.3, cloud_haze=0.5, cirrus=0.25,
        c_cirrus=(0.3, 0.26, 0.45),
        heaps=[(-140, 1, 56, 18), (-50, 2, 40, 14), (25, 1, 62, 20), (105, 2, 48, 16), (165, 4, 26, 8),
               (-90, 20, 18, 5)],
    ),
    # Overcast / rain: a painted cloud deck, cool greys with soft bands.
    "painted_overcast": dict(
        tod="cloudy", sun_az=30.0, sun_el=40.0, seed=71, deck=0.92, no_disc=True,
        zenith=(0.48, 0.53, 0.62), mid=(0.6, 0.65, 0.72), horizon=(0.76, 0.79, 0.82),
        haze=(0.8, 0.82, 0.84), haze_amt=0.7,
        glow=(0.9, 0.9, 0.85), glow_amt=0.12, glow_w=40.0, disc=(0.9, 0.9, 0.88), disc_r=0.0,
        c_shadow=(0.42, 0.46, 0.55), c_mid=(0.6, 0.64, 0.71), c_light=(0.78, 0.8, 0.84),
        c_rim=(0.1, 0.1, 0.1), rim_amt=0.0, cirrus=0.0,
        heaps=[],
    ),
}


def stars(rng, img, p):
    n = p.get("stars", 0)
    if n <= 0:
        return
    ys = (rng.random(n) ** 1.6) * H * 0.8
    xs = rng.random(n) * W
    for x, y in zip(xs, ys):
        b = 0.35 + 0.65 * rng.random() ** 3
        r = 1.0 + 1.2 * (b > 0.8)
        c = np.array([0.85, 0.9, 1.0]) * b
        cv2.circle(img, (int(x), int(y)), int(r), c.tolist(), -1, cv2.LINE_AA)


def paint(name, p):
    rng = np.random.default_rng(p["seed"])
    brush = brush_field(rng, H, W)
    img = sky_gradient(p)
    if p.get("no_disc"):
        p = dict(p, glow_amt=p["glow_amt"])
    sun_d = sun_glow(img, p)
    stars(rng, img, p)
    overcast_layer(rng, img, p, brush)
    cirrus(rng, img, p, brush)
    # Far heaps first so nearer (lower, bigger) ones overlap them.
    hs_ = p.get("heap_scale", 0.62)
    for az, el, wd, ht in sorted(p["heaps"], key=lambda h: -h[1]):
        wd, ht = wd * hs_, ht * hs_
        el = el * 0.6
        for k in (0, 1):     # each heap gets a companion so the skyline isn't a row of blobs
            if k and wd < 30:
                continue
            cumulus(rng, img, dict(az=az + (rng.random() - 0.5) * wd * 0.5 * k, el=el,
                                   width=wd * (1.0 - 0.45 * k), height=ht * (1.0 - 0.35 * k),
                                   puffs=int(12 + wd * 0.7)), p, sun_d, brush)
    # Paint texture over the whole sky: a stable, gentle value variation along the strokes.
    img *= (1.0 + brush[..., None] * 0.035)
    out = np.clip(img, 0, 1)
    cv2.imwrite(OUT + name + ".png", (out[:, :, ::-1] * 255.0 + 0.5).astype(np.uint8))
    sx, sy = deg_to_px(p["sun_az"], p["sun_el"])
    return {"id": name, "tod": p["tod"], "sun_u": round(sx / W, 4),
            "sun_v": round((90.0 - p["sun_el"]) / 180.0, 4), "has_sun": not p.get("no_disc", False),
            "v_range": V_RANGE}


if __name__ == "__main__":
    import sys
    os.makedirs(OUT, exist_ok=True)
    only = sys.argv[1:]
    cat = []
    for name, p in PALETTES.items():
        if only and name not in only:
            continue
        cat.append(paint(name, p))
        print("painted", name)
    if not only:
        with open(OUT + "skies.json", "w") as f:
            json.dump(cat, f, indent=1)
