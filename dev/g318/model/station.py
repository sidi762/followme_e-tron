"""Follow Me EV swap houses. Coordinates are right, into the bay, up (metres).
The origin is still the tyre model's existing parking target. GPL-2.0-or-later.
"""

from functools import lru_cache
import math
import numpy as np
import shapely
from skimage.measure import find_contours

import power_house as h
import finishes as mat
from site_style import SITES


@lru_cache(maxsize=2)
def profiles(emblem):
    """Extrusion contours from the G318 project's verified identity paths."""
    alpha = np.asarray(h._identity_mask(emblem))
    rows, cols = alpha.shape
    loops = find_contours(np.pad(alpha, 1), 127.5)
    profile = shapely.Polygon()
    for loop in loops:
        xy = (loop[:, ::-1] - [1 + cols / 2, 1 + rows / 2]) * [1 / cols, -1 / cols]
        profile = profile.symmetric_difference(shapely.Polygon(xy).simplify(0.0012))
    profile = shapely.orient_polygons(profile)
    tris = shapely.constrained_delaunay_triangles(profile)
    return [shapely.orient_polygons(t) for t in tris.geoms], shapely.get_rings(shapely.get_parts(profile))


class MeshParts(h._Parts):
    """Collect arbitrary convex faces alongside the station writer's quads."""

    def __init__(self, center, forward):
        super().__init__(center, forward)
        self.triangles = []

    def face(self, coords, rect, lod, uv=None):
        vertices = np.array(coords)
        if uv is None:
            uv = [h._uv(rect, 0)[j % 4] for j in range(len(coords))]
        fan = [[0, j, j + 1] for j in range(1, len(coords) - 1)]
        self.triangles.append((rect[0], lod, np.c_[vertices, np.asarray(uv)][fan]))

    def flush(self, mesh):
        total = super().flush(mesh)
        for mat_id, level, faces in self.triangles:
            faces[:, :, :3] = faces[:, :, :3] @ self.basis + self.center
            mesh.add(mat_id, level, faces)
            total += len(faces)
        return total


class Building(MeshParts):
    def __init__(self, site):
        super().__init__(site["center"], site["forward"])
        self.key = site["key"]
        self.style = SITES[self.key]
        self.xinduqiao = self.key == "xinduqiao"
        self.wide = self.style.display != "screen"
        self.tint = {
            "smoke": mat.SMOKE,
            "carbon": mat.CARBON,
            "slate": mat.SLATE,
            "warm": mat.PORCELAIN,
            "silver": mat.FACADE,
        }[self.style.skin]
        self.gen = site.get("gen") or 0
        self.name = mat.nameplate(site["power_slot"])

    def quad(self, points, rect, lod, face=0):
        # The sign projects light over the switch boxes and the immediate
        # threshold. Keep unlit roof fixtures on the daylight material.
        if max(abs(c[0]) for c in points) <= 2.42 and max(c[2] for c in points) < 2.81:
            if rect[0] == mat.FINISH:
                rect = (mat.BOUNCE, *rect[1:])
            elif rect[0] == h.SHELL:
                rect = (mat.FITTINGS, *rect[1:])
        if self.wide:
            if rect[0] == mat.BOUNCE:
                rect = (mat.LINER, *rect[1:])
            elif rect[0] == mat.FITTINGS and min(c[2] for c in points) > 0.1:
                rect = (mat.MECHANICS, *rect[1:])
            elif rect == h._LAMP or rect == h.STATUS_STRIP:
                rect = (mat.DIFFUSER, *rect[1:])
        super().quad(points, rect, lod, face)

    def mark(self, x, y, z, width, emblem=True):
        # Positive winding in X/Z points out of the facade. The sides
        # use a separate UV island to keep the face normals flat.
        depth = 0.036 if emblem else 0.018
        caps, loops = profiles(emblem)

        def pt(a, b, d=0):
            return (x + width * a, y + d, z + width * b)

        for cap in caps:
            self.face([pt(*q) for q in list(cap.exterior.coords)[:3]], h._LAMP, 2)
        for loop in loops:
            pts = list(loop.coords)
            for a, b in zip(pts, pts[1:]):
                self.quad([pt(*a), pt(*a, depth), pt(*b, depth), pt(*b)], h._ALU, 3)

    def fascia(self, x0, x1, z0, z1, tex, r=0.11):
        # Vertical rounded sheet, with a dark return and rolled edge.
        path = []
        for x, z, ang in [
            (x1 - r, z0 + r, -90),
            (x1 - r, z1 - r, 0),
            (x0 + r, z1 - r, 90),
            (x0 + r, z0 + r, 180),
        ]:
            for a in np.linspace(ang, ang + 90, 7):
                path.append((x + r * math.cos(math.radians(a)), z + r * math.sin(math.radians(a))))
        uvs = h._uv(tex, 0)

        def uv(x, z):
            return (
                uvs[0][0] + (uvs[1][0] - uvs[0][0]) * (x - x0) / (x1 - x0),
                uvs[0][1] + (uvs[3][1] - uvs[0][1]) * (z - z0) / (z1 - z0),
            )

        y = -3.020
        finish = self.tint
        self.face([(x, y, z) for x, z in path], (finish, *tex[1:]), 2, [uv(*v) for v in path])
        for (a, b), (c, d) in zip(path, path[1:] + path[:1]):
            self.quad([(a, y, b), (a, y + 0.084, b), (c, y + 0.084, d), (c, y, d)], h._STEEL, 2)

    def pipe(self, start, end, r, tex, n=10, lod=4):
        a, b = map(np.array, (start, end))
        axis = b - a
        axis = axis / np.linalg.norm(axis)
        u = np.cross(axis, [1, 0, 0] if abs(axis[0]) < 0.85 else [0, 1, 0])
        u = u / np.linalg.norm(u) * r
        v = np.cross(axis, u)
        rim = np.array([u * math.cos(t) + v * math.sin(t) for t in np.arange(n) * (2 * math.pi / n)])
        for i, j in zip(rim, np.roll(rim, -1, axis=0)):
            self.quad((a + i, a + j, b + j, b + i), tex, lod)
        self.face(b + rim, tex, lod)
        self.face(a + rim[::-1], tex, lod)

    def transfer(self, x, y, z, width, height, stamp, side=0, lod=3):
        # Readable ink from both sides of the bay. Keep the winding and
        # text direction aligned with the observer, also on the left wall.
        u, v = width / 2, height / 2

        def point(a, b):
            if side:
                return x, y - side * a, z + b
            return x + a, y, z + b

        self.quad([point(-u, -v), point(u, -v), point(u, v), point(-u, v)], stamp, lod)

    def plate(self, x0, x1, y0, y1, z, tex, lod=4):
        self.quad(((x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)), tex, lod)


