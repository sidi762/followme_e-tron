"""Curved subdivision of a low-poly mesh.

The vertices of the modeller stay where they are. Between them every edge
becomes a cubic curve and every triangle a curved point-normal triangle
(Vlachos et al., "Curved PN Triangles", 2001). Sharp edges keep their crease:
they follow the chain of sharp edges they belong to, which turns a wheel arch
or the corner of a window from a polygon into a round. Objects that share an
edge get the same curve, so no gap opens between a door and the body."""
import numpy as np
from collections import defaultdict

WELD = 0.0005           # m, vertices closer than this are one
CORNER = np.radians(66) # a chain of sharp edges that turns more than this has a corner there


def triangulate(v, idx):
    """Triangles of a polygon, as positions in idx. Fills no notch and no hole that a slit joins to the edge"""
    n = len(idx)
    if n == 3: return [(0, 1, 2)]
    p = v[idx]; e = p[1:] - p[0]
    turns = np.cross(e[:-1], e[1:]); normal = turns.sum(0); size = np.linalg.norm(normal)
    if size < 1e-12: return [(0, k - 1, k) for k in range(2, n)]
    normal /= size
    corners = np.cross(p - np.roll(p, 1, 0), np.roll(p, -1, 0) - p) @ normal
    if corners.min() >= -1e-6 * size and (turns @ normal).min() >= -1e-6 * size:
        if n > 4: return [(0, k - 1, k) for k in range(2, n)]
        return [(0, 1, 2), (0, 2, 3)] if np.sum((p[0] - p[2]) ** 2) <= np.sum((p[1] - p[3]) ** 2) else [(0, 1, 3), (1, 2, 3)]
    return clip_ears(p, normal)


