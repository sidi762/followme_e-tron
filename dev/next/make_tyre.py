#!/usr/bin/env python3
"""Draw the tyre: tyre.png (color), tyre-normal.png and tyre-orm.png.

The picture covers half the circumference (0.92 m) by the path from the rim
over the sidewall (lower quarter) and across the tread. Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, '../../Models/Effects/pbr/textures/')
W, H, SIDE = 2048, 1024, 256
rng = np.random.default_rng(225)
h = np.zeros((H, W))                    # height in mm, row 0 is the rim
x = np.arange(W); y = np.arange(H)[:, None]

# Sidewall
s = y[:SIDE] / SIDE
h[:SIDE] += 0.5 * np.exp(-((s - 0.17) / 0.02) ** 2) + 0.6 * np.exp(-((s - 0.88) / 0.025) ** 2)
h[:SIDE] += np.where((s > 0.22) & (s < 0.27), 0.22 * (np.sin(x * 2 * np.pi / 8) > 0), 0)
im = Image.new('L', (W * 2, SIDE * 2), 0); d = ImageDraw.Draw(im)
def text(s, cx, cy, size, track=0):
    f = ImageFont.truetype(os.path.join(HERE, '../../Fonts/Orbitron/Orbitron-Black.ttf') if os.path.exists(os.path.join(HERE, '../../Fonts/Orbitron/Orbitron-Black.ttf')) else '/System/Library/Fonts/Supplemental/Arial Black.ttf', size)
    w = sum(d.textlength(c, f) + track for c in s); px = cx - w / 2
    for c in s: d.text((px, cy), c, 255, font=f, anchor='lm'); px += d.textlength(c, f) + track
text('FOLLOWME', 800, 290, 120, 26); text('e-tron', 1690, 292, 84, 8); text('225/45 R17 94W', 2760, 290, 92, 12)
text('TUBELESS   RADIAL   TREADWEAR 300  TRACTION AA  TEMPERATURE A', 1300, 412, 30, 3); text('OUTSIDE', 3620, 290, 56, 8)
letters = np.asarray(im.resize((W, SIDE), Image.LANCZOS), float)[::-1] / 255     # tops towards the shoulder
h[:SIDE] += 0.7 * np.asarray(Image.fromarray((letters * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.7)), float) / 255

# Tread: four grooves along, sipes and slots across, with slightly varied pitch
t = (y[SIDE:] - SIDE) / (H - SIDE)
groove = np.zeros((H - SIDE, W))
for c, w in ((0.235, 0.019), (0.415, 0.022), (0.585, 0.022), (0.765, 0.019)): groove = np.maximum(groove, np.clip((w - np.abs(t - c)) / 0.006, 0, 1))
pitches = np.repeat([1, 1.12, 0.9, 1.05, 0.94, 1.1, 0.88, 1.01], 4) + 0; pitches = pitches[rng.permutation(len(pitches))]; edges = np.concatenate([[0], np.cumsum(pitches)]); edges *= W / edges[-1]
phase = np.interp(x, edges, np.arange(len(edges)))[None]
def slots(ph, lo, hi, width, depth):
    q = np.abs((ph + 0.5) % 1 - 0.5)
    return np.where((t > lo) & (t < hi), np.clip((width - q) / 0.02, 0, 1) * depth, 0)
lean = (t - 0.5)
groove = np.maximum(groove, slots(phase + 1.6 * np.abs(lean), 0.0, 0.16, 0.075, 0.85)); groove = np.maximum(groove, slots(phase + 1.6 * np.abs(lean) + 0.5, 0.84, 1.0, 0.075, 0.85))
groove = np.maximum(groove, slots(phase * 2 + 3.0 * np.abs(lean), 0.0, 0.215, 0.030, 0.6)); groove = np.maximum(groove, slots(phase * 2 + 3.0 * np.abs(lean), 0.785, 1.0, 0.030, 0.6))
groove = np.maximum(groove, slots(phase * 2 + 4.2 * lean, 0.255, 0.393, 0.032, 0.6)); groove = np.maximum(groove, slots(phase * 2 - 4.2 * lean, 0.607, 0.745, 0.032, 0.6))
groove = np.maximum(groove, slots(phase + 2.4 * lean, 0.440, 0.56, 0.030, 0.5))
h[SIDE:] -= 3.0 * groove
noise = np.asarray(Image.fromarray((rng.random((H, W)) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.2)), float) / 255 - 0.5
blot = np.asarray(Image.fromarray((rng.random((H // 32, W // 32)) * 255).astype(np.uint8)).resize((W, H), Image.BICUBIC), float) / 255 - 0.5
h += 0.25 * noise

mm = 1.85e3 / 2 / W, 310.0 / H      # size of a pixel
gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) / (2 * mm[0]); gy = np.gradient(h, axis=0) / mm[1]
n = np.stack([-gx, -gy, np.ones_like(h)], -1) * 1.0; n[..., :2] *= 0.8; n /= np.linalg.norm(n, axis=-1, keepdims=True)
deep = np.clip(-h / 3, 0, 1)
wear = np.zeros((H, W)); wear[SIDE:] = (1 - groove) * np.clip(1 - (np.abs(t - 0.5) / 0.5) ** 8, 0, 1)
col = 0.135 + 0.05 * wear + 0.035 * blot + 0.03 * noise - 0.05 * deep; col[:SIDE] += 0.035 * letters
rgb = np.stack([col, col, col * 0.99], -1)
occ = 1 - 0.75 * deep; rough = np.clip(0.80 + 0.10 * wear + 0.10 * blot, 0, 1); rough[:SIDE] -= 0.16
def save(a, name): Image.fromarray((np.clip(a, 0, 1)[::-1] * 255 + 0.5).astype(np.uint8)).save(OUT + name, optimize=True)
save(rgb, 'tyre.png'); save(n * 0.5 * 254 / 255 + 128 / 255, 'tyre-normal.png'); save(np.stack([occ, rough, np.zeros_like(occ)], -1), 'tyre-orm.png')