def architecture(p):
    box = p.box
    wrap = mat.CASING if p.wide else mat.BLACK
    # Left battery vault and black reveal. Shift the equipment, never the
    # surveyed origin or the approach. Stay on the 8.4 m left half-apron.
    box((-7.55, -2.08), (-2.9, 2.99), (-0.08, 0.26), mat.SILL, 2, omit=("bottom",))
    box(
        (-7.57, -2.11),
        (-2.952, 3.01),
        (0.216, 3.105),
        wrap,
        2,
        left=(p.tint, *mat.CLADDING[1][1:]) if p.wide else h.REAR,
        back=h.REAR,
        omit=("top",),
    )
    box((-7.58, -2.09), (-3.043, 3.03), (0.185, 0.247), mat.EDGE, 3)
    box((2.105, 2.484), (-2.964, 3.005), (-0.068, 3.119), wrap, 2, omit=("top", "bottom"))
    box((-2.15, 2.134), (-2.983, 3.01), (2.480, 3.109), wrap, 2, bottom=mat.CEILING)
    p.lip((-7.60, 2.52), (-3.06, 3.06), (3.099, 3.176), 0.075, h._DARK, 2)
    p.lip((-7.575, 2.495), (-3.032, 3.034), (3.172, 3.20), 0.06, h._ALU, 3)

    # Three dressed panels. Keep thin gasket gaps without grooves through the emblem.
    skins = mat.SATIN if p.style.skin == "warm" else mat.CLADDING
    for i in range(3):
        xa = -7.516 + i * 1.676
        p.fascia(xa, xa + 1.664, 0.318 if p.wide else 0.251, 3.078, skins[i], 0.018 if i != 2 else 0.125)
    if p.style.twin:
        p.transfer(-5.02, -3.03, 2.47, 1.21, 0.683, mat.DUAL)
    if p.key in ("rumei", "dingri"):
        p.transfer(-3.35, -3.03, 2.44, 1.21, 0.685, mat.TRAVEL)
    elif p.key in ("basu", "xinduqiao"):
        p.transfer(-3.35, -3.027, 2.10, 1.305, 1.50, mat.FACADE_LETTERS)
    elif not p.wide:
        p.transfer(-3.338, -3.027, 2.441, 1.395, 0.186, (mat.LETTERING, 1024, 1152, 1024, 144))

    p.mark(-6.56, -3.056, 2.48, 0.586)
    box((-7.47, -2.596), (-3.047, -3.003), (3.084, 3.097), h._STEEL, 3, bottom=h._LAMP, omit=("back",))
    # Opening-day fascia in the reference photo: the cast emblem stays on
    # the vault, the horizontal logo faces the approach on the side cabinet.
    box((-2.505, 2.447), (-2.984, -2.71), (2.482, 3.099), wrap, 2, omit=("back",))
    box((-2.49, -2.109), (-2.992, -2.89), (0.13, 2.49), wrap, 2, omit=("back",))
    if p.wide:
        box(
            (-7.636, -2.075),
            (-3.242, -2.89),
            (-0.058, 0.28),
            mat.CASING,
            2,
            top=mat.EDGE,
            omit=("bottom",),
        )
        box((-2.075, 2.075), (-3.014, -2.919), (2.689, 3.045), h._BLACK, 2, omit=("back",))
        p.transfer(0, -3.021, 2.865, 4.083, 0.306, p.name, lod=2)
        box((-2.07, 2.07), (-3.024, -2.834), (2.482, 2.56), mat.RUBBER, 2, omit=("back",))
        box((-2.077, 2.077), (-2.93, -2.65), (2.388, 2.487), mat.RUBBER, 2, omit=("top",))
        for x in (-2.085, 2.085):
            box((x - 0.034, x + 0.034), (-2.97, -2.776), (0.134, 2.481), mat.CASING, 2)
        p.transfer(2.495, -1.74, 2.633, 1.35, 0.394, h.BRAND, -1)
    else:
        box((-2.04, 2.04), (-3.003, -2.96), (2.54, 3.074), mat.BLACK, 2, omit=("back",))
        p.mark(-1.50, -3.021, 2.843, 0.684, False)
        box((-0.928, 1.975), (-3.014, -2.997), (2.632, 3.023), h._BLACK, 2, front=p.name, omit=("back",))
        box(
            (-1.967, 1.967),
            (-3.009, -2.972),
            (2.496, 2.515),
            h._DARK,
            3,
            bottom=h._LAMP,
            front=h._LAMP,
            omit=("back",),
        )
    # Radiused aluminium channel wrapping the right jamb and roof.
    for z, sgn in ((0.138, -1), (3.13, 1)):
        p.pipe((2.36, -2.998, z), (2.105 if sgn < 0 else -2.52, -2.998, z), 0.023, h._ALU, 8, 3)
        for a, b in zip(range(0, 90, 15), range(15, 91, 15)):

            def corner(t):
                return (
                    2.36 + 0.13 * math.sin(math.radians(t)),
                    -2.998,
                    z - sgn * 0.13 * (1 - math.cos(math.radians(t))),
                )

            p.pipe(corner(a), corner(b), 0.023, h._ALU, 8, 3)
    p.pipe((2.49, -2.998, 0.268), (2.49, -2.998, 3.00), 0.023, h._ALU, 10, 3)
    box((2.063, 2.502), (-3.004, 3.046), (-0.06, 0.143), mat.SILL, 2, omit=("bottom",))
    for x in (-6.665, -4.85, -3.035):
        box(
            (x - 0.843, x + 0.843),
            (3.005, 3.093),
            (0.275, 2.822),
            h._STEEL,
            3,
            back=h.DOOR,
            omit=("front",),
        )
    for x in (-7.39, -2.344):
        p.cylinder(x, 3.098, (-0.035, 3.194), 0.051, h._ALU, 4, n=12)
        for z in (0.32, 1.789, 2.962):
            p.cylinder(x, 3.098, (z, z + 0.036), 0.063, h._GRAY, 4)
    box((-7.471, 2.402), (3.035, 3.118), (3.073, 3.166), mat.EDGE, 3, omit=("front",))


