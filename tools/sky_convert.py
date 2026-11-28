# Convert Poly Haven "pure sky" HDRIs into LDR upper-hemisphere panoramas for the game.
# usage: sky_convert.py in.hdr out.png tod  -> prints JSON metadata (sun position in full-panorama uv)
import sys, json, numpy as np, cv2
src, out, tod = sys.argv[1], sys.argv[2], sys.argv[3]
V_RANGE = 0.52                      # keep polar angle 0..93.6 deg (a little below the horizon)
W_OUT = 3072
hdr = cv2.imread(src, cv2.IMREAD_ANYDEPTH | cv2.IMREAD_COLOR)[:, :, ::-1].astype(np.float32)  # RGB
H, W = hdr.shape[:2]
lum = hdr[..., 0] * 0.2126 + hdr[..., 1] * 0.7152 + hdr[..., 2] * 0.0722
upper = lum[: H // 2]
# Sun: centroid of the brightest 0.01% of the upper hemisphere (wrap-safe via angle averaging).
thr = np.quantile(upper, 0.9999)
ys, xs = np.nonzero(upper >= thr)
ang = xs / W * 2 * np.pi
cu = (np.arctan2(np.sin(ang).mean(), np.cos(ang).mean()) / (2 * np.pi)) % 1.0
cv = (ys.mean() + 0.5) / H
med = float(np.median(upper))
has_sun = bool(upper.max() > med * 60.0)
# Exposure: put the sky's median at a target level for the time of day, then ACES + sRGB.
key = {"day": 0.42, "sunset": 0.13, "night": 0.04, "cloudy": 0.38}[tod]
# Use a sun-free statistic: median of the upper hemisphere.
if tod == "sunset":
    # Golden-hour grade: warm glow that falls off with angular distance from the sun and with
    # height above the horizon (applied in linear light, before tone mapping).
    vv, uu = np.meshgrid((np.arange(H) + 0.5) / H, (np.arange(W) + 0.5) / W, indexing="ij")
    th, ph = vv * np.pi, (uu - 0.5) * 2 * np.pi
    d = np.stack([np.sin(th) * np.sin(ph), np.cos(th), -np.sin(th) * np.cos(ph)], -1)
    sth, sph = cv * np.pi, (cu - 0.5) * 2 * np.pi
    sd = np.array([np.sin(sth) * np.sin(sph), np.cos(sth), -np.sin(sth) * np.cos(sph)])
    ang = np.arccos(np.clip(d @ sd, -1, 1))
    near_h = np.clip(1.0 - np.maximum(d[..., 1], 0) / 0.6, 0, 1) ** 1.5
    warm = np.clip((np.exp(-ang / 0.8) * 0.9 + 0.3) * near_h, 0, 1)[..., None]
    gold = np.array([1.45, 0.92, 0.48])
    hdr = hdr * (1.0 - warm + warm * gold)
    upper = (hdr[..., 0] * 0.2126 + hdr[..., 1] * 0.7152 + hdr[..., 2] * 0.0722)[: H // 2]
    # Golden hour: expose for the bright glow around the sun (99.5th percentile -> just below
    # white), so the horizon keeps its colour and the rest of the sky goes deep.
    p995 = float(np.quantile(upper, 0.995))
    x = hdr * (0.85 / max(p995, 1e-6))
else:
    x = hdr * (key / max(med, 1e-6))
a, b, c, d, e = 2.51, 0.03, 2.43, 0.59, 0.14
t = np.clip((x * (a * x + b)) / (x * (c * x + d) + e), 0, 1)
srgb = np.where(t <= 0.0031308, t * 12.92, 1.055 * np.power(t, 1 / 2.4) - 0.055)
crop = srgb[: int(round(H * V_RANGE))]
h_out = int(round(W_OUT * V_RANGE / 2))
img = cv2.resize(crop, (W_OUT, h_out), interpolation=cv2.INTER_AREA)
img8 = np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8)[:, :, ::-1]
cv2.imwrite(out, img8, [cv2.IMWRITE_PNG_COMPRESSION, 9])
print(json.dumps({"sun_u": round(float(cu), 4), "sun_v": round(float(cv), 4), "has_sun": has_sun, "v_range": V_RANGE}))
