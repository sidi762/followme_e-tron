#!/usr/bin/env python3
"""Build the FlightGear Next models from the modeller's AC3D files.

    python3 dev/next/build_models.py            all models
    python3 dev/next/build_models.py followme   only those with this in their name

The source files stay untouched. For every X.ac in MODELS this writes
X-next.ac beside it, which
  - keeps every object and group name, so all animations still find them
  - sorts the surfaces of each object into groups named pbr:<material>, which
    Models/Effects/pbr/materials.xml gives their materials
  - rounds the body, lamps, windows and wheels by curved subdivision (smooth.py)
  - opens a real gap with turned-in edges between the doors and the body
Run it again whenever the modeller sends a new file. Needs numpy."""
import os
import re
import sys
from collections import defaultdict
import numpy as np
import ac3d
from smooth import Mesh, weld

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../Models/')
GAP = 0.0019            # m, half the width of a shut line
DEPTH = 0.016           # m, how far its edges turn in
JAMB = 0.009            # m, how far the frame reaches under a door
X = 'Interior/InteriorX/'
MODELS = ['followme', 'followme-limo', X + '404Design', X + '404Design2', X + '404Design5', X + '404Design2023', X + '404Design2025',
          X + '404Design_offroad', X + 'luxury2', 'Interior/default/interior', 'Interior/luxury/interior', 'Interior/sport/interior',
          'Interior/race/interior', 'Interior/rearview_mirror']

# Parts that move on their own, by the names of the objects on them
PARTS = {'left door': r'^ldoor|^lmirror$|^indicater_ldoor$', 'right door': r'^rdoor|^fuckyou$|^rmirror$|^indicater_rdoor$',
         'rear left door': r'^door\.rl', 'rear right door': r'^door\.rr', 'charge flap': r'^chargegai'}


# The body is one mesh. These lines, which run along edges the modeller drew, divide it into the
# panels of the real van: (x, limit) pairs in the car's axes (x back, y right, z up), meters.
HOOD = np.array([(0.245, 0.533), (0.297, 0.537), (0.425, 0.548), (0.583, 0.557), (0.755, 0.567), (0.885, 0.573), (0.99, 0.577)])
FRONT_BUMPER = np.array([(0.35, 0.600), (0.39, 0.577), (0.43, 0.555), (0.50, 0.50)])
REAR_BUMPER = np.array([(3.385, 0.59), (3.44, 0.62), (3.50, 0.668), (3.60, 0.708), (3.80, 0.708)])
SLIDING_DOOR_TOP = np.array([(2.00, 1.580), (2.11, 1.585), (2.53, 1.602), (2.90, 1.615)])


STRETCH = 1.52          # m, by which the limousine is longer behind the front doors


def panel(p, limo=False):
    """Panel of the painted body at the centroid of a triangle"""
    x, y, z = p
    if limo and x > 2: x -= STRETCH
    at = lambda line: np.interp(x, line[:, 0], line[:, 1])
    if x < 0.97 and z > 0.655 and abs(y) < at(HOOD): return 'hood'
    if x < 0.50 and z < at(FRONT_BUMPER): return 'front bumper'
    if x > 3.385 and z < at(REAR_BUMPER): return 'rear bumper'
    if y > 0.4 and not limo and x > 2.01 and x < (2.766 if z < 1.02 else 2.870) and 0.335 < z < at(SLIDING_DOOR_TOP): return 'sliding door'
    return 'body'


def rgb(mat):
    m = re.search(r'rgb (\S+) (\S+) (\S+)', mat)
    return np.array([float(x) for x in m.groups()])


def emission(mat):
    return float(re.search(r'emis (\S+)', mat).group(1))


def trans(mat):
    return float(re.search(r'trans (\S+)', mat).group(1))