def roof(p):
    # Flush photovoltaic rails on Gen 4. Hatch seams and condenser fans
    # stay in silhouette on the earlier roof types.
    if p.gen == 4:
        for j in range(3):
            for i in range(6):
                x, y = -7.458 + 1.642 * i, -2.882 + 1.928 * j
                p.box(
                    (x, x + 1.605),
                    (y, y + 1.893),
                    (3.195, 3.246),
                    mat.EDGE,
                    3,
                    top=h.SOLAR,
                    omit=("bottom",),
                )
    else:
        for i in range(6):
            x = -7.464 + 1.637 * i
            p.box(
                (x, x + 1.62), (-2.918, 2.895), (3.197, 3.215), h._STEEL, 3, top=h._ALU, omit=("bottom",)
            )
        for i in range(4):
            x = -6.75 + 1.245 * i
            p.box(
                (x - 0.52, x + 0.52),
                (1.1, 2.14),
                (3.209, 3.334),
                mat.BLACK,
                3,
                top=h.VENT,
                omit=("bottom",),
            )
    if p.wide:
        # Two upright masts and offset pods, as seen from the forecourt.
        for x, sign in ((-7.17, -1), (2.09, 1)):
            y = -2.953
            p.box((x - 0.21, x + 0.21), (y - 0.085, y + 0.211), (3.198, 3.255), h._ALU, 3)
            p.pipe((x, y, 3.242), (x, y, 3.781), 0.031, h._ALU, 10, 3)
            p.pipe((x, y, 3.753), (x + 0.317 * sign, y, 3.712), 0.024, h._WHITE, 8, 3)
            p.cylinder(x + sign * 0.318, y, (3.543, 3.749), 0.074, h._ALU, 3, n=14)
            p.cylinder(x + sign * 0.318, y, (3.539, 3.577), 0.075, h._BLACK, 3, n=14)
            p.box(
                (x - 0.067, x + 0.067), (y - 0.124, y + 0.04), (3.651, 3.815), h._WHITE, 3, front=h.SENSOR
            )
            for offset in (-0.14, 0.14):
                a = np.array((x + offset, y - 0.02, 3.435))
                v = np.array([offset * 1.15, -0.14, -0.129])
                p.pipe((x, y, 3.353), a, 0.022, h._STEEL)
                p.pipe(a - v * 0.21, a + v * 0.65, 0.062, h._WHITE, 12, 3)
                p.pipe(a + v * 0.64, a + v * 0.79, 0.055, h._BLACK, 12, 3)
        for x, z in ((-2.55, 3.65), (-0.095, 3.523)):
            p.cylinder(x, -2.706, (3.21, z), 0.055, h._ALU, 3, n=12)
        p.box((-1.88, -1.634), (-3.026, -2.912), (3.184, 3.284), h._WHITE, 3, front=h.SENSOR)
        return
    # Camera brackets with pivot, weather hood, glass aperture and lens.
    if p.gen not in (3, 4):
        return
    for x in (-7.245, 2.127):
        for y in ([-2.766, 2.839] if p.gen == 4 else [-2.766]):
            p.cylinder(x, y, (3.186, 3.301), 0.093, h._DARK, 3, n=12)
            p.cylinder(x, y, (3.293, 3.498), 0.031, h._ALU, 3, n=12)
            for side in ([-1, 1] if y < 0 and p.gen == 4 else [1]):
                aim = np.array([side * 0.43, (-1 if y < 0 else 1), -0.3])
                a = np.array([x + 0.117 * side, y, 3.488])
                p.pipe((x, y, 3.345), a, 0.028, h._STEEL)
                for lo, hi, r, tex in (
                    (-0.068, 0.12, 0.075, h._WHITE),
                    (0.118, 0.143, 0.068, h._BLACK),
                    (0.142, 0.15, 0.045, h._BLUE),
                    (0.15, 0.157, 0.034, h._BLACK),
                ):
                    p.pipe(a + lo * aim, a + hi * aim, r, tex, 12, 3)


