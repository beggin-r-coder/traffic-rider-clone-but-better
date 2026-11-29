"""Turn an in-game screenshot into the main-menu key art (assets/ui/menu_bg.jpg): crop around
the bike, lift and warm the grade (sunset reds/oranges, cooler shadows), radial zoom blur for
speed that leaves the bike sharp, light bloom near the horizon, vignette.
Usage: python3 tools/make_menu_bg.py shot.png out.jpg [crop_x crop_y crop_w focus_x focus_y]"""
import sys
import numpy as np
from PIL import Image, ImageFilter

src = sys.argv[1]
out = sys.argv[2]
cx, cy, cw = (int(v) for v in sys.argv[3:6]) if len(sys.argv) > 5 else (420, 200, 1440)
fx, fy = (float(v) for v in sys.argv[6:8]) if len(sys.argv) > 7 else (0.36, 0.62)
im = Image.open(src).convert("RGB")
ch = int(cw * 9 / 16)
im = im.crop((cx, cy, cx + cw, cy + ch)).resize((1920, 1080), Image.LANCZOS)
a = np.asarray(im).astype(np.float32) / 255.0
# exposure / contrast
a = np.clip(a * 1.35, 0, None)
a = a / (1.0 + a * 0.25)                       # soft shoulder
lum = a.mean(-1, keepdims=True)
# split tone: warm highlights, cool-purple shadows
warm = np.array([1.12, 0.78, 0.55])
cool = np.array([0.55, 0.55, 0.85])
t = np.clip(lum * 1.4, 0, 1)
a = a * (cool * (1 - t) + warm * t) * 1.05
a = lum + (a - lum) * 1.15                    # saturation
# horizon glow (sun behind the trees)
h, w = a.shape[:2]
yy, xx = np.mgrid[0:h, 0:w]
g = np.exp(-(((xx - w * 0.62) / (w * 0.35)) ** 2 + ((yy - h * 0.28) / (h * 0.2)) ** 2))
a += g[..., None] * np.array([0.55, 0.22, 0.08]) * 0.6
a = np.clip(a, 0, 1)
img = Image.fromarray((a * 255).astype(np.uint8))
# radial zoom blur about the focus point, masked so the bike stays sharp
acc = np.zeros_like(a)
n = 28
for k in range(n):
    s = 1.0 + 0.0045 * k
    big = img.resize((int(w * s), int(h * s)), Image.BILINEAR)
    ox, oy = int(fx * w * (s - 1)), int(fy * h * (s - 1))
    acc += np.asarray(big.crop((ox, oy, ox + w, oy + h))).astype(np.float32) / 255.0
blur = acc / n
d = np.sqrt(((xx - fx * w) / w) ** 2 + ((yy - fy * h) / h) ** 2)
m = np.clip((d - 0.12) / 0.3, 0, 1)[..., None]
a = a * (1 - m) + blur * m
# bloom
bl = np.asarray(Image.fromarray((np.clip(a - 0.6, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(28))).astype(np.float32) / 255.0
a = np.clip(a + bl * 0.6, 0, 1)
# vignette
v = 1.0 - 0.55 * np.clip(np.sqrt(((xx - w * 0.5) / (w * 0.62)) ** 2 + ((yy - h * 0.5) / (h * 0.68)) ** 2) - 0.35, 0, 1)
a = a * v[..., None]
Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)).save(out, quality=88, optimize=True)
print("wrote", out)