def texture_material(tex, uv):
    """Material of a surface from its picture, and from where in the picture it lies"""
    t = os.path.basename(tex).lower(); u, v = uv
    if t.startswith('steering_leather'):
        if v < 0.37 and u < 0.58: return 'brushed' if v < 0.13 and u < 0.16 else 'legend'
        return 'leather'
    if t.startswith('zuoyi1') or t == 'zuoyi_sport.png': return 'seat-microfibre' if 0.23 < u < 0.77 else 'seat-leather'
    if t == 'door_control.png':
        if v > 0.69: return 'microfibre'
        return ('leather' if u < 0.5 else 'brushed') if v > 0.40 else 'legend'
    for key, mat in (('leather', 'leather'), ('zuoyi', 'leather'), ('alcantara', 'microfibre'), ('carbon', 'carbon'), ('lasi', 'brushed'),
                     ('wood', 'wood'), ('dalishi', 'wood'), ('wenli', 'cloth'), ('yama', 'cloth'), ('laba', 'trim'), ('tyre', 'tyre'), ('pan.', 'disc'),
                     ('screen', 'screen'), ('dashboard', 'screen'), ('airconditioning', 'screen'), ('power.', 'screen'), ('voltage', 'screen'),
                     ('torque', 'screen'), ('time.', 'screen'), ('sunroof', 'legend'), ('interior_light', 'legend'), ('sos', 'legend')):
        if key in t: return mat
    return 'legend'


def material(name, path, tex, mat, uv):
    """Name of the material in Models/Effects/pbr, or None to leave the object to its own effect"""
    c = rgb(mat)
    if trans(mat) > 0.3 and not name.startswith(('glass_', 'Cone')):
        return 'clear' if c.min() > 0.5 else ('lamp-red' if c[0] > 2 * max(c[1], c[2]) else 'smoked')
    wheel = any(re.match(r'Tyre\d', p) for p in path + (name,))
    if name.startswith(('glass_', 'Cone')) or name in ('face', 'back'): return None
    if name == 'sign': return 'led-sign'
    if name == 'back_plate': return 'plate' if c.min() > 0.7 else 'trim'
    if name.startswith('autocrash_light'): return 'strip'
    if name == 'rear_foglight' or 'braking_lights' in name or name == 'redlight': return 'lamp-red'
    if name.startswith(('indicater_left', 'indicater_right')): return 'lamp-amber'
    if name.startswith('indicater_') and name.endswith('door'): return 'lamp-amber'
    if name.startswith('head_lights'): return 'head-lamp'
    if name.startswith('reverse_'): return 'lamp-clear'
    if name in ('lmirror', 'rmirror') or 'mirror_glass' in name: return 'mirror'
    if name in ('logo', 'door.rr_logo'): return 'chrome' if c.min() > 0.9 else 'gloss-plastic'
    if name == 'interior_light': return 'cabin-light'
    if name.startswith('kaqian'): return 'gloss-plastic'
    if 'zhou' in name or name == 'block': return 'dark-metal'
    if 'wiper' in name or any('wiper' in p for p in path): return 'rubber' if 'rubber' in name else 'trim'
    if name == 'Mesh76.004' and c.max() < 0.01: return 'headliner'
    if tex and ('Liveries/' in tex or tex.startswith('limo-')): return 'paint' if c.min() > 0.7 else ('trim' if uv[0] < 0.13 and uv[1] < 0.13 else 'door-trim')     # the swatch in the corner is for trim
    if tex and 'followmewheel' in tex: return 'alloy'
    if tex:
        m = texture_material(tex, uv)
        # a hand feels the finer grain of a steering wheel
        if m == 'leather' and (name in WHEELS or 'steering_leather' in tex): return 'wheel-leather'
        return m
    if np.allclose(c, (0.447368, 0, 0), atol=0.01): return 'lamp-red'
    if np.allclose(c, (0.768627, 0.576471, 0.0627), atol=0.01): return 'lamp-amber'
    if name in WHEELS and not tex: return 'satin' if c.min() > 0.5 else 'wheel-leather'
    if wheel:
        return 'alloy' if c.min() > 0.9 else ('dark-metal' if c.min() > 0.4 else 'gloss-plastic')
    if re.match(r'Mesh(37|39)', name): return 'carpet'
    if c.min() > 0.95: return 'satin'
    return 'trim'