def interior(p):
    box = p.box
    # Open sightline through both end frames. Recessed strips are under
    # the roof, keeping emissive faces off the main painted surfaces.
    for s in (-1, 1):

        def side(a, b):
            return (a, b) if s > 0 else (-b, -a)

        face = "left" if s > 0 else "right"
        for j in range(4):
            y = -2.908 + 1.458 * j
            tex = mat.WALL
            box(side(2.061, 2.121), (y, y + 1.448), (0.144, 2.457), h._DARK, 3, **{face: tex})
            if j == 0:
                p.transfer(s * 2.053, y + 0.736, 1.601, 0.728, 0.476, mat.SAFETY, s)
                p.transfer(s * 2.053, y + 0.73, 2.041, 0.406, 0.165, mat.EXIT, s)
            elif j == 2:
                p.transfer(s * 2.051, y + 0.73, 1.53, 0.704, 0.338, mat.CAR_PLATE, s)
            elif j == 3:
                p.transfer(s * 2.053, y + 0.72, 1.533, 0.199, 0.249, mat.DANGER, s)
            if j == 1 and p.gen == 2:
                for i in range(2):
                    yy = y + 0.132 + i * 0.66
                    box(
                        side(2.029, 2.07),
                        (yy, yy + 0.38),
                        (0.864, 1.244),
                        h._BLACK,
                        3,
                        **{face: h.TARGETS[i]}
                    )
            if j in (0, 2):
                box(
                    side(2.00, 2.08),
                    (y + 0.064, y + 0.27),
                    (1.272, 1.436),
                    h._STEEL,
                    4,
                    **{face: h.SENSOR}
                )
        box(side(2.031, 2.149), (-2.892, 2.964), (2.305, 2.467), mat.RUBBER, 3)
        box(side(1.911, 2.141), (-2.882, 2.964), (2.441, 2.499), mat.EDGE, 3)
        for j in range(3):
            y = -2.649 + 1.799 * j
            box(side(1.334, 1.506), (y, y + 1.769), (2.423, 2.493), h._BLACK, 3, omit=("top",))
            box(
                side(1.358, 1.482),
                (y + 0.023, y + 1.742),
                (2.414, 2.424),
                h._ALU,
                3,
                bottom=h._LAMP,
                omit=("top",),
            )
        box(
            side(1.825, 2.041),
            (-2.773, -2.504),
            (2.336, 2.49),
            h._STEEL,
            3,
            front=h.SENSOR,
            omit=("top",),
        )
        if p.wide:
            p.transfer(s * 2.049, -2.729, 1.16, 0.246, 0.12, h.STOP_PLATE, s)
        else:
            box(
                side(2.115, 2.405),
                (-3.033, -2.956),
                (1.087, 1.234),
                h._BLACK,
                3,
                front=h.STOP_PLATE,
                omit=("back",),
            )
            p.transfer(s * 2.26, -3.006, 1.393, 0.272, 0.116, mat.TAG, lod=4)
            p.pipe(
                (s * 2.26 - 0.072, -3.023, 1.158), (s * 2.26 - 0.072, -3.079, 1.158), 0.039, h._RED, 12
            )
            box(
                side(2.148, 2.361),
                (-3.018, -2.945),
                (2.132, 2.236),
                h._BLACK,
                3,
                front=h.STATUS_LENS,
                omit=("back",),
            )
        # Separate sills and rubber corner guards leave 3.808 m clear.
        box(
            side(1.904, 2.156),
            (-3.415, 2.951),
            (-0.054, 0.142),
            mat.SILL,
            3,
            top=mat.EDGE,
            omit=("bottom",),
        )
        if not p.wide:
            box(side(1.923, 1.993), (-3.359, 2.705), (0.135, 0.161), mat.STRIPE, 4)
        l, r = side(1.904, 2.156)
        p.quad(
            [(l, -4.08, 0.018), (r, -4.08, 0.018), (r, -3.415, 0.143), (l, -3.415, 0.143)],
            mat.SILL if p.wide else h.WARNING,
            3,
        )
        for x in (l, r):
            q = [(x, -4.08, 0.002), (x, -3.415, 0.002), (x, -3.415, 0.143), (x, -4.08, 0.018)]
            p.quad(q if x == r else q[::-1], h._DARK, 3)
        box(
            side(0.456, 1.33),
            (2.777, 2.97),
            (-0.025, 0.162),
            mat.RUBBER,
            3,
            front=h.WARNING,
            omit=("bottom",),
        )
        for y in (-1.88, 0.12, 2.28):
            box(side(1.943, 1.99), (y - 0.035, y + 0.035), (0.144, 0.311), h._STEEL, 4)
        p.pipe((s * 1.966, -2.16, 0.307), (s * 1.966, 2.627, 0.307), 0.028, h._ALU)
    for y in (-2.695, -0.842, 1.031):
        box(
            (-0.237, 0.237),
            (y, y + 1.589),
            (2.437, 2.489),
            mat.BLACK,
            4,
            bottom=mat.INTAKE,
            omit=("top",),
        )
    box((-2.066, 2.076), (2.774, 3.014), (2.367, 2.495), h._STEEL, 3, front=mat.BLACK)
    box(
        (-0.68, 0.68),
        (2.754, 2.812),
        (2.387, 2.468),
        h._BLACK,
        3,
        front=h.STATUS_STRIP if p.gen == 4 else h._LAMP,
    )


