#!/usr/bin/env python3
"""Bake the ambient occlusion of the car into two small 3D textures.

    python3 dev/next/bake_ao.py [ev | limo]

Run it after build_models.py whenever the body or the seats change shape. The
surroundings of 128 x 64 x 64 points in and around the car are sampled with 192
rays each (ao_rays.c, about ten seconds on four cores). pbr-common.glsl reads
the result, so no part needs texture coordinates or a light map of its own.
Needs numpy, Pillow and a C compiler."""
import os
import subprocess
import sys
import tempfile
import numpy as np
from PIL import Image
import ac3d
from smooth import triangulate

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '../../Models/')
CABIN = 'Interior/InteriorX/404Design2025-next.ac'
NX, NY, NZ = 128, 64, 64

# model, suffix of the textures, length of the volume and of the car in meters
for model, suffix, volume, length in (('followme-next.ac', '', 4.4, 3.86), ('followme-limo-next.ac', 'limo-', 5.9, 5.38)):
    if len(sys.argv) > 1 and (sys.argv[1] == 'limo') != bool(suffix): continue
    soup = []
    for f in (model, CABIN):
        for o, path, off in ac3d.walk(ac3d.read(ROOT + f)[1]):
            if not len(o.v) or o.name.startswith(('glass_', 'Cone')) or 'inside_' in o.name: continue
            v = o.v + off; v = np.stack([v[:, 0], -v[:, 2], v[:, 1]], 1)    # AC3D's y-up to x back, y right, z up
            for flags, _, idx, _ in o.surfs:
                if flags & 15 or len(idx) < 3: continue
                for t in triangulate(v, idx): soup.append(v[[idx[c] for c in t]].ravel())
    soup = np.array(soup, np.float32); print(len(soup), 'triangles')
    with tempfile.TemporaryDirectory() as tmp:
        exe, src, dst = (os.path.join(tmp, n) for n in ('rays', 'in', 'out'))
        subprocess.check_call(['cc', '-O3', '-ffast-math', '-o', exe, os.path.join(HERE, 'ao_rays.c'), '-lm', '-lpthread'])
        with open(src, 'wb') as f: f.write(np.int32(len(soup)).tobytes()); f.write(soup.tobytes())
        subprocess.check_call(['nice', exe, src, dst, str(volume), str(length)])
        a = np.fromfile(dst, np.uint8).reshape(NX, NZ, NY, 6)
    # One slice per step along the car, side by side, with the roof at the top
    a = a[:, ::-1].transpose(1, 0, 2, 3).reshape(NZ, NX * NY, 6)
    for n, part in (('pos', a[..., :3]), ('neg', a[..., 3:])):
        Image.fromarray(part).save(os.path.join(ROOT, 'Effects/pbr/textures/ao-%s%s.png' % (suffix, n)), optimize=True)