BODIES = 'followme', 'followme-limo'
WHEELS = 'steer', 'steeringwheel', 'wheel_rim'


def amber_corner(root):
    """The turn signal of the Kangoo runs on below the headlamp to its outer edge.
    Hands it the strip of glass there, which the model counts to the headlamp."""
    nodes = [(o, off) for o, _, off in ac3d.walk(root) if len(o.v)]
    lamp, at = next((o, off) for o, off in nodes if o.name == 'head_lights')
    for side in (-1, 1):
        amber, off = next((o, off) for o, off in nodes if o.name in ('indicater_left', 'indicater_right')
                          and (o.v + off)[:, 0].max() < 0.5 and (o.v + off)[0, 2] * side > 0)
        v = lamp.v + at; top = (amber.v + off)[:, 1].max()
        points = {tuple(np.round(p, 4)): i for i, p in enumerate(amber.v + off)}
        new, mat = [], amber.surfs[0][1]

        def add(p):
            key = tuple(np.round(p, 4))
            if key not in points: points[key] = len(amber.v) + len(new); new.append(p - off)
            return points[key]

        keep, lower = [], []
        for f, m, idx, uv in lamp.surfs:
            p = v[idx]
            if (p[:, 2] * side).min() < 0.676 or p[:, 1].min() > top - 1e-4: keep.append((f, m, idx, uv)); continue
            for sign, out in ((1, keep), (-1, lower)):
                h, poly = sign * (p[:, 1] - top), []
                for i in range(len(p)):
                    j = (i + 1) % len(p)
                    if h[i] >= 0: poly.append(p[i])
                    if h[i] * h[j] < 0: poly.append(p[i] + (p[j] - p[i]) * h[i] / (h[i] - h[j]))
                if len(poly) < 3: continue
                if out is lower: lower.append((f, mat, [add(q) for q in poly], [(0, 0)] * len(poly)))
                else:
                    n = len(lamp.v); lamp.v = np.vstack([lamp.v, np.array(poly) - at])
                    keep.append((f, m, list(range(n, n + len(poly))), [(0, 0)] * len(poly)))
        lamp.surfs = keep
        amber.surfs += lower
        if new: amber.v = np.vstack([amber.v, new])


def liner(o):
    """The panels inside the rear doors, a millimeter behind the outer skin"""
    return o.name in ('door.rl_1', 'door.rr_1') and not o.texture


def rounds(file, o, path, tris):
    """Subdivision steps for an object, 0 to leave it as it is"""
    if file not in BODIES:
        if not len(o.v) or not o.surfs or o.name.startswith('glass_') or 'display' in o.name: return 0
        if o.name in WHEELS: return 3      # right in front of the driver
        longest = np.sort([max(np.linalg.norm(o.v[a] - o.v[b]) for a, b in zip(s[2], s[2][1:] + s[2][:1])) for s in o.surfs if len(s[2]) > 2] or [0])
        return 0 if longest[int(len(longest) * 0.7)] < 0.05 or len(o.surfs) < 13 else (3 if len(o.surfs) < 220 else 2)
    if not len(o.v) or o.name.startswith('Cone') or o.name in ('sign', 'back_plate', 'ldoor_baowenbei'): return 0
    size = np.linalg.norm(np.ptp(o.v, axis=0)); t = o.texture or ''
    if o.name.startswith('glass_') and len(o.surfs) > 300: return 0    # the windshield is fine enough
    if t == 'tyre.png' or liner(o): return 0
    if o.name.startswith('Tyre'): return 3
    if any(p.startswith('Tyre') for p in path): return 3 if size > 0.3 else (2 if size > 0.15 else 0)
    if path and path[-1].startswith(('group', 'box', 'glasses')) or any('inside' in p for p in path): return 0
    if t and not ('Liveries/' in t or 'renault-lights' in t): return 0
    if o.name.startswith(('frontwiper', 'rearwiper', 'interior', 'sos', 'sr_', 'autocrash')) or any('wiper' in p for p in path): return 0
    if size < 0.22: return 0
    edge = np.median([np.linalg.norm(o.v[s[2][0]] - o.v[s[2][1]]) for s in o.surfs])
    if edge < 0.012 and not re.match(r'kaqian|block|booox|.*zhou', o.name): return 0
    return 2 if re.match(r'kaqian|block|booox|cylinder|.*zhou', o.name) else 4