def pallet(p):
    p.plate(-1.903, 1.903, -3.414, 2.992, 0.012, h._BLACK, 2)
    for sign in (-1, 1):

        def side(a, b):
            return (a, b) if sign > 0 else (-b, -a)

        def tile(a, b, y0, y1, z, tex):
            p.plate(*side(a, b), y0, y1, z, tex, 3)

        for a, b in ((0.01, 0.317), (1.137, 1.89)):
            for j in range(5):
                y = -3.407 + j * 1.237
                tile(a, b, y, y + 1.222, 0.026, mat.DECK)
        for y0, y1 in [(-3.406, -1.67), (-0.851, 0.821), (1.64, 2.742)]:
            tile(0.334, 1.122, y0, y1, 0.026, mat.TRACK)
        # Give the narrow lane stripes enough repeats along their length
        # to keep the paint scratches at human scale.
        for j in range(6):
            y = -3.407 + j * 1.0256
            stripe = (mat.FINISH, 2816 + (j % 3) * 236, 1600, 88, 448)
            tile(1.332, 1.45, y, y + 1.0256, 0.029, stripe)
        for y in (() if p.xinduqiao else (-2.83, 1.96)):
            p.plate(*side(0.011, 0.314), y, y + 0.066, 0.029, mat.CLEARANCE)

        for i in range(4):
            y = -3.22 + 1.46 * i
            tile(1.545, 1.775, y, y + 1.122, 0.037, mat.INTAKE)
        for center in (-1.26, 1.23):
            for j in range(8):
                y = center + 0.094 * (j - 3.5)
                a, b = side(0.341, 1.12)
                for k in range(6):

                    def crown(x, t):
                        angle = (t - 3) * 0.474
                        return (
                            x,
                            y + 0.045 * math.sin(angle),
                            0.006 + 0.037 * math.cos(angle) + 0.003 * abs(j - 3.5),
                        )

                    p.quad(
                        [crown(a, k), crown(b, k), crown(b, k + 1), crown(a, k + 1)],
                        mat.BANDS[k],
                        4,
                    )
            for s in (-1, 1):
                y = center + 0.394 * s
                tile(0.337, 1.124, y - 0.011, y + 0.011, 0.046, mat.EDGE)
        for l, r, tex in (
            (0.009, 0.324, mat.DECK),
            (0.339, 1.125, mat.RAMP),
            (1.137, 1.327, mat.DECK),
            (1.332, 1.45, mat.STRIPE),
            (1.457, 1.891, mat.DECK),
        ):
            a, b = side(l, r)
            p.quad([(a, -4.08, 0.008), (b, -4.08, 0.008), (b, -3.415, 0.027), (a, -3.415, 0.027)], tex, 3)

        if p.xinduqiao:
            # Two rows of pale, segmented tread strips on each wheel ramp.
            # They sit above the apron, under the 60 mm clearance threshold.
            for y in (-3.95, -3.69):
                for j in range(10):
                    x = 0.362 + j * 0.074
                    tile(x, x + 0.069, y, y + 0.166, 0.033, mat.BANDS[3])


