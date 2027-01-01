#!/usr/bin/env python3
"""Draw the tileable detail textures of Models/Effects/pbr/textures.

Each picture holds RG: surface slope, B: roughness, A: brightness, all around
0.5 (see pbr-surface.frag). Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), '../../Models/Effects/pbr/textures')
N = 512
rng = np.random.default_rng(404)
fy, fx = np.meshgrid(np.fft.fftfreq(N) * N, np.fft.fftfreq(N) * N, indexing='ij')


def noise(lo, hi, stretch=1.0):
    """Tileable noise between two frequencies (cycles per tile), unit variance"""
    f = np.hypot(fx * stretch, fy)
    band = np.exp(-(np.log(np.maximum(f, 1e-3) / np.sqrt(lo * hi)) / np.log(hi / lo) * 2) ** 2)
    band[0, 0] = 0
    h = np.fft.ifft2(np.fft.fft2(rng.standard_normal((N, N))) * band).real
    return h / h.std()


def cells(count):
    """Tileable distances to the nearest and second nearest of some random points"""
    k = int(np.sqrt(count)); g = np.arange(k)
    pts = (np.stack(np.meshgrid(g, g), -1).reshape(-1, 2) + rng.random((k * k, 2)) * 0.9) / k
    pts = np.concatenate([pts + (i, j) for i in (-1, 0, 1) for j in (-1, 0, 1)])
    pts = pts[((pts > -1.5 / k * 2) & (pts < 1 + 1.5 / k * 2)).all(1)]
    c = (np.arange(N) + 0.5) / N
    d1 = np.full((N, N), 9.0); d2 = d1.copy()
    for px, py in pts:
        d = np.hypot(c[None, :] - px, c[:, None] - py)
        d2 = np.minimum(d2, np.maximum(d, d1)); d1 = np.minimum(d1, d)
    return d1 * k, d2 * k


def save(name, height, rough, bright, slope=1.0):
    """height in pixels of this tile; slope scales it so that the steepest 1 % just fits"""
    gx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) / 2
    gy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) / 2
    k = slope / np.percentile(np.hypot(gx, gy), 99)
    chan = [gx * k * 0.5, -gy * k * 0.5, rough * 0.5, bright * 0.5]
    img = np.clip(np.stack(chan, -1) + 0.5, 0, 1)
    img[..., 1] = img[..., 1]
    Image.fromarray((img * 255 + 0.5).astype(np.uint8)).save(os.path.join(OUT, name + '.png'), optimize=True)


def unit(a):
    a = a - a.mean()
    return a / np.abs(a).max()


os.makedirs(OUT, exist_ok=True)
# Injection moulded plastic: a fine, soft pebble grain
d1, d2 = cells(3600)
pebble = np.minimum(d2 - d1, 0.45)
save('grain', pebble * 2 + 0.08 * noise(60, 160), unit(-pebble), unit(pebble) * 0.6 + 0.1 * noise(2, 6))
# Leather: larger cells with creases between them, and wrinkles
d1, d2 = cells(900)
pore = 1 - np.exp(-((d2 - d1) / 0.22) ** 2)
h = pore * (1 + 0.15 * noise(20, 50)) + 0.35 * noise(3, 9) + 0.05 * noise(80, 200)
save('leather', h, unit(-pore) + 0.12 * noise(2, 6), unit(pore) * 0.7 + 0.12 * noise(2, 7))
# Microfibre (Alcantara): short nap lying in changing directions
nap = noise(50, 200) + 0.5 * noise(3, 10)
save('microfibre', nap, 0.15 * noise(3, 10), 0.22 * noise(2, 9) + 0.15 * noise(60, 200))
# Woven cloth, 2/2 twill
u, v = np.meshgrid(np.arange(N), np.arange(N)); t = 8
iu, iv = u // t, v // t
over = ((iu + iv) % 4) < 2
cu, cv = (u % t + 0.5) / t - 0.5, (v % t + 0.5) / t - 0.5
yarn = np.where(over, np.cos(cv * np.pi) * (0.75 + 0.25 * np.cos(cu * np.pi)), np.cos(cu * np.pi) * (0.75 + 0.25 * np.cos(cv * np.pi)) * 0.9)
save('cloth', yarn * 3 + 0.15 * noise(80, 220), 0.1 * noise(20, 60), unit(yarn) * 0.9 + 0.12 * noise(3, 12))
# Carpet: loose tufts
save('carpet', noise(30, 110) + 0.4 * noise(100, 240), 0.1 * noise(5, 20), 0.35 * noise(25, 90) + 0.12 * noise(2, 6))
# Brushed metal: scratches along the first axis
scratch = noise(40, 250, stretch=40)
save('brushed', scratch, 0.35 * noise(20, 200, stretch=40), 0.25 * noise(20, 200, stretch=40))
# Rubber and cast parts: fine, irregular
save('rough', noise(40, 200) + 0.5 * noise(8, 30), 0.3 * noise(3, 20), 0.2 * noise(3, 30))

# Seat cover, laid out for the seat pictures: bolsters left and right of the insert
# between u = 0.23 and 0.77. Piped seams with a twin stitch, and quilting across the insert.
S = 1024
u, v = np.meshgrid((np.arange(S) + 0.5) / S, (np.arange(S) + 0.5) / S)
h = np.zeros((S, S)); occ = np.ones((S, S))
for edge in (0.23, 0.77):
    d = np.abs(u - edge); h -= 7 * np.exp(-(d / 0.0045) ** 2); h += 2.5 * np.exp(-((d - 0.014) / 0.008) ** 2); occ -= 0.55 * np.exp(-(d / 0.005) ** 2)
    for s in (-0.017, 0.017):
        on = (np.abs(u - edge - s) < 0.0026) & ((v * 72) % 1 < 0.72); h += 1.6 * on
insert = (u > 0.24) & (u < 0.76)
q = np.abs((v * 9) % 1 - 0.5)           # 0 in the middle of a cushion, 0.5 at the seam between two
h += insert * (5 * np.sqrt(np.clip(1 - (q * 2) ** 2.6, 0, 1)) - 5); occ -= insert * 0.35 * np.exp(-((0.5 - q) / 0.03) ** 2)
h = np.asarray(Image.fromarray(h.astype(np.float32)).resize((S, S), Image.BOX)); k = np.exp(-np.arange(-4, 5) ** 2 / 3.0); k /= k.sum()
for ax in (0, 1): h = sum(w * np.roll(h, i - 4, ax) for i, w in enumerate(k))
gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) / 2; gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) / 2
n = np.stack([-gx, -gy, np.ones_like(h)], -1); n[..., :2] *= 0.8; n /= np.linalg.norm(n, axis=-1, keepdims=True)
Image.fromarray(((n * 0.5 * 254 / 255 + 128 / 255)[::-1] * 255 + 0.5).astype(np.uint8)).save(os.path.join(OUT, 'seat-normal.png'), optimize=True)
Image.fromarray((np.stack([occ, np.ones_like(occ), np.ones_like(occ)], -1)[::-1] * 255 + 0.5).clip(0, 255).astype(np.uint8)).save(os.path.join(OUT, 'seat-orm.png'), optimize=True)
