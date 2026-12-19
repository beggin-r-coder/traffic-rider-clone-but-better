#!/usr/bin/env python3
"""Generates the tileable brush texture used by the Painted light model (original, procedural).

R: long directional strokes (breaks up the light/shadow terminator like a brush edge)
G: short round dabs (small value variation inside lit areas)
Both are band-pass filtered white noise built in the frequency domain, so the texture tiles exactly.
Run from the repository root: python3 tools/paint_brush.py
"""
import cv2
import numpy as np

N = 256
OUT = "assets/visuals/textures/brushes/pv_brush.png"


def bandpass(rng, f0, f1, aniso=1.0, angle=0.0):
    fy = np.fft.fftfreq(N)[:, None]
    fx = np.fft.fftfreq(N)[None, :]
    c, s = np.cos(angle), np.sin(angle)
    u = fx * c + fy * s
    v = -fx * s + fy * c
    r = np.sqrt((u / aniso) ** 2 + (v * aniso) ** 2) * N
    filt = np.exp(-((np.log(r + 1e-6) - np.log((f0 + f1) / 2)) ** 2) / (2 * 0.35 ** 2))
    filt[0, 0] = 0
    spec = np.fft.fft2(rng.standard_normal((N, N))) * filt
    img = np.real(np.fft.ifft2(spec))
    img = (img - img.mean()) / (img.std() + 1e-9)
    return np.clip(img * 0.18 + 0.5, 0, 1)


rng = np.random.default_rng(7)
strokes = bandpass(rng, 4, 10, aniso=3.5, angle=0.35) * 0.65 + bandpass(rng, 10, 24, aniso=2.5, angle=-0.2) * 0.35
dabs = bandpass(rng, 12, 30) * 0.7 + bandpass(rng, 30, 60) * 0.3
img = np.dstack([np.zeros_like(strokes) + 0.5, dabs, strokes])   # BGR
cv2.imwrite(OUT, (img * 255 + 0.5).astype(np.uint8))
print("wrote", OUT)