def plant(p):
    if p.style.plant == "rear":
        # No exposed front condenser in the photographed views.
        for x in (-6.42, -5.32):
            p.box(
                (x - 0.51, x + 0.51), (3.21, 4.006), (-0.05, 1.94), h._STEEL, 3, back=h.DOOR, top=h.VENT
            )
        return
    if p.style.plant == "covered":
        # The site has a plain cover, a narrow red emergency cabinet and
        # exposed vents only on the end, with no yellow bollards at the door.
        p.box(
            (2.615, 3.99), (-2.553, 2.511), (-0.03, 0.17), mat.SILL, 2, front=h.WARNING, omit=("bottom",)
        )
        p.box((2.674, 3.92), (-2.463, 2.433), (0.16, 2.17), mat.CASING, 2, right=h.REAR, back=h.DOOR)
        p.box((2.739, 3.882), (-2.513, -2.431), (0.187, 2.155), h._STEEL, 3, front=mat.HOUSING)
        p.box((2.667, 3.937), (-2.531, 2.471), (2.16, 2.21), mat.EDGE, 3, top=h._ALU)
        p.box((2.824, 3.79), (-2.278, -1.25), (2.203, 2.246), mat.EDGE, 3, top=h.VENT)
        if not p.xinduqiao:
            return
        p.box((2.566, 3.021), (-3.092, -2.594), (0.032, 0.864), mat.VERMILION, 3)
        p.box((2.549, 3.042), (-3.118, -2.566), (0.861, 0.893), mat.VERMILION, 3)
        p.box((2.578, 3.009), (-3.096, -3.086), (0.067, 0.836), mat.RUBBER, 3)
        for x in (2.582, 2.796):
            p.box((x, x + 0.208), (-3.106, -3.093), (0.074, 0.828), mat.VERMILION, 3)
        p.pipe((2.838, -3.103, 0.485), (2.838, -3.129, 0.485), 0.014, h._ALU, 10)
        p.box((3.48, 3.501), (-2.573, -2.501), (0.81, 1.125), h._STEEL, 4)
        for x in (2.613, 2.967):
            p.cylinder(x, -3.046, (-0.03, 0.062), 0.028, h._BLACK, 4)
        p.transfer(3.927, -1.325, 1.445, 0.32, 0.4, mat.DANGER, -1, 4)
        return
    # Louvered thermal plant beside the bay. Keep the staging side clear.
    box = p.box
    # Keep only one cabinet across the facade. The secondary board is
    # installed behind the condenser along the long side of the station.
    box((2.605, 3.983), (-2.769, 2.54), (-0.049, 0.182), mat.SILL, 2, front=h.WARNING, omit=("bottom",))
    box((2.683, 3.912), (-2.684, 0.518), (0.165, 2.155), mat.BLACK, 2, right=h.REAR, back=h.DOOR)
    box((2.66, 3.932), (-2.717, 0.546), (2.146, 2.216), mat.EDGE, 3, top=h._STEEL)
    for i in range(2):
        x = 2.718 + i * 0.582
        box((x, x + 0.569), (-2.714, -2.68), (0.245, 2.10), h._STEEL, 3, front=mat.INTAKE, omit=("back",))
        for j in range(19):
            z = 0.289 + j * 0.093
            box((x + 0.012, x + 0.557), (-2.758, -2.705), (z, z + 0.022), h._DARK, 4, omit=("back",))
        for z in (0.344, 1.181, 1.967):
            box((x + 0.54, x + 0.568), (-2.751, -2.697), (z, z + 0.088), mat.EDGE, 4)
        y = -2.515 + i * 1.426
        box((2.786, 3.81), (y, y + 1.045), (2.209, 2.285), mat.EDGE, 3, top=h.VENT, omit=("bottom",))
    p.transfer(3.296, -2.768, 1.753, 0.454, 0.132, mat.RATING, lod=4)
    p.transfer(3.526, -2.765, 0.782, 0.14, 0.176, mat.DANGER, lod=4)
    for y in (-2.601, -1.068, 0.348):
        box((3.9, 3.949), (y, y + 0.048), (0.235, 2.118), h._ALU, 4, omit=("left",))
    box(
        (2.755, 3.843),
        (0.813, 2.44),
        (0.158, 1.945),
        h._ALU,
        3,
        right=h.DOOR,
        back=mat.ALLOY,
        omit=("bottom",),
    )
    box((2.72, 3.886), (0.784, 2.472), (1.94, 2.005), mat.EDGE, 3, top=h._WHITE)
    for z in (0.43, 0.67):
        p.pipe((3.448, 0.512, z), (3.448, 0.819, z), 0.052, h._DARK)
    # Two independently bolted yellow/black rubber bollards protect the cabinet.
    for x in (2.796, 3.822):
        y = -3.092
        p.cylinder(x, y, (-0.05, 0.045), 0.145, h._DARK, 3, 16)
        for a, b, tex in (
            (0.041, 0.209, h._BLACK),
            (0.207, 0.327, h._GOLD),
            (0.326, 0.444, h._BLACK),
            (0.441, 0.556, h._GOLD),
            (0.554, 0.659, h._BLACK),
            (0.658, 0.671, h._ALU),
        ):
            p.cylinder(x, y, (a, b), 0.078, tex, 3, 16)
        for k in range(4):
            a = k * math.pi * 0.5 + 0.785
            p.cylinder(
                x + 0.114 * math.cos(a), y + 0.114 * math.sin(a), (0.04, 0.058), 0.014, h._ALU, 4, 6
            )