def tyre(o, off):
    """A round tyre in place of the modeller's 32-sided one, laid out for tyre-*.png (make_tyre.py):
    the picture goes around it twice, its lower quarter is the sidewall from rim to shoulder, the rest the tread"""
    v = o.v + off; c = (v.min(0) + v.max(0)) / 2; r = np.hypot(v[:, 0] - c[0], v[:, 1] - c[1]); z = v[:, 2] - c[2]
    R, r0, w = r.max(), r.min(), np.abs(z).max()
    wall = [(r0, w - 0.012), (r0 + 0.006, w - 0.003), (r0 + 0.020, w), (r0 + 0.036, w - 0.0005), (R - 0.016, w - 0.005), (R - 0.008, w - 0.0095), (R - 0.0035, w - 0.0150)]
    tread = [(R - 0.0035 + 0.0035 * (1 - (abs(k) / 5) ** 6), k / 5 * (w - 0.0150)) for k in range(-5, 6)]
    q = ac3d.Obj('poly', o.name); q.loc, q.crease, q.texture = o.loc, 80.0, 'Effects/pbr/textures/tyre.png'; pts, n = [], 96
    along = lambda l: np.concatenate([[0], np.cumsum([np.hypot(a[0] - b[0], a[1] - b[1]) for a, b in zip(l, l[1:])])])
    for prof, band, side in ((wall, (0.0, 0.25), 1), (wall, (0.0, 0.25), -1), (tread, (0.25, 1.0), 0)):
        s = along(prof); s = band[0] + (band[1] - band[0]) * s / s[-1]; base = len(pts)
        for rr, zz in prof:
            for k in range(n + 1):
                a = 2 * np.pi * k / n; pts.append((c[0] + rr * np.cos(a), c[1] + rr * np.sin(a), c[2] + zz * (side or 1)))
        for i in range(len(prof) - 1):
            for k in range(n):
                ids = [base + i * (n + 1) + k, base + i * (n + 1) + k + 1, base + (i + 1) * (n + 1) + k + 1, base + (i + 1) * (n + 1) + k]
                u = [2 * x / n * (-1 if side < 0 else 1) for x in (k, k + 1, k + 1, k)]; uv = [(u[0], s[i]), (u[1], s[i]), (u[2], s[i + 1]), (u[3], s[i + 1])]
                # letters read from the centre outwards: the picture's u runs against the turn seen from that side
                uv = [(-a, b) for a, b in uv]
                if side > 0: ids, uv = ids[::-1], uv[::-1]
                q.surfs.append((0x30, 19, ids, uv))
    q.v = np.array(pts) - off
    return q


def part_of(name, path):
    for p, pat in PARTS.items():
        if any(re.search(pat, n) for n in path + (name,)): return p
    return 'body'


def arch_lip(q):
    """The turned-in edge of a wheel arch. It lies off the livery's drawing and would show its background."""
    c = q.mean(0); n = np.cross(q[1] - q[0], q[2] - q[0]); n /= max(np.linalg.norm(n), 1e-12)
    for x in (0.677, 3.165, 4.690):
        d = c[:2] - (x, 0.29); r = np.linalg.norm(d)
        if 0.28 < r < 0.42 and abs(c[2]) > 0.5 and abs(n[:2] @ d) / r > 0.80: return True
    return False


