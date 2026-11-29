"""Generate the tyre-smoke flipbook (assets/fx/smoke_flipbook.png): 8x8 frames of a billowing
smoke puff. Density = radial falloff x domain-warped 3D fractal noise; the third noise axis is
time, so the puff boils and expands from frame to frame. Lit from above with a cheap
self-shadow (density accumulated towards the light), stored as RGB = light, A = density.
Usage: python3 tools/gen_smoke_flipbook.py [out.png]"""
import sys
import numpy as np
from PIL import Image

N = 128          # frame size
GRID = 8         # 8x8 frames
rng = np.random.default_rng(7)
PERM = rng.permutation(256)
PERM = np.concatenate([PERM, PERM])
GRAD = rng.normal(size=(256, 3))
GRAD /= np.linalg.norm(GRAD, axis=1, keepdims=True)

def _fade(t):
    return t * t * t * (t * (t * 6 - 15) + 10)

def perlin3(x, y, z):
    xi, yi, zi = np.floor(x).astype(int) & 255, np.floor(y).astype(int) & 255, np.floor(z).astype(int) & 255
    xf, yf, zf = x - np.floor(x), y - np.floor(y), z - np.floor(z)
    u, v, w = _fade(xf), _fade(yf), _fade(zf)
    def g(ix, iy, iz, dx, dy, dz):
        h = PERM[PERM[PERM[ix] + iy] + iz]
        gr = GRAD[h]
        return gr[..., 0] * dx + gr[..., 1] * dy + gr[..., 2] * dz
    n000 = g(xi, yi, zi, xf, yf, zf)
    n100 = g(xi + 1, yi, zi, xf - 1, yf, zf)
    n010 = g(xi, yi + 1, zi, xf, yf - 1, zf)
    n110 = g(xi + 1, yi + 1, zi, xf - 1, yf - 1, zf)
    n001 = g(xi, yi, zi + 1, xf, yf, zf - 1)
    n101 = g(xi + 1, yi, zi + 1, xf - 1, yf, zf - 1)
    n011 = g(xi, yi + 1, zi + 1, xf, yf - 1, zf - 1)
    n111 = g(xi + 1, yi + 1, zi + 1, xf - 1, yf - 1, zf - 1)
    x1 = n000 + u * (n100 - n000); x2 = n010 + u * (n110 - n010)
    x3 = n001 + u * (n101 - n001); x4 = n011 + u * (n111 - n011)
    y1 = x1 + v * (x2 - x1); y2 = x3 + v * (x4 - x3)
    return y1 + w * (y2 - y1)

def fbm(x, y, z, octaves=5):
    s, a, f = 0.0, 0.5, 1.0
    for _ in range(octaves):
        s = s + a * perlin3(x * f, y * f, z * f)
        a *= 0.5; f *= 2.03
    return s

BLOBS = []
_r = np.random.default_rng(11)
for i in range(40):
    ang = _r.uniform(0, 2 * np.pi)
    dist = _r.uniform(0.0, 0.52) ** 0.75
    BLOBS.append((np.cos(ang) * dist, np.sin(ang) * dist * 0.85, _r.uniform(0.13, 0.26), _r.uniform(-1, 1)))

def frame(t):
    """t: 0..1 life of the puff: a cluster of soft spheres drifting apart and swelling,
    surface-lit (normals from the height field), with boiling noise detail."""
    ys, xs = np.mgrid[0:N, 0:N]
    x = (xs + 0.5) / N * 2 - 1
    y = (ys + 0.5) / N * 2 - 1
    z = t * 1.3
    # noise warp of the sample position: lumpy, boiling outline
    wx = fbm(x * 2.0 + 3.1, y * 2.0, z, 3) * 0.12
    wy = fbm(x * 2.0, y * 2.0 + 7.7, z, 3) * 0.12
    px, py = x + wx, y + wy
    dens = np.zeros_like(x)
    spread = 0.65 + 0.55 * t
    for bx, by, br, rise in BLOBS:
        cx, cy = bx * spread, by * spread - 0.1 * t * (1 + rise)
        rr = br * (0.85 + 0.6 * t)
        dens += np.exp(-((px - cx) ** 2 + (py - cy) ** 2) / (rr * rr) * 1.5) * 0.7
    # two scales of erosion: broad billows and fine wisps
    det = fbm(x * 2.6 + 11.0, y * 2.6, z * 1.2, 4)
    det2 = fbm(x * 7.0 - 4.0, y * 7.0, z * 2.0, 3)
    dens = dens * (0.4 + det * 1.3) * (0.65 + det2 * 0.7) - (0.12 + 0.16 * t)
    d = np.clip(dens * 1.3, 0.0, 1.0)
    d = d ** 1.3
    d *= np.clip((1.0 - np.sqrt(x * x + y * y)) * 3.0, 0, 1)
    d *= 0.95 - 0.5 * t
    # gentle self-shadowing from the blurred density (top-left light), no hard shading
    from numpy.fft import fft2, ifft2, fftfreq
    f = fftfreq(N)
    k2 = f[:, None] ** 2 + f[None, :] ** 2
    hs = np.real(ifft2(fft2(d) * np.exp(-k2 * (N * 0.03) ** 2 * 19.7)))
    gy, gx = np.gradient(hs * N * 0.25)
    nrm = np.stack([-gx, -gy, np.ones_like(d)], -1)
    nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
    L = np.array([-0.45, -0.6, 0.66]); L /= np.linalg.norm(L)
    diff = np.clip((nrm * L).sum(-1), 0, 1)
    lum = 0.68 + 0.27 * diff + det2 * 0.05
    lum = np.clip(lum, 0, 1)
    return lum, np.clip(d, 0, 1)

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "assets/fx/smoke_flipbook.png"
    img = np.zeros((N * GRID, N * GRID, 4), np.float32)
    for i in range(GRID * GRID):
        lum, a = frame(i / (GRID * GRID - 1))
        r0, c0 = (i // GRID) * N, (i % GRID) * N
        img[r0:r0 + N, c0:c0 + N, 0] = lum
        img[r0:r0 + N, c0:c0 + N, 1] = lum
        img[r0:r0 + N, c0:c0 + N, 2] = lum * 1.02
        img[r0:r0 + N, c0:c0 + N, 3] = a
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGBA").save(out, optimize=True)
    print("wrote", out)

if __name__ == "__main__":
    main()