def surroundings(p, key):
    # One continuous fine concrete surface across the WS2 apron. This lies
    # beneath the existing 21 mm paint and does not participate in HOT.
    points = [(-8.385, -16.48), (13.385, -16.48), (13.385, 6.78), (-8.385, 6.78)]
    p.face(
        [(x, y, 0.005) for x, y in points],
        (mat.PAVING,),
        3,
        [((x + 8.385) * 3 / 21.77, (6.78 - y) * 3 / 23.26) for x, y in points],
    )
    # The skirt and channel grating are visual overlays on the WS2 surface.
    # Road paint starts further out, at -4.32 m.
    for x0, x1, y in ((-7.661, -2.16, -2.875), (2.163, 4.08, -2.46)):
        p.plate(x0, x1, -3.26, y, 0.014, mat.SLAB, 3)
        for k in range(4):
            x = x0 + (x1 - x0) * k / 4
            p.plate(x, x + (x1 - x0) / 4, -3.344, -3.257, 0.015, mat.DRAIN, 3)
    for j in range(8):
        x = -7.493 + j * 1.543
        p.plate(x, x + 1.535, 3.218, 3.412, 0.014, mat.DRAIN, 3)
    if p.style.chevrons:
        for x in (-4.16, -3.18):
            # Twin vehicle alignment chevrons on the public forecourt.
            for flip in (-1, 1):
                u = x + 0.025 * flip
                a, b = sorted((u, u + 0.425 * flip))
                ya, yb = (-5.6, -6.01) if flip == 1 else (-6.01, -5.6)
                p.quad(
                    [(a, ya - 0.132, 0.022), (b, yb - 0.132, 0.022), (b, yb, 0.022), (a, ya, 0.022)],
                    mat.PAINT,
                    3,
                )
    if key == "xinduqiao":
        embankment(p)
        # Keep hatching clear of the blue starting box and the adjacent
        # waiting stall. The marked road and the pilot path are unchanged.
        for y in (-9.16, -11.77):
            p.plate(-8.31, -1.49, y, y + 0.063, 0.021, mat.PAINT)
        for j in range(9):
            x = -8.30 + j * 0.585
            p.quad(
                [
                    (x, -9.16, 0.021),
                    (x + 1.95, -11.706, 0.021),
                    (x + 2.05, -11.706, 0.021),
                    (x + 0.10, -9.16, 0.021),
                ],
                mat.PAINT,
                4,
            )
    # Rubber parking stops line the adjacent waiting area, outside the path.
    for x in (() if p.xinduqiao else (-6.978, -5.401)):
        p.box(
            (x - 0.266, x + 0.266),
            (-4.058, -3.907),
            (-0.039, 0.102),
            mat.RUBBER,
            3,
            front=h.WARNING,
            omit=("bottom",),
        )


def model(mesh, site):
    p = Building(site)
    architecture(p)
    roof(p)
    interior(p)
    pallet(p)
    plant(p)
    surroundings(p, site["key"])
    contact_layer(p)
    return p.flush(mesh)


def contact_layer(p):
    x0, x1, y0, y1 = mat.BOUNDS
    uv0, uv1 = (0.5, 1.0) if p.style.plant != "side" else (0.0, 0.5)
    # Lay the central strip over the roller crowns (max 53 mm). Stop at the
    # approach guides. Neither these quads nor the raised tracks are HOT.
    for a, b, z in [(x0, -1.904, 0.018), (-1.904, 1.904, 0.056), (1.904, x1, 0.018)]:
        left = (a - x0) / (x1 - x0)
        right = (b - x0) / (x1 - x0)
        p.face(
            [(a, y0, z), (b, y0, z), (b, y1, z), (a, y1, z)],
            (mat.SHADOW,),
            3,
            [(left, uv1), (right, uv1), (right, uv0), (left, uv0)],
        )