def sort_surfaces(o, path, mats, v, surfs, off=None):
    """Split an object by material. Each piece keeps the object's name, directly above its
    geometry where animations and canvas displays look for it, inside a pbr:<material> group."""
    pieces = []; groups = defaultdict(list)
    for s in surfs:
        m = getattr(o, 'special', None) or material(o.name, path, o.texture, mats[s[1]], np.mean(s[3], axis=0))
        if m == 'alloy' and o.name.startswith('Tyre') and off is not None:
            # the limousine's wheel is one object with one picture
            c = (v[s[2]] + off).mean(0); m = 'rubber' if min(np.hypot(c[0] - x, c[1] - 0.287) for x in (0.682, 4.690)) > 0.225 else m
        if m == 'paint' and off is not None and arch_lip(v[s[2][:3]] + off): m = 'rubber'
        # marks and hands that the model lights up: they are lit like the switches
        if m == 'satin' and off is None and emission(mats[s[1]]) > 0.3 and np.ptp(v, axis=0).max() < 0.045: m = 'legend'
        groups[m].append(s)
    for m, ss in groups.items():
        if m == 'smoked':
            # a pane that is open at the back has to face the seats
            area = sum(np.cross(v[s[2][i]] - v[s[2][0]], v[s[2][i + 1]] - v[s[2][0]]) for s in ss for i in range(1, len(s[2]) - 1))
            if area[0] < -1e-5: ss = [(f, mt, idx[::-1], uv[::-1]) for f, mt, idx, uv in ss]
        used = sorted({i for s in ss for i in s[2]}); new = {i: k for k, i in enumerate(used)}
        q = ac3d.Obj('poly', o.name); q.v, q.loc, q.rot = v[used], o.loc, o.rot
        q.texture, q.texrep, q.texoff, q.crease = o.texture, o.texrep, o.texoff, o.crease
        q.surfs = [(f, mt, [new[i] for i in idx], uv) for f, mt, idx, uv in ss]
        pieces.append((m, q))
    return pieces


def wrap(m, q):
    if m is None: return q
    w = ac3d.Obj('group', 'pbr:' + m); w.kids.append(q); return w


def core(points):
    """The point on the middle line of the body that lies next to each point"""
    return np.stack([np.clip(points[:, 0], 0.8, 3.2 + STRETCH * (points[:, 0].max() > 4.5)), np.full(len(points), 0.8), np.zeros(len(points))], 1)


def refine(items, n, mats, outwards):
    """Curved subdivision of several objects together. items: (object, path, offset)"""
    def label(k, s):
        o, path, _ = items[k]
        return material(o.name, path, o.texture, mats[o.surfs[s][1]], np.mean(o.surfs[s][3], axis=0))
    # The thumb rests of a steering wheel have soft folds, which would buckle if they were rounded as well
    crease = 32.0 if items[0][0].name in WHEELS else 40.0
    mesh = Mesh([(o.v + off, o.surfs) for o, _, off in items], crease=crease, core=core if outwards else None, label=label)
    return (mesh,) + mesh.refine(n, 0.0 if outwards else 0.0003)[:4]


def level_pane(v):
    """Lay a window on one smooth surface of second order. Its few long triangles would
    otherwise bend the reflections differently each."""
    c = v.mean(0); _, _, ax = np.linalg.svd(v - c, full_matrices=False)
    q = (v - c) @ ax.T; u, w, h = q.T
    f = lambda u, w: np.stack([np.ones_like(u), u, w, u * u, u * w, w * w], 1)
    k = np.linalg.lstsq(f(u, w), h, rcond=None)[0]
    return c + np.stack([u, w, f(u, w) @ k], 1) @ ax


