#!/usr/bin/env python3
"""Shape of the headlamp for Models/Effects/Shaders/pbr-headlamp.frag.

Seen from the front, each texel tells how far it lies inside the opening of the
reflector (red: -20 mm to 107.5 mm) and which way the closest edge is (green,
blue: unit vector away from it). Outside of the opening runs the silver frame.
Reads the glass from the finished model, so run build_models.py before.
"""
import os
from collections import Counter
import numpy as np
from PIL import Image
import ac3d

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'Models')
LOW, SIZE = np.array((0.40, 0.63)), np.array((0.34, 0.25))     # y and z of the picture, also in the shader
WIDTH, HEIGHT = 272, 200
FRAME, FOOT, ROUND = 0.0200, 0.0035, 0.030     # width of the frame, of its lower edge, rounding of the corners


def outline():
    """Edge of the right lamp's glass, seen from the front"""
    _, root = ac3d.read(os.path.join(ROOT, 'followme-next.ac'))
    o, off = next((o, off) for o, _, off in ac3d.walk(root) if o.name == 'head_lights' and len(o.v))
    v = np.round(o.v + off, 4)
    points, idx = np.unique(v, axis=0, return_inverse=True)
    edges = Counter()
    for s in o.surfs:
        r = [int(idx[i]) for i in s[2]]
        edges.update(frozenset(e) for e in zip(r, r[1:] + r[:1]))
    yz = np.c_[-points[:, 2], points[:, 1]]
    e = np.array([tuple(k) for k, n in edges.items() if n == 1 and len(k) == 2])
    return yz[e[yz[e, 0].mean(1) > 0]]


def distance(p, edges):
    a, b = edges[:, 0], edges[:, 1]; d = b - a
    t = np.clip(((p[:, None] - a) * d).sum(-1) / (d * d).sum(-1), 0, 1)
    return np.linalg.norm(p[:, None] - a - t[..., None] * d, axis=-1).min(1)


def inside(p, edges):
    a, b = edges[:, 0], edges[:, 1]; y, z = p[:, None, 0], p[:, None, 1]
    cross = (a[:, 1] > z) != (b[:, 1] > z)
    dz = np.where(cross, b[:, 1] - a[:, 1], 1)
    return (cross & (y < a[:, 0] + (z - a[:, 1]) / dz * (b[:, 0] - a[:, 0]))).sum(1) % 2 == 1


def smooth_min(a, b, r):
    h = np.maximum(r - np.abs(a - b), 0) / r
    return np.minimum(a, b) - h * h * r / 4


edges = outline()
foot = (edges[..., 1].max(1) < 0.675) & (np.abs(edges[:, 1, 1] - edges[:, 0, 1]) < 0.3 * np.abs(edges[:, 1, 0] - edges[:, 0, 0]))
u, w = np.meshgrid((np.arange(WIDTH) + 0.5) / WIDTH, (np.arange(HEIGHT) + 0.5) / HEIGHT)
p = LOW + np.c_[u.ravel(), w.ravel()] * SIZE
side = np.where(inside(p, edges), 1, -1)
order = np.argsort(edges[foot].mean(1)[:, 0]); line = edges[foot].mean(1)[order]
above = p[:, 1] - np.interp(p[:, 0], line[:, 0], line[:, 1])
around = np.where((side < 0) & (above < 0), np.abs(distance(p, edges[~foot])), side * distance(p, edges[~foot]))
d = smooth_min(around - FRAME, above - FOOT, ROUND).reshape(HEIGHT, WIDTH)
for _ in range(40):      # the glass is a polygon
    q = np.pad(d, 1, mode='edge'); d = (q[1:-1, 1:-1] * 4 + q[:-2, 1:-1] + q[2:, 1:-1] + q[1:-1, :-2] + q[1:-1, 2:]) / 8
dz, dy = np.gradient(d, SIZE[1] / HEIGHT, SIZE[0] / WIDTH)
n = np.maximum(np.hypot(dy, dz), 1e-6)
rgb = np.stack([(d + 0.020) / 0.1275, dy / n * 0.5 + 0.5, dz / n * 0.5 + 0.5], -1)
Image.fromarray((np.clip(rgb, 0, 1) * 255 + 0.5).astype(np.uint8)[::-1]).save(os.path.join(ROOT, 'Effects', 'pbr', 'textures', 'headlamp.png'), optimize=True)
print('opening %.0f x %.0f mm, up to %.0f mm inside' % (np.ptp(p[d.ravel() > 0, 0]) * 1e3, np.ptp(p[d.ravel() > 0, 1]) * 1e3, d.max() * 1e3))