def embankment(p):
    """A short earth cutting behind the Xinduqiao plinth, inside the WS2 pad."""
    rng = np.random.default_rng(318)
    edge = np.linspace(-8.34, 13.28, 49)

    def crest(x):
        return max(1.07, min(8.72, 6.46 + 0.216 * (x + 6), 1.2 + (13.28 - x) * 1.05))

    for k in range(12):
        a = edge[4 * k]
        b = edge[4 * k + 4]
        base = (mat.PAVING, (k % 4) * 246, 265 + (k // 4) * 154, 246, 142)
        p.box((a + 0.005, b - 0.005), (4.43, 4.745), (-0.05, 0.885), base, 3, omit=("bottom",))
    p.box((-8.35, 13.30), (4.398, 4.796), (0.865, 0.942), mat.SILL, 3, top=h._STEEL)
    # Uneven cross-sections give the cut real relief when seen obliquely.
    front = []
    for x in edge:
        top = crest(x) + rng.uniform(-0.087, 0.087)
        row = []
        for step in range(9):
            t = step / 8
            inset = math.sin(t * math.pi)
            row.append(
                (
                    x + rng.uniform(-0.095, 0.095) * inset,
                    4.682 + 1.749 * t + rng.uniform(-0.16, 0.16) * inset,
                    0.867 + (top - 0.867) * t + rng.uniform(-0.055, 0.055) * inset,
                )
            )
        front.append(row)

    def uv(u, v):
        return (0.01 + 0.98 * u, 0.99 - 0.98 * v)

    for i in range(48):
        a, b = front[i], front[i + 1]
        lo, hi = (i % 24) / 24, (i % 24 + 1) / 24
        if i >= 24:
            lo, hi = 1 - lo, 1 - hi
        for j in range(8):
            v, w = j / 8, (j + 1) / 8
            p.face(
                (a[j], b[j], b[j + 1], a[j + 1]),
                mat.ROCK,
                2,
                (uv(lo, v), uv(hi, v), uv(hi, w), uv(lo, w)),
            )
        # A narrow crest and a screened back close the mesh from above.
        u, v = (edge[i], 6.77, a[-1][2]), (edge[i + 1], 6.77, b[-1][2])
        p.face((a[-1], b[-1], v, u), mat.ROCK, 2, (uv(lo, 0.94), uv(hi, 0.94), uv(hi, 1), uv(lo, 1)))
        p.face(
            ((v[0], 6.77, -0.09), (u[0], 6.77, -0.09), u, v),
            mat.ROCK,
            2,
            (uv(hi, 0), uv(lo, 0), uv(lo, 1), uv(hi, 1)),
        )
    for row in (front[0], front[-1]):
        for a, b in zip(row, row[1:]):
            quad = [a, (a[0], 6.77, a[2]), (b[0], 6.77, b[2]), b]
            p.quad(quad if row is front[-1] else quad[::-1], mat.ROCK, 3)
    # The cut returns along the narrow service strip at the west end.
    # The height tapers towards the apron so there is no exposed cliff edge.
    for j in range(8):
        f0 = j / 8
        f1 = (j + 1) / 8

        def wing(f):
            return (-8.15 + 0.105 * math.sin(f * 11), -3.62 + 10.04 * f, 0.21 + 5.8 * f**0.49)

        a, b = wing(f0), wing(f1)
        p.face(
            ((a[0], a[1], -0.065), (b[0], b[1], -0.065), b, a),
            mat.ROCK,
            2,
            (uv(f0, 0), uv(f1, 0), uv(f1, 1), uv(f0, 1)),
        )
        p.face(
            ((-8.36, b[1], -0.065), (-8.36, a[1], -0.065), a, b),
            mat.ROCK,
            2,
            (uv(f1, 0), uv(f0, 0), uv(f0, 1), uv(f1, 1)),
        )
    last = None
    for i in range(1, 42, 6):
        x, y, z = front[i][-1]
        p.box((x - 0.10, x + 0.10), (6.394, 6.668), (z - 0.123, z + 0.15), h._ALU, 3)
        p.cylinder(x, 6.568, (z + 0.145, z + 1.372), 0.029, h._WHITE, 3)
        p.pipe((x, 6.568, z + 1.36), (x, 6.398, z + 1.59), 0.022, h._STEEL, 6)
        if last:
            for height in (0.42, 0.82, 1.22, 1.52):
                p.pipe((last[0], 6.56, last[1] + height), (x, 6.56, z + height), 0.009, h._STEEL, 6)
        last = x, z