def open_shut_lines(items, p, tri, src, mats):
    """Move the panels apart. Returns the panel of each triangle, the shifts per (panel, point)
    and the edges that get a turned-in strip"""
    part = np.array([part_of(o.name, path) for o, path, _ in items], dtype=object)[src[:, 0]]
    painted = np.array([material(items[k][0].name, items[k][1], items[k][0].texture, mats[items[k][0].surfs[s][1]], (0, 0)) == 'paint' for k, s in src])
    # whole surfaces of the modeller, so that the lines follow his edges
    for t in np.nonzero(painted & (part == 'body'))[0]:
        o, _, off = items[src[t][0]]
        if o.name.startswith('Mesh76.004'):
            m = (o.v[o.surfs[src[t][1]][2]] + off).mean(0); part[t] = panel((m[0], -m[2], m[1]), p[:, 0].max() > 4.5)
    edges = defaultdict(list)
    for t in np.nonzero(painted)[0]:
        for c in range(3):
            a, b = tri[t][c], tri[t][(c + 1) % 3]; edges[min(a, b), max(a, b)].append((t, a, b))
    nrm = np.cross(p[tri[:, 1]] - p[tri[:, 0]], p[tri[:, 2]] - p[tri[:, 0]]); nrm /= np.maximum(np.linalg.norm(nrm, axis=1), 1e-12)[:, None]
    shift, out, strips = defaultdict(lambda: np.zeros(3)), defaultdict(lambda: np.zeros(3)), []
    for inc in edges.values():
        if len({part[t] for t, _, _ in inc}) < 2: continue
        for t, a, b in inc:
            d = p[b] - p[a]; d /= max(np.linalg.norm(d), 1e-12); inward = np.cross(nrm[t], d)
            m = (p[a] + p[b]) / 2; o = nrm[t] * (1 if nrm[t] @ (m - core(m[None])[0]) > 0 else -1)
            for q in (a, b): shift[part[t], q] += inward; out[part[t], q] += o
            strips.append((t, a, b))
    # both sides turn in along the same direction, halfway between their normals
    both = defaultdict(lambda: np.zeros(3))
    for (q, i), o in out.items(): both[i] += o / max(np.linalg.norm(o), 1e-9)
    for k in shift: shift[k] = shift[k] / max(np.linalg.norm(shift[k]), 1e-9) * GAP; out[k] = both[k[1]] / max(np.linalg.norm(both[k[1]]), 1e-9)
    return part, shift, out, strips


