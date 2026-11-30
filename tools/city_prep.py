"""City kit textures (run after city_kit_bake --dump). Builds:
  assets/city/hk_array.png  : 256x256 layers stacked vertically (Hong Kong street materials)
  assets/city/cy_array.png  : 1024x1024 layers (cyberpunk facades + generated ad atlases)
  assets/city/materials.json: surface name -> {layer, tint, emit}
Branded / real-person / real-photo content in the source packs is replaced by generated art with
invented names (see REPLACE_HK, CY_PATCHES, ad atlases)."""
import json, os, random, glob
from PIL import Image, ImageDraw, ImageFont, ImageFilter
Image.MAX_IMAGE_PIXELS = None
SRC = "/tmp/claude-0/sp/citytex"
OUT = "/home/user/traffic-rider-clone-but-better/assets/city"
INTER = "/home/user/traffic-rider-clone-but-better/assets/fonts/InterDisplay-BlackItalic.otf"
INTER2 = "/home/user/traffic-rider-clone-but-better/assets/fonts/Inter-SemiBold.otf"
JP = "/usr/share/fonts/truetype/fonts-japanese-gothic.ttf"
R = random.Random(7)
BRANDS = ["KAIJU COLA", "NEON NOODLE", "VOLTEX", "HYPERDRIVE", "ORBITAL", "SAKURA AIR", "NEXA",
          "ZENITH BANK", "RAMEN 24H", "PIXEL CAFE", "MOTO-X", "ARCADE", "HOTEL LUNA", "SYNTHWAVE",
          "QUANTA", "METRO ONE", "SOLARIS", "AURORA", "CHROME", "VELOCITY", "NOVA TECH", "KITSUNE",
          "BLADE", "TURBO", "SKYLINE", "OMEGA", "RAPID", "LUMEN", "ECHO", "HALO"]
JPW = ["ネオン", "ラーメン", "カフェ", "ホテル", "未来", "電気", "夜市", "速度", "東京", "光"]
NEON = [(255, 40, 140), (40, 220, 255), (255, 200, 40), (140, 80, 255), (60, 255, 140), (255, 90, 40)]

def font(p, s):
    return ImageFont.truetype(p, s)

def fit_text(d, text, fpath, box_w, box_h):
    s = box_h
    while s > 6:
        f = font(fpath, s)
        b = d.textbbox((0, 0), text, font=f)
        if b[2] - b[0] <= box_w and b[3] - b[1] <= box_h:
            return f, b
        s = int(s * 0.9)
    f = font(fpath, 6)
    return f, d.textbbox((0, 0), text, font=f)