def clip_ears(p, normal):
    """Triangles of a concave polygon: cuts off one corner after the other, the best shaped first"""
    a = np.cross(normal, np.eye(3)[np.argmin(np.abs(normal))]); a /= np.linalg.norm(a)
    q = np.c_[p @ a, p @ np.cross(normal, a)]
    area = lambda a, b, c: (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    span = np.ptp(q, axis=0).max(); eps = 1e-9 * span * span
    left, out = list(range(len(p))), []
    while len(left) > 3:
        best = None
        for k in range(len(left)):
            i, j, l = left[k - 1], left[k], left[(k + 1) % len(left)]; A, B, C = q[i], q[j], q[l]
            s = area(A, B, C)
            if s < -eps: continue
            sides = [np.sum((x - y) ** 2) for x, y in ((A, B), (B, C), (C, A))]
            quality = s / max(max(sides), 1e-18)
            # no other corner may lie in the triangle. The two ends of a slit share their place with one of its corners.
            if s > eps and any(area(A, B, q[m]) >= -eps and area(B, C, q[m]) >= -eps and area(C, A, q[m]) >= -eps
                               and min(np.sum((q[m] - x) ** 2) for x in (A, B, C)) > 1e-12
                               for m in left if m not in (i, j, l)): quality -= 10
            if best is None or quality > best[0]: best = (quality, k, (i, j, l))
        if best is None: break
        out.append(best[2]); left.pop(best[1])
    if len(left) == 3: out.append(tuple(left))
    return out


def weld(points):
    """Index of the welded point for each point"""
    key = {}; out = np.empty(len(points), int); rep = []
    cell = np.floor(points / WELD).astype(int)
    for i, (c, p) in enumerate(zip(map(tuple, cell), points)):
        hit = None
        for dx in (0, -1, 1):
            for dy in (0, -1, 1):
                for dz in (0, -1, 1):
                    for j in key.get((c[0] + dx, c[1] + dy, c[2] + dz), ()):
                        if np.sum((rep[j] - p) ** 2) < WELD ** 2: hit = j; break
                    if hit is not None: break
                if hit is not None: break
            if hit is not None: break
        if hit is None:
            hit = len(rep); rep.append(p); key.setdefault(c, []).append(hit)
        out[i] = hit
    return out, np.array(rep)


class Mesh:
    """Triangles of several objects over one set of welded vertices"""

    def __init__(self, parts, crease=40.0, core=None, label=None):
        # label: function from (part, surface) to anything. Where it changes, as between paint and a window
        # frame, the edge is an outline and rounds its corners although the surface goes on smoothly.
        # core: function from points to the point inside the body they should face away from.
        # It turns two-sided patches outwards, which the source does not guarantee.
        # parts: list of (vertices in common axes, surfaces)
        pts = np.concatenate([p[0] for p in parts]); ids, self.p = weld(pts)
        self.tri, self.uv, self.src = [], [], []
        base = 0
        for k, (v, surfs) in enumerate(parts):
            for s, (flags, mat, idx, uv) in enumerate(surfs):
                if flags & 15 or len(idx) < 3: continue
                for t in triangulate(v, idx):
                    w = [ids[base + idx[c]] for c in t]
                    if len(set(w)) < 3: continue
                    a, b, c = self.p[w]
                    if np.linalg.norm(np.cross(b - a, c - a)) < 1e-10: continue
                    self.tri.append(w); self.uv.append([uv[c] for c in t]); self.src.append((k, s))
            base += len(v)
        self.core = core; self.two = np.array([bool(parts[k][1][s][0] & 32) for k, s in self.src])
        self.tri = np.array(self.tri); self.uv = np.array(self.uv, float); self.src = np.array(self.src)
        names = {}; self.label = [names.setdefault(label(k, s), len(names)) if label else 0 for k, s in self.src]
        self._connect(np.cos(np.radians(crease)))

    def _connect(self, cos_crease):
        p, tri = self.p, self.tri
        self.area_n = np.cross(p[tri[:, 1]] - p[tri[:, 0]], p[tri[:, 2]] - p[tri[:, 0]])
        unit = self.area_n / np.linalg.norm(self.area_n, axis=1)[:, None]
        edges = defaultdict(list)
        for t, w in enumerate(tri):
            for c in range(3):
                a, b = w[c], w[(c + 1) % 3]
                edges[(min(a, b), max(a, b))].append((t, c, a < b))
        # Smooth neighbours across each edge. Two triangles that run along the
        # edge in the same direction have opposite windings.
        pairs = {}
        for e, inc in edges.items():
            cand = []
            for i in range(len(inc)):
                for j in range(i + 1, len(inc)):
                    flip = inc[i][2] == inc[j][2]
                    d = unit[inc[i][0]] @ unit[inc[j][0]] * (-1 if flip else 1)
                    if d >= cos_crease: cand.append((d, inc[i][0], inc[j][0], flip))
            used = set()
            for d, i, j, flip in sorted(cand, reverse=True):
                if i not in used and j not in used:
                    pairs.setdefault(e, []).append((i, j, flip)); used |= {i, j}
        # Give every connected patch one winding
        nb = defaultdict(list)
        for e, l in pairs.items():
            for i, j, flip in l: nb[i].append((j, flip)); nb[j].append((i, flip))
        sign = np.zeros(len(tri), int)
        for s in range(len(tri)):
            if sign[s]: continue
            sign[s] = 1; patch = [s]
            for t in patch:
                for u, flip in nb[t]:
                    if not sign[u]: sign[u] = -sign[t] if flip else sign[t]; patch.append(u)
            # the winding of the larger part wins
            a = np.linalg.norm(self.area_n[patch], axis=1)
            if self.core and self.two[patch].mean() > 0.5:
                mid = p[tri[patch]].mean(1)
                a = np.einsum('ij,ij->i', self.area_n[patch], mid - self.core(mid))
            if (a * sign[patch]).sum() < 0: sign[patch] *= -1
        self.sign = sign
        n = self.area_n * sign[:, None]
        # Corner normals: area weighted over the triangles joined smoothly around a vertex
        self.corner = np.zeros((len(tri), 3, 3))
        around = defaultdict(list)
        for t, w in enumerate(tri):
            for c in range(3): around[w[c]].append((t, c))
        link = defaultdict(list)
        for e, l in pairs.items():
            for i, j, _ in l:
                for a in e: link[(i, a)].append(j); link[(j, a)].append(i)
        for a, inc in around.items():
            col = {t: c for t, c in inc}; todo = set(col)
            while todo:
                grp = [todo.pop()]
                for t in grp:
                    for u in link[(t, a)]:
                        if u in todo: todo.discard(u); grp.append(u)
                s = n[grp].sum(0); s /= max(np.linalg.norm(s), 1e-12)
                for t in grp: self.corner[t, col[t]] = s
        self.edges, self.pairs = edges, pairs
        self._curves()

    def _curves(self):
        """Tangents at both ends of every edge"""
        p = self.p
        sharp = defaultdict(list)
        smooth_tri = {e: {t for i, j, _ in l for t in (i, j)} for e, l in self.pairs.items()}
        self.sharp = set()
        for e, inc in self.edges.items():
            if any(t not in smooth_tri.get(e, ()) for t, _, _ in inc):
                self.sharp.add(e); sharp[e[0]].append(e); sharp[e[1]].append(e)
        self.outline = set()
        for e, inc in self.edges.items():
            if e not in self.sharp and len({self.label[t] for t, _, _ in inc}) > 1:
                self.outline.add(e); sharp[e[0]].append(e); sharp[e[1]].append(e)
        line = self.sharp | self.outline
        def away(e, a): d = p[e[0] if e[1] == a else e[1]] - p[a]; return d
        self.tan = {}
        for e in self.edges:
            chord = p[e[1]] - p[e[0]]; L = np.linalg.norm(chord); T = []
            for end, a in enumerate(e):
                t = chord.copy()
                if e in line:
                    d = away(e, a) / L; best = None
                    for o in sharp[a]:
                        if o == e: continue
                        q = away(o, a); lo = np.linalg.norm(q); turn = np.arccos(np.clip(-(q / lo) @ d, -1, 1))
                        if best is None or turn < best[0]: best = (turn, o, q / lo, lo)
                    if best and best[0] < CORNER:
                        # mutual: the other edge must continue into this one
                        o = best[1]; mine = min(((np.arccos(np.clip(-(away(x, a) / np.linalg.norm(away(x, a))) @ best[2], -1, 1)), x) for x in sharp[a] if x != o), key=lambda m: m[0])
                        if mine[1] == e:
                            # the shorter edge takes more of the turn, so long straight edges stay straight
                            lo = best[3]; f = lo * lo / (lo * lo + L * L)
                            through = d * (1 - f) - best[2] * f; through /= np.linalg.norm(through)
                            t = through * L * (1 if end == 0 else -1)
                if e not in self.sharp:
                    i, j, _ = self.pairs[e][0]
                    n = sum(self.corner[q, list(self.tri[q]).index(a)] * (1 if k == 0 else np.sign(self.corner[i, list(self.tri[i]).index(a)] @ self.corner[j, list(self.tri[j]).index(a)]) or 1) for k, q in enumerate((i, j)))
                    n /= max(np.linalg.norm(n), 1e-12)
                    t = t - (t @ n) * n
                T.append(t)
            # never bulge by more than a tenth of the edge or 2 cm, but let one edge round a whole corner
            bulge = np.linalg.norm(T[0] - T[1]) / 8; limit = min((0.21 if e in line else 0.10) * L, 0.02)
            if bulge > limit:
                k = limit / bulge; T = [chord + (t - chord) * k for t in T]
            self.tan[e] = T

    def control(self, t, w):
        """Edge control points and the middle one of triangle t, its corners taken in the order w"""
        def ctl(a, b):
            T = self.tan[min(a, b), max(a, b)]
            return (self.p[a] + T[0] / 3) if a < b else (self.p[a] - T[1] / 3)
        c = [ctl(w[i], w[j]) for i, j in ((0, 1), (1, 0), (1, 2), (2, 1), (2, 0), (0, 2))]
        E = sum(c) / 6; return c, E + (E - self.p[list(w)].mean(0)) / 2

    @staticmethod
    def point(P, c, M, x, y, z):
        return (x**3*P[0] + y**3*P[1] + z**3*P[2] + 3*(x*x*y*c[0] + x*y*y*c[1] + y*y*z*c[2] + y*z*z*c[3] + z*z*x*c[4] + z*x*x*c[5]) + 6*x*y*z*M)

    def follow(self, points, near=0.03, far=0.06):
        """How far a small part has to move to stay on the surface when that becomes curved"""
        A, B, C = (self.p[self.tri[:, k]] for k in range(3)); out = np.zeros_like(points)
        e0, e1 = B - A, C - A; d00, d01, d11 = (np.einsum('ij,ij->i', a, b) for a, b in ((e0, e0), (e0, e1), (e1, e1))); det = d00 * d11 - d01 * d01
        for i, q in enumerate(points):
            r = q - A; a, b = np.einsum('ij,ij->i', r, e0), np.einsum('ij,ij->i', r, e1)
            v, w = (d11 * a - d01 * b) / det, (d00 * b - d01 * a) / det
            bc = np.stack([1 - v - w, v, w], 1); bc = np.clip(bc, 0, None); bc /= bc.sum(1)[:, None]     # good enough outside, too
            flat = bc[:, :1] * A + bc[:, 1:2] * B + bc[:, 2:] * C; dist = np.linalg.norm(flat - q, axis=1); t = int(dist.argmin())
            if dist[t] > far: continue
            k = self.tri[t]; c, M = self.control(t, k)
            s = np.clip((far - dist[t]) / (far - near), 0, 1); out[i] = (self.point(self.p[k], c, M, *bc[t]) - flat[t]) * s * s * (3 - 2 * s)
        return out

    def refine(self, n=3, flat=0.0):
        """Split every triangle into n*n, except where no edge bulges by more than flat (m). Returns points, triangles, uv, source and the edge points."""
        p = list(self.p); edge_pt = {}
        def on_edge(a, b, k):
            e = (min(a, b), max(a, b))
            if a > b: k = n - k
            if k == 0: return e[0]
            if k == n: return e[1]
            key = (e, k)
            if key not in edge_pt:
                s = k / n; P0, P3 = self.p[e[0]], self.p[e[1]]; T0, T1 = self.tan[e]
                P1, P2 = P0 + T0 / 3, P3 - T1 / 3
                edge_pt[key] = len(p)
                p.append((1 - s) ** 3 * P0 + 3 * s * (1 - s) ** 2 * P1 + 3 * s * s * (1 - s) * P2 + s ** 3 * P3)
            return edge_pt[key]
        bent = {e: np.linalg.norm(T[0] - T[1]) / 8 > flat for e, T in self.tan.items()}
        tris, uvs, src = [], [], []
        ring = lambda w: [(min(w[i], w[j]), max(w[i], w[j])) for i, j in ((0, 1), (1, 2), (2, 0))]
        curved = [not flat or any(bent[e] for e in ring(w)) for w in self.tri]
        divided = {e for w, c in zip(self.tri, curved) if c for e in ring(w)}
        for t, w in enumerate(self.tri):
            uv = self.uv[t]
            if self.sign[t] < 0: w, uv = w[::-1], uv[::-1]
            if not curved[t]:
                if not any(e in divided for e in ring(w)):
                    tris.append(list(w)); uvs.append([uv[0], uv[1], uv[2]]); src.append(self.src[t]); continue
                # A flat triangle beside a divided one takes over the points on their common edge.
                # Otherwise light shines through between them in single pixels.
                rim = []
                for i, j in ((0, 1), (1, 2), (2, 0)):
                    rim.append((w[i], uv[i]))
                    if (min(w[i], w[j]), max(w[i], w[j])) in divided:
                        rim += [(on_edge(w[i], w[j], k), (uv[i] * (n - k) + uv[j] * k) / n) for k in range(1, n)]
                middle = len(p); p.append(self.p[list(w)].mean(0))
                for (a, ua), (b, ub) in zip(rim, rim[1:] + rim[:1]):
                    tris.append([middle, a, b]); uvs.append([uv.mean(0), ua, ub]); src.append(self.src[t])
                continue
            c, M = self.control(t, w); P = self.p[list(w)]
            grid = {}
            for i in range(n + 1):
                for j in range(n + 1 - i):
                    k = n - i - j    # weights i/n on B, j/n on C, k/n on A
                    if j == 0: g = on_edge(w[0], w[1], i)
                    elif i == 0: g = on_edge(w[0], w[2], j)
                    elif k == 0: g = on_edge(w[1], w[2], j)
                    else:
                        g = len(p); p.append(self.point(P, c, M, k / n, i / n, j / n))
                    grid[i, j] = (g, (uv[0] * k + uv[1] * i + uv[2] * j) / n)
            for i in range(n):
                for j in range(n - i):
                    for f in ([(i, j), (i + 1, j), (i, j + 1)], [(i + 1, j), (i + 1, j + 1), (i, j + 1)])[:2 if i + j < n - 1 else 1]:
                        tris.append([grid[q][0] for q in f]); uvs.append([grid[q][1] for q in f]); src.append(self.src[t])
        return np.array(p), np.array(tris), np.array(uvs), np.array(src), edge_pt