def build(file):
    mats, root = ac3d.read(ROOT + file + '.ac')
    black = len(mats); mats = mats + ['MATERIAL "shut_line" rgb 0.04 0.04 0.04  amb 0.2 0.2 0.2  emis 0 0 0  spec 0 0 0  shi 0  trans 0']
    jobs = defaultdict(list)
    offset_of = {}
    for o, path, off in ac3d.walk(root):
        offset_of[id(o)] = off
        if 'rearview_mirror' in file and o.surfs and not o.texture and all(rgb(mats[s[1]]).min() > 0.95 for s in o.surfs): o.special = 'cabin-mirror'
        if 'limo' in file and o.name == 'box' and len(o.surfs) == 2: o.special = 'cloth'     # the flags on the wings
        if o.name == 'Mesh76.005' and (o.v + off)[:, 0].max() < 0.2: o.special = 'grille'    # air intakes
        n = rounds(file, o, path, len(o.surfs))
        if file in BODIES and len(o.v) and (o.v + off)[:, 1].min() > 1.70: n = 0     # the light bar on the roof is flat
        if n: jobs[(next((x for x in path + (o.name,) if x.startswith('Tyre')), ('body' if n > 2 else 'small') if file in BODIES else (o.name, id(o))), n)].append((o, path, off))
    done, rounded = {}, {id(i[0]) for l in jobs.values() for i in l}
    for (job, n), items in jobs.items():
        mesh, p, tri, uv, src = refine(items, n, mats, job == 'body')
        part = np.full(len(tri), '', dtype=object); shift, out, strips = {}, {}, []
        if job == 'body':
            part, shift, out, strips = open_shut_lines(items, p, tri, src, mats); body = mesh
        # each gap is closed by one of its two sides, the body where it is one of them
        sides = defaultdict(set)
        for t, a, b in strips: sides[min(a, b), max(a, b)].add(part[t])
        for k, (o, path, off) in enumerate(items):
            mine = np.nonzero(src[:, 0] == k)[0]
            # a point on a shut line exists once for each panel
            at, v, surfs = {}, [], []
            for t in mine:
                idx = []
                for i in tri[t]:
                    key = (part[t], i) if (part[t], i) in shift else i
                    if key not in at: at[key] = len(v); v.append(p[i] - off + shift.get((part[t], i), 0))
                    idx.append(at[key])
                f, mt, _, _ = o.surfs[src[t][1]]; surfs.append((f, mt, idx, [tuple(x) for x in uv[t]]))
            v = np.array(v) if v else np.zeros((0, 3))
            if o.name.startswith('glass_') and len(v) > 6: v = level_pane(v)
            extra, ev, es = [], [], []
            for t, a, b in strips:
                if src[t][0] != k: continue
                m = len(ev); pa, pb = v[at[part[t], a]], v[at[part[t], b]]
                ev += [pa, pb, pb - out[part[t], b] * DEPTH, pa - out[part[t], a] * DEPTH]
                es.append((0x30, black, [m, m + 1, m + 2, m + 3], [(0, 0)] * 4))
                near = sides[min(a, b), max(a, b)]
                if part[t] == min(near, key=lambda q: (q != 'body', q)):
                    # the door jamb and its seal reach under the neighbor, so no light shines through
                    under = next(q for q in near if q != part[t])
                    ja, jb = (p[i] - off + shift[under, i] * (1 + JAMB / GAP) - out[under, i] * DEPTH for i in (a, b))
                    ev += [jb, ja]
                    es.append((0x30, black, [m + 3, m + 2, m + 4, m + 5], [(0, 0)] * 4))
            if es:
                q = ac3d.Obj('poly', o.name); q.v, q.surfs, q.crease, q.loc = np.array(ev), es, 30.0, o.loc
                extra.append(('rubber', q))
            done[id(o)] = (v, surfs, extra)

    if file in BODIES:
        # lamps, strips, badges and sensors keep sitting on the rounded body
        for o, path, off in ac3d.walk(root):
            names = ' '.join(path + (o.name,))
            if len(o.v) and id(o) not in done and not re.search(r'Tyre|glass_|Cone|inside|wiper|interior|baowenbei|sos|sr_|zhou|kaqian', names) and (o.v[:, 1] + off[1]).min() < 1.74:
                v = o.v + body.follow(o.v + off)
                if liner(o): v -= 0.006 * (lambda d: d / np.linalg.norm(d, axis=1)[:, None])(v + off - core(v + off)) * (1, 0, 1)
                if liner(o): v = v.mean(0) + (v - v.mean(0)) * (1, 0.985, 0.97)      # inside the edges of the door, too
                if re.search(r'autocrash_light_front', names): v[:, 0] -= 0.002       # clear of the bumper
                done[id(o)] = (v, o.surfs, [])

    def convert(o, path):
        """The nodes that take the place of an object"""
        kids = [n for c in o.kids for n in convert(c, path + (o.name,))]
        nodes = []
        if o.texture == 'tyre.png' and file == 'followme': return [wrap('tyre', tyre(o, offset_of[id(o)]))]
        if len(o.v):
            v, surfs, extra = done.get(id(o), (o.v, o.surfs, []))
            pieces = sort_surfaces(o, path, mats, v, surfs, offset_of[id(o)] if file in BODIES else None)
            if id(o) in rounded:
                for _, q in pieces: q.crease = 42.0
            nodes = [wrap(m, q) for m, q in pieces + extra]
        if kids or not len(o.v):
            g = ac3d.Obj('group' if len(o.v) else o.kind, o.name); g.loc, g.rot, g.kids = o.loc, o.rot, kids
            g.texture = None if len(o.v) else o.texture
            nodes.append(g)
        return nodes

    new, = convert(root, ())
    if file in BODIES: amber_corner(new)
    ac3d.write(ROOT + file + '-next.ac', mats, new)
    count = lambda r: sum(len(o.surfs) for o, _, _ in ac3d.walk(r))
    names = defaultdict(int)
    for o, path, _ in ac3d.walk(new):
        if o.surfs: names[next((x for x in reversed(path) if x.startswith('pbr:')), '-')] += len(o.surfs)
    print(f'{file}: {count(root)} -> {count(new)} surfaces;', ', '.join(f'{k[4:] or k} {v}' for k, v in sorted(names.items(), key=lambda x: -x[1])))


if __name__ == '__main__':
    pick = sys.argv[1:]
    for f in MODELS:
        if not pick or any(a in f for a in pick): build(f)