def glow_text(img, xy, text, f, col):
    lay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(lay)
    d.text(xy, text, font=f, fill=col + (255,))
    g = lay.filter(ImageFilter.GaussianBlur(max(2, f.size // 8)))
    img.alpha_composite(g)
    img.alpha_composite(g)
    d2 = ImageDraw.Draw(img)
    d2.text(xy, text, font=f, fill=tuple(min(255, c + 120) for c in col) + (255,))

def ad_panel(w, h, seed):
    r = random.Random(seed)
    c1 = NEON[r.randrange(len(NEON))]
    c2 = NEON[r.randrange(len(NEON))]
    im = Image.new("RGBA", (w, h), (8, 8, 14, 255))
    d = ImageDraw.Draw(im)
    style = r.randrange(4)
    # background: gradient / stripes / grid
    for y in range(h):
        t = y / max(h - 1, 1)
        base = tuple(int(a * (1 - t) * 0.35 + b * t * 0.25) for a, b in zip(c1, c2))
        d.line([(0, y), (w, y)], fill=base + (255,))
    if style == 1:
        for x in range(0, w, max(6, w // 12)):
            d.line([(x, 0), (x + h // 2, h)], fill=tuple(c // 3 for c in c2) + (255,), width=max(1, w // 60))
    elif style == 2:
        step = max(6, min(w, h) // 8)
        for x in range(0, w, step):
            d.line([(x, 0), (x, h)], fill=(30, 30, 50, 255))
        for y in range(0, h, step):
            d.line([(0, y), (w, y)], fill=(30, 30, 50, 255))
    elif style == 3:
        cx, cy = r.randrange(w), r.randrange(h)
        for k in range(6, 0, -1):
            rr = int(min(w, h) * 0.12 * k)
            d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=tuple(c // (k + 1) for c in c1) + (255,), width=max(1, rr // 10))
    text = r.choice(BRANDS)
    vertical = h > w * 1.8
    if vertical:
        jp = r.choice(JPW)
        cell = w
        f, _ = fit_text(d, jp[0], JP, int(cell * 0.8), int(cell * 0.8))
        y = int(h * 0.06)
        for ch in jp:
            if y + cell > h:
                break
            glow_text(im, (int(w * 0.1), y), ch, f, c1)
            y += int(cell * 0.95)
    else:
        f, b = fit_text(d, text, INTER, int(w * 0.86), int(h * (0.36 if h > w * 0.4 else 0.6)))
        x = (w - (b[2] - b[0])) // 2 - b[0]
        y = int(h * 0.18) - b[1] if h > w * 0.4 else (h - (b[3] - b[1])) // 2 - b[1]
        glow_text(im, (x, y), text, f, c1)
        if h > w * 0.4:
            sub = r.choice(["OPEN 24H", "NOW ON", "NEW", "LIVE", "PLAY", "FAST", "SALE", "2077", "LEVEL UP"])
            f2, b2 = fit_text(d, sub, INTER2, int(w * 0.6), int(h * 0.14))
            glow_text(im, ((w - (b2[2] - b2[0])) // 2 - b2[0], int(h * 0.68)), sub, f2, c2)
            jp = r.choice(JPW)
            f3, b3 = fit_text(d, jp, JP, int(w * 0.5), int(h * 0.12))
            d.text(((w - (b3[2] - b3[0])) // 2, int(h * 0.52)), jp, font=f3, fill=(230, 230, 240, 255))
    d.rectangle([0, 0, w - 1, h - 1], outline=c1 + (255,), width=max(1, min(w, h) // 40))
    return im

def ad_atlas(size, seed):
    """Fills the atlas with panels of random sizes (any UV rectangle lands on a full design)."""
    r = random.Random(seed)
    im = Image.new("RGBA", (size, size), (5, 5, 10, 255))
    y = 0
    while y < size:
        rh = r.choice([size // 16, size // 10, size // 8, size // 6])
        x = 0
        while x < size:
            rw = r.choice([rh, rh * 2, rh * 3, rh // 2 if rh > 40 else rh])
            rw = min(rw, size - x)
            rr = min(rh, size - y)
            if rw > 8 and rr > 8:
                im.paste(ad_panel(rw, rr, r.randrange(1 << 30)), (x, y))
            x += rw
        y += rh
    return im.convert("RGB")

def storefront(w, h, seed):
    r = random.Random(seed)
    im = Image.new("RGBA", (w, h), (20, 20, 24, 255))
    d = ImageDraw.Draw(im)
    band = max(6, h // 4)
    c = NEON[r.randrange(len(NEON))]
    d.rectangle([0, 0, w, band], fill=(15, 15, 20, 255))
    name = r.choice(BRANDS)
    f, b = fit_text(d, name, INTER, int(w * 0.8), int(band * 0.8))
    glow_text(im, ((w - (b[2] - b[0])) // 2 - b[0], (band - (b[3] - b[1])) // 2 - b[1]), name, f, c)
    # shop windows
    n = max(1, w // max(1, h))
    for k in range(n * 2):
        x0 = int(w * k / (n * 2)) + 2
        x1 = int(w * (k + 1) / (n * 2)) - 2
        warm = (int(170 + r.random() * 60), int(130 + r.random() * 60), int(80 + r.random() * 40))
        d.rectangle([x0, band + 4, x1, h - 4], fill=warm + (255,))
        d.rectangle([x0, band + 4, x1, h - 4], outline=(40, 40, 40, 255), width=2)
    return im.convert("RGB")

os.makedirs(OUT, exist_ok=True)
materials = {}

# ---------------- Hong Kong street pack ----------------
REPLACE_HK = {"material_041_28": "poster", "material_041_93": "poster", "material_041_85": "skyline", "material_041_57": "poster"}
EMIT_HK = {"material_041_61": 1.4, "material_041_62": 1.4, "material_041_70": 1.4, "material_041_66": 2.0,
           "material_041_25": 0.8, "material_041_73": 1.2, "material_041_30": 0.9, "material_041_31": 0.9,
           "material_041_60": 0.8, "material_041_87": 0.8, "material_041_88": 0.8}
hk_files = sorted(glob.glob(f"{SRC}/hk__*.png"))
layers = []
for i, f in enumerate(hk_files):
    key = os.path.basename(f)[4:-4]
    im = Image.open(f).convert("RGB")
    if key in REPLACE_HK:
        if REPLACE_HK[key] == "poster":
            im = ad_panel(256, 256, hash(key) & 0xffff).convert("RGB")
        else:
            sky = Image.new("RGB", (256, 256))
            d = ImageDraw.Draw(sky)
            for y in range(256):
                d.line([(0, y), (256, y)], fill=(40 + y // 6, 50 + y // 5, 80 + y // 6))
            rr = random.Random(3)
            x = 0
            while x < 256:
                bw = rr.randrange(14, 40); bh = rr.randrange(60, 220)
                d.rectangle([x, 256 - bh, x + bw, 256], fill=(30, 34, 44))
                for wy in range(256 - bh + 6, 252, 8):
                    for wx in range(x + 3, x + bw - 3, 6):
                        if rr.random() < 0.4:
                            d.rectangle([wx, wy, wx + 2, wy + 3], fill=(200, 190, 140))
                x += bw + rr.randrange(0, 6)
            im = sky
    im = im.resize((256, 256), Image.LANCZOS)
    if im.size[0] < 256:
        im = im.filter(ImageFilter.UnsharpMask(1.5, 60))
    layers.append(im)
    materials["hk__" + key] = {"layer": i, "tint": [1, 1, 1], "emit": EMIT_HK.get(key, 0.0)}
strip = Image.new("RGB", (256, 256 * len(layers)))
for i, im in enumerate(layers):
    strip.paste(im, (0, 256 * i))
strip.save(f"{OUT}/hk_array.png", optimize=True)
materials["hk__Merged_materials"] = {"layer": 255, "tint": [0.6, 0.6, 0.6], "emit": 0.0}
print("hk layers", len(layers))

# ---------------- cyberpunk pack ----------------
CY_PATCHES = [(1024, 118, 1550, 250), (1572, 152, 1664, 296), (1279, 726, 1309, 752), (1028, 756, 1519, 836),
              (1804, 655, 2029, 720), (1796, 880, 1882, 962), (1169, 935, 1204, 955), (1274, 1039, 1354, 1076),
              (1760, 1247, 2021, 1427), (270, 30, 684, 262), (735, 100, 1024, 250), (790, 940, 950, 995),
              (616, 1246, 985, 1394)]
fac = Image.open(f"{SRC}/cy__Material.004.png").convert("RGB")
for k, (x0, y0, x1, y1) in enumerate(CY_PATCHES):
    fac.paste(storefront(x1 - x0, y1 - y0, 100 + k), (x0, y0))
cy_layers = [fac.resize((1024, 1024), Image.LANCZOS),
             Image.open(f"{SRC}/cy__Material.005.png").convert("RGB").resize((1024, 1024), Image.LANCZOS),
             ad_atlas(1024, 11), ad_atlas(1024, 23)]
strip = Image.new("RGB", (1024, 1024 * len(cy_layers)))
for i, im in enumerate(cy_layers):
    strip.paste(im, (0, 1024 * i))
strip.save(f"{OUT}/cy_array.png", optimize=True)
fac.save("/tmp/claude-0/sp/cy_facade_clean.png")
cy_map = {
    "Material.004": (100, [1, 1, 1], 0.0), "Material.009": (100, [1, 1, 1], 0.0),
    "Material.005": (101, [1, 1, 1], 0.0),
    "Material.001": (102, [1, 1, 1], 1.6), "Material.007": (103, [1, 1, 1], 1.8),
    "Material.002": (102, [1, 1, 1], 1.8), "Material.008": (103, [1, 1, 1], 1.8),
    "chrom": (255, [0.45, 0.48, 0.52], 0.0), "Material.006": (255, [0.3, 0.42, 0.58], 0.0),
    "glass_01": (255, [0.1, 0.11, 0.15], 0.0), "metal_black": (255, [0.06, 0.06, 0.07], 0.0),
    "metal_gray": (255, [0.22, 0.24, 0.27], 0.0), "advertising_screens_texture_01": (255, [0.18, 0.18, 0.19], 0.0),
    "Material.003": (255, [0.2, 0.2, 0.21], 0.0),
}
for k, (layer, tint, emit) in cy_map.items():
    materials["cy__" + k] = {"layer": layer, "tint": tint, "emit": emit}
json.dump(materials, open(f"{OUT}/materials.json", "w"), indent=1)
print("done", len(materials))
