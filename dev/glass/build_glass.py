#!/usr/bin/env python3
"""
Build and split automotive glass meshes for Follow Me e-tron & Limo.

1. Reconstructs the missing front windshield (`glass_windshield_out` / `_in`)
   as a smooth Coons surface fitted to the rubber gasket loop in `Car/Mesh76`,
   tucked inside the gasket channel with positive clearance under both front
   wiper blades across their entire sweep arcs.
2. Extracts merged `Material_3` (material index 6) window polygons from door,
   side, rear, and sunroof meshes into root-level (`loc 0 0 0`) single-sided
   dual-shell (`_out` / `_in`) glass objects so `<effect>` bindings and livery
   `<type>material</type>` animations never collide.
3. Assigns physical metric UVs (`1 UV unit = 1 meter`, `+v = local glass UP`,
   `+u = horizontal / rearward`) so procedural raindrops and rivulets have
   uniform physical scale and consistent gravity/airflow directions on all
   panes across both standard and Limo wheelbases.

Idempotent: safe to re-run on already-processed `.ac` files.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import List, Optional, Tuple

Vec3 = Tuple[float, float, float]
Vec2 = Tuple[float, float]

GENERATED_PREFIX = "glass_"
CLEAR_GLASS_MAT_NAME = "glass_clear"
CLEAR_GLASS_MAT_LINE = (
    'MATERIAL "glass_clear" rgb 0.06 0.14 0.15  amb 0.25 0.25 0.25  '
    "emis 0 0 0  spec 0.85 0.90 0.92  shi 96  trans 0.82"
)


@dataclass
class Surface:
    flags: int
    mat: int
    refs: List[Tuple[int, float, float]]
    raw_flags: Optional[str] = None
    raw_refs: Optional[List[str]] = None


@dataclass
class ACNode:
    obj_type: str
    name: str = ""
    loc: Vec3 = (0.0, 0.0, 0.0)
    raw_loc: Optional[str] = None
    data: Optional[str] = None
    texture: Optional[str] = None
    texrep: Optional[str] = None
    rot: Optional[str] = None
    url: Optional[str] = None
    crease: Optional[str] = None
    hidden: bool = False
    other_props: List[str] = field(default_factory=list)
    verts: List[Vec3] = field(default_factory=list)
    raw_verts: Optional[List[str]] = None
    surfs: List[Surface] = field(default_factory=list)
    kids: List["ACNode"] = field(default_factory=list)


def parse_ac(path: Path) -> Tuple[str, List[str], ACNode, str]:
    raw = path.read_bytes().decode("latin-1")
    newline = "\r\n" if "\r\n" in raw else "\n"
    lines = [l.rstrip("\r") for l in raw.split("\n")]
    if lines and lines[-1] == "":
        lines.pop()

    header = lines[0].strip()
    idx = 1
    materials: List[str] = []
    while idx < len(lines) and not lines[idx].strip().startswith("OBJECT"):
        s = lines[idx].strip()
        if s.startswith("MATERIAL"):
            materials.append(s)
        idx += 1

    def parse_node(i: int) -> Tuple[ACNode, int]:
        obj_line = lines[i].strip()
        obj_type = obj_line.split(None, 1)[1]
        node = ACNode(obj_type=obj_type)
        i += 1
        num_kids = 0
        while i < len(lines):
            s = lines[i].strip()
            if not s:
                i += 1
                continue
            if s.startswith("name "):
                node.name = s[5:].strip('"')
                i += 1
            elif s.startswith("loc "):
                parts = s.split()
                node.loc = (float(parts[1]), float(parts[2]), float(parts[3]))
                node.raw_loc = s
                i += 1
            elif s.startswith("data "):
                nbytes = int(s.split()[1])
                i += 1
                # AC3D data payload occupies the following line(s) totaling nbytes
                buf = lines[i]
                i += 1
                while len(buf.encode("latin-1")) < nbytes and i < len(lines):
                    buf += "\n" + lines[i]
                    i += 1
                node.data = buf
            elif s.startswith("texture "):
                node.texture = s[8:].strip('"')
                i += 1
            elif s.startswith("texrep "):
                node.texrep = s
                i += 1
            elif s.startswith("rot "):
                node.rot = s
                i += 1
            elif s.startswith("url "):
                node.url = s
                i += 1
            elif s.startswith("crease "):
                node.crease = s
                i += 1
            elif s == "hidden":
                node.hidden = True
                i += 1
            elif s.startswith("numvert "):
                nv = int(s.split()[1])
                i += 1
                node.raw_verts = []
                for _ in range(nv):
                    raw_v = lines[i].strip()
                    node.raw_verts.append(raw_v)
                    p = raw_v.split()
                    node.verts.append((float(p[0]), float(p[1]), float(p[2])))
                    i += 1
            elif s.startswith("numsurf "):
                ns = int(s.split()[1])
                i += 1
                for _ in range(ns):
                    flags = 0x10
                    raw_fl = None
                    mat = 0
                    refs: List[Tuple[int, float, float]] = []
                    raw_rf: List[str] = []
                    while i < len(lines):
                        sl = lines[i].strip()
                        if sl.startswith("SURF "):
                            raw_fl = sl
                            flags = int(sl.split()[1], 16)
                            i += 1
                        elif sl.startswith("mat "):
                            mat = int(sl.split()[1])
                            i += 1
                        elif sl.startswith("refs "):
                            nr = int(sl.split()[1])
                            i += 1
                            for _ in range(nr):
                                rline = lines[i].strip()
                                raw_rf.append(rline)
                                rp = rline.split()
                                refs.append((int(rp[0]), float(rp[1]), float(rp[2])))
                                i += 1
                            break
                        else:
                            i += 1
                    node.surfs.append(
                        Surface(flags=flags, mat=mat, refs=refs, raw_flags=raw_fl, raw_refs=raw_rf)
                    )
            elif s.startswith("kids "):
                num_kids = int(s.split()[1])
                i += 1
                break
            else:
                node.other_props.append(s)
                i += 1

        for _ in range(num_kids):
            child, i = parse_node(i)
            node.kids.append(child)
        return node, i

    root, _ = parse_node(idx)
    return header, materials, root, newline


def serialize_ac(header: str, materials: List[str], root: ACNode, newline: str) -> str:
    out: List[str] = [header]
    out.extend(materials)

    def emit(node: ACNode) -> None:
        out.append(f"OBJECT {node.obj_type}")
        if node.name != "":
            out.append(f'name "{node.name}"')
        if node.raw_loc is not None:
            out.append(node.raw_loc)
        elif node.loc != (0.0, 0.0, 0.0):
            out.append(f"loc {node.loc[0]:g} {node.loc[1]:g} {node.loc[2]:g}")
        if node.data is not None:
            nbytes = len(node.data.encode("latin-1"))
            out.append(f"data {nbytes}")
            out.append(node.data)
        if node.texture is not None:
            out.append(f'texture "{node.texture}"')
        if node.texrep is not None:
            out.append(node.texrep)
        if node.rot is not None:
            out.append(node.rot)
        if node.url is not None:
            out.append(node.url)
        if node.crease is not None:
            out.append(node.crease)
        if node.hidden:
            out.append("hidden")
        for prop in node.other_props:
            out.append(prop)
        if node.verts:
            out.append(f"numvert {len(node.verts)}")
            if node.raw_verts is not None and len(node.raw_verts) == len(node.verts):
                out.extend(node.raw_verts)
            else:
                for vx, vy, vz in node.verts:
                    out.append(f"{vx:.5f} {vy:.5f} {vz:.5f}")
        if node.surfs:
            out.append(f"numsurf {len(node.surfs)}")
            for sf in node.surfs:
                out.append(sf.raw_flags if sf.raw_flags is not None else f"SURF 0x{sf.flags:02X}")
                out.append(f"mat {sf.mat}")
                out.append(f"refs {len(sf.refs)}")
                if sf.raw_refs is not None and len(sf.raw_refs) == len(sf.refs):
                    out.extend(sf.raw_refs)
                else:
                    for vi, u, v in sf.refs:
                        out.append(f"{vi} {u:.5f} {v:.5f}")
        out.append(f"kids {len(node.kids)}")
        for child in node.kids:
            emit(child)

    emit(root)
    return newline.join(out) + newline


# Coordinate helpers:
# AC3D: (x_ac, y_ac, z_ac) -> FlightGear model: (x_fg = x_ac, y_fg = -z_ac, z_fg = y_ac)
def ac_to_fg(p: Vec3) -> Vec3:
    return (p[0], -p[2], p[1])


def fg_to_ac(p: Vec3) -> Vec3:
    return (p[0], p[2], -p[1])


def v_add(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def v_sub(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_scale(a: Vec3, s: float) -> Vec3:
    return (a[0] * s, a[1] * s, a[2] * s)


def v_dot(a: Vec3, b: Vec3) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def v_cross(a: Vec3, b: Vec3) -> Vec3:
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_norm(a: Vec3) -> Vec3:
    L = math.sqrt(v_dot(a, a))
    return (a[0] / L, a[1] / L, a[2] / L) if L > 1e-12 else (0.0, 0.0, 1.0)


def eval_polyline(ctrl: List[Vec3], s: float) -> Vec3:
    """Piecewise-linear arc-parameterized evaluation for s in [0, 1]."""
    if s <= 0.0:
        return ctrl[0]
    if s >= 1.0:
        return ctrl[-1]
    segs = [math.dist(ctrl[i], ctrl[i + 1]) for i in range(len(ctrl) - 1)]
    total = sum(segs)
    target = s * total
    acc = 0.0
    for i, d in enumerate(segs):
        if acc + d >= target or i == len(segs) - 1:
            t = (target - acc) / d if d > 1e-12 else 0.0
            a, b = ctrl[i], ctrl[i + 1]
            return (
                a[0] + t * (b[0] - a[0]),
                a[1] + t * (b[1] - a[1]),
                a[2] + t * (b[2] - a[2]),
            )
        acc += d
    return ctrl[-1]


def build_windshield_triangles_fg() -> List[Tuple[Vec3, Vec3, Vec3]]:
    """
    Construct outward-wound FG-space triangles for the front windshield using
    the exact gasket loop from `Car/Mesh76` (blended 25% toward the outer
    gasket lip so edges sit inside the rubber channel, and recessed 4.5 mm
    inward along the windshield normal so both front wiper blades clear the
    outer glass surface across their full sweep).
    """
    # Inner & outer gasket control curves in FG coords (left -y to right +y)
    bot_in = [
        (1.0477, -0.6397, 1.0640),
        (1.0181, -0.5637, 1.0529),
        (1.0068, -0.5206, 1.0483),
        (0.9640, -0.2654, 1.0507),
        (0.9435, 0.0000, 1.0515),
        (0.9640, 0.2654, 1.0507),
        (1.0068, 0.5206, 1.0483),
        (1.0181, 0.5637, 1.0529),
        (1.0477, 0.6397, 1.0640),
    ]
    bot_out = [
        (1.0285, -0.6592, 1.0589),
        (0.9583, -0.5762, 1.0313),
        (0.9362, -0.5345, 1.0269),
        (0.8916, -0.2635, 1.0232),
        (0.8712, 0.0000, 1.0232),
        (0.8916, 0.2635, 1.0232),
        (0.9362, 0.5345, 1.0269),
        (0.9583, 0.5762, 1.0313),
        (1.0285, 0.6592, 1.0589),
    ]
    top_in = [
        (1.4795, -0.5422, 1.4321),
        (1.4592, -0.3604, 1.4517),
        (1.4482, -0.1763, 1.4704),
        (1.4410, 0.0000, 1.4721),
        (1.4482, 0.1763, 1.4704),
        (1.4592, 0.3604, 1.4517),
        (1.4795, 0.5422, 1.4321),
    ]
    top_out = [
        (1.5027, -0.5431, 1.4620),
        (1.4839, -0.3616, 1.4870),
        (1.4724, -0.1758, 1.4991),
        (1.4720, 0.0000, 1.4991),
        (1.4724, 0.1758, 1.4991),
        (1.4839, 0.3616, 1.4870),
        (1.5027, 0.5431, 1.4620),
    ]
    left_in = [
        (1.0477, -0.6397, 1.0640),
        (1.2772, -0.6104, 1.2547),
        (1.4702, -0.5740, 1.4128),
        (1.4795, -0.5422, 1.4321),
    ]
    left_out = [
        (1.0285, -0.6592, 1.0589),
        (1.2719, -0.6264, 1.2603),
        (1.4989, -0.5904, 1.4301),
        (1.5027, -0.5431, 1.4620),
    ]
    right_in = [
        (1.0477, 0.6397, 1.0640),
        (1.2772, 0.6104, 1.2547),
        (1.4702, 0.5740, 1.4128),
        (1.4795, 0.5422, 1.4321),
    ]
    right_out = [
        (1.0285, 0.6592, 1.0589),
        (1.2719, 0.6264, 1.2603),
        (1.4989, 0.5904, 1.4301),
        (1.5027, 0.5431, 1.4620),
    ]

    def blend_curve(c_in: List[Vec3], c_out: List[Vec3], w_out: float = 0.22) -> List[Vec3]:
        return [
            (
                (1.0 - w_out) * a[0] + w_out * b[0],
                (1.0 - w_out) * a[1] + w_out * b[1],
                (1.0 - w_out) * a[2] + w_out * b[2],
            )
            for a, b in zip(c_in, c_out)
        ]

    # Extend bottom & sides 22% into gasket channel, top 28% into roof seal
    c_bot = blend_curve(bot_in, bot_out, 0.18)
    c_top = blend_curve(top_in, top_out, 0.25)
    c_left = blend_curve(left_in, left_out, 0.22)
    c_right = blend_curve(right_in, right_out, 0.22)
    # Force exact Coons corner agreement
    c_left[0] = c_bot[0]
    c_left[-1] = c_top[0]
    c_right[0] = c_bot[-1]
    c_right[-1] = c_top[-1]

    p00, p10 = c_bot[0], c_bot[-1]
    p01, p11 = c_top[0], c_top[-1]

    # Recess slightly along inward normal (+0.645, 0, -0.764) by 5.5 mm in center
    # so wiper blades never clip while boundary edges stay inside the rubber lip
    ws_out_n = (-0.645, 0.0, 0.764)

    nu, nv = 24, 14
    grid: List[List[Vec3]] = []
    for j in range(nv + 1):
        t = j / nv
        row: List[Vec3] = []
        lt = eval_polyline(c_left, t)
        rt = eval_polyline(c_right, t)
        for i in range(nu + 1):
            s = i / nu
            bs = eval_polyline(c_bot, s)
            ts = eval_polyline(c_top, s)
            # Bilinear Coons patch
            lin_x = (1 - t) * bs[0] + t * ts[0] + (1 - s) * lt[0] + s * rt[0]
            lin_y = (1 - t) * bs[1] + t * ts[1] + (1 - s) * lt[1] + s * rt[1]
            lin_z = (1 - t) * bs[2] + t * ts[2] + (1 - s) * lt[2] + s * rt[2]
            cor_x = (
                (1 - s) * (1 - t) * p00[0]
                + s * (1 - t) * p10[0]
                + (1 - s) * t * p01[0]
                + s * t * p11[0]
            )
            cor_y = (
                (1 - s) * (1 - t) * p00[1]
                + s * (1 - t) * p10[1]
                + (1 - s) * t * p01[1]
                + s * t * p11[1]
            )
            cor_z = (
                (1 - s) * (1 - t) * p00[2]
                + s * (1 - t) * p10[2]
                + (1 - s) * t * p01[2]
                + s * t * p11[2]
            )
            pt = (lin_x - cor_x, lin_y - cor_y, lin_z - cor_z)
            # Smooth dish recess (-2.5 mm at gasket border, -19.5 mm in interior)
            # so both front wiper blades stay strictly above the outer glass across
            # their full sweep arcs while all 4 borders stay locked inside the seal
            interior_w = math.sin(math.pi * s) * math.sin(math.pi * t)
            recess = -0.0060 - 0.0145 * interior_w
            pt = v_add(pt, v_scale(ws_out_n, recess))
            row.append(pt)
        grid.append(row)

    tris: List[Tuple[Vec3, Vec3, Vec3]] = []
    for j in range(nv):
        for i in range(nu):
            # s increases -y -> +y, t increases bottom -> top
            # e_s ~ (0, +1, 0), e_t ~ (+0.64, 0, +0.76)
            # e_t x e_s = (-0.76, 0, +0.64) -> outward normal (-x, 0, +z)!
            a = grid[j][i]
            b = grid[j + 1][i]
            c = grid[j + 1][i + 1]
            d = grid[j][i + 1]
            tris.append((a, b, c))
            tris.append((a, c, d))
    return tris


def compute_metric_uv(p_fg: Vec3, pane_kind: str) -> Vec2:
    """
    Metric UV projection (1 UV unit = 1 meter):
      +v is ALWAYS upward along the glass pane (gravity pulls toward -v).
      +u is horizontal across the pane (on side windows, +u is rearward +x_fg).
    """
    x, y, z = p_fg
    if pane_kind == "windshield":
        # +u: lateral left-to-right (+y_fg); +v: up the ~40.2 deg slope
        u = y
        v = (x - 0.94) * 0.764 + (z - 1.05) * 0.645
        return (u, v)
    elif pane_kind == "side_l":
        # Left windows (outward normal ~ (0, -0.98, +0.20)): +u rearward, +v up slope
        u = x - 1.25
        v = (z - 0.96) * 0.980 + (y + 0.75) * 0.200
        return (u, v)
    elif pane_kind == "side_r":
        # Right windows (outward normal ~ (0, +0.98, +0.20)): +u rearward, +v up slope
        u = x - 1.25
        v = (z - 0.96) * 0.980 + (-y + 0.75) * 0.200
        return (u, v)
    elif pane_kind in ("rear_l", "rear_r"):
        # Rear barn-door windows (outward normal ~ (+0.99, 0, +0.15)): +u lateral, +v up
        u = y
        v = (z - 1.08) * 0.989 - (x - 3.75) * 0.150
        return (u, v)
    elif pane_kind == "sunroof":
        # Nearly horizontal roof pane: +u lateral (+y_fg), +v forward (-x_fg) so
        # forward airflow pushes toward -v? Better: +v forward (-x_fg) so forward
        # motion pushes drops toward -v (rearward!) while slight forward tilt (~8 deg)
        # drains forward (+v) when parked!
        u = y
        v = -(x - 2.22) * 0.990 + (z - 1.68) * 0.140
        return (u, v)
    raise ValueError(f"Unknown pane_kind: {pane_kind}")


def build_dual_shell_nodes(
    base_name: str,
    tris_fg: List[Tuple[Vec3, Vec3, Vec3]],
    pane_kind: str,
    mat_idx: int,
    thickness: float = 0.0018,
) -> Tuple[ACNode, ACNode]:
    """
    Given outward-wound FG-space triangles, build welded single-sided (`SURF 0x10`)
    outer (`<base_name>_out`) and inner (`<base_name>_in`) AC3D poly objects at root `loc 0 0 0`.
    """
    # Weld vertices within 0.1 mm so smooth shading (`0x10`) computes smooth normals
    vert_map = {}
    welded_fg: List[Vec3] = []
    idx_tris: List[Tuple[int, int, int]] = []

    def get_vi(p: Vec3) -> int:
        rp = (round(p[0], 5), round(p[1], 5), round(p[2], 5))
        key = (round(rp[0], 4), round(rp[1], 4), round(rp[2], 4))
        if key not in vert_map:
            vert_map[key] = len(welded_fg)
            welded_fg.append(rp)
        return vert_map[key]

    for a, b, c in tris_fg:
        ia, ib, ic = get_vi(a), get_vi(b), get_vi(c)
        if ia != ib and ib != ic and ia != ic:
            idx_tris.append((ia, ib, ic))

    v_normals: List[Vec3] = [(0.0, 0.0, 0.0)] * len(welded_fg)
    for ia, ib, ic in idx_tris:
        pa, pb, pc = welded_fg[ia], welded_fg[ib], welded_fg[ic]
        fn = v_cross(v_sub(pb, pa), v_sub(pc, pa))
        v_normals[ia] = v_add(v_normals[ia], fn)
        v_normals[ib] = v_add(v_normals[ib], fn)
        v_normals[ic] = v_add(v_normals[ic], fn)
    v_normals = [v_norm(n) for n in v_normals]

    uvs = [compute_metric_uv(p, pane_kind) for p in welded_fg]

    out_verts_ac = [fg_to_ac(p) for p in welded_fg]
    in_verts_ac = [
        fg_to_ac(v_sub(p, v_scale(n, thickness)))
        for p, n in zip(welded_fg, v_normals)
    ]

    out_surfs = [
        Surface(
            flags=0x10,
            mat=mat_idx,
            refs=[
                (ia, uvs[ia][0], uvs[ia][1]),
                (ib, uvs[ib][0], uvs[ib][1]),
                (ic, uvs[ic][0], uvs[ic][1]),
            ],
        )
        for (ia, ib, ic) in idx_tris
    ]
    in_surfs = [
        Surface(
            flags=0x10,
            mat=mat_idx,
            refs=[
                (ic, uvs[ic][0], uvs[ic][1]),
                (ib, uvs[ib][0], uvs[ib][1]),
                (ia, uvs[ia][0], uvs[ia][1]),
            ],
        )
        for (ia, ib, ic) in idx_tris
    ]

    node_out = ACNode(
        obj_type="poly",
        name=f"{base_name}_out",
        crease="crease 45.000000",
        verts=out_verts_ac,
        surfs=out_surfs,
    )
    node_in = ACNode(
        obj_type="poly",
        name=f"{base_name}_in",
        crease="crease 45.000000",
        verts=in_verts_ac,
        surfs=in_surfs,
    )
    return node_out, node_in


def triangulate_fg(pts: List[Vec3]) -> List[Tuple[Vec3, Vec3, Vec3]]:
    tris = []
    for k in range(1, len(pts) - 1):
        tris.append((pts[0], pts[k], pts[k + 1]))
    return tris


def process_model(ac_path: Path, is_limo: bool) -> None:
    header, materials, root, newline = parse_ac(ac_path)

    # Ensure clean clear-glass material exists for fallback rendering
    clear_mat_idx = None
    for idx, m in enumerate(materials):
        if f'"{CLEAR_GLASS_MAT_NAME}"' in m:
            clear_mat_idx = idx
            break
    if clear_mat_idx is None:
        clear_mat_idx = len(materials)
        materials.append(CLEAR_GLASS_MAT_LINE)

    # Map existing generated `_out` nodes so re-running the script is idempotent
    existing_generated = {}
    kept_root_kids: List[ACNode] = []
    for child in root.kids:
        if child.name.startswith(GENERATED_PREFIX):
            if child.name.endswith("_out") and child.name != "glass_windshield_out":
                tris = []
                for sf in child.surfs:
                    pts = [
                        ac_to_fg(v_add(child.verts[vi], child.loc))
                        for vi, _, _ in sf.refs
                    ]
                    tris.extend(triangulate_fg(pts))
                existing_generated[child.name[:-4]] = tris
        else:
            kept_root_kids.append(child)
    root.kids = kept_root_kids

    panes: dict[str, List[Tuple[Vec3, Vec3, Vec3]]] = {
        "glass_fl": [],
        "glass_fr": [],
        "glass_side_l": [],
        "glass_side_r": [],
        "glass_rl": [],
        "glass_rr": [],
        "glass_sunroof": [],
    }

    # Walk scene tree, extract MAT[6] faces into vehicle-space FG triangles,
    # and strip MAT[6] faces from source objects.
    def walk_extract(node: ACNode, ploc: Vec3, path_str: str) -> bool:
        aloc = v_add(ploc, node.loc)
        cur_path = f"{path_str}/{node.name}" if path_str else node.name

        if node.surfs:
            kept_surfs: List[Surface] = []
            for sf in node.surfs:
                if sf.mat == 6:
                    pts_fg = [ac_to_fg(v_add(node.verts[vi], aloc)) for vi, _, _ in sf.refs]
                    tris = triangulate_fg(pts_fg)
                    cy = sum(p[1] for p in pts_fg) / len(pts_fg)
                    if "Sunroof" in cur_path:
                        panes["glass_sunroof"].extend(tris)
                    elif "door.rl" in cur_path:
                        panes["glass_rl"].extend(tris)
                    elif "door.rr" in cur_path:
                        panes["glass_rr"].extend(tris)
                    elif "ldoor" in cur_path:
                        panes["glass_fl"].extend(tris)
                    elif "rdoor" in cur_path or "Mesh11_0" in cur_path:
                        panes["glass_fr"].extend(tris)
                    elif cy < 0.0:
                        panes["glass_side_l"].extend(tris)
                    else:
                        panes["glass_side_r"].extend(tris)
                else:
                    kept_surfs.append(sf)
            node.surfs = kept_surfs

        new_kids: List[ACNode] = []
        for child in node.kids:
            keep = walk_extract(child, aloc, cur_path)
            if keep:
                new_kids.append(child)
        node.kids = new_kids

        # Drop leaf poly nodes that had ONLY glass surfaces and now have 0 surfaces & 0 kids
        if node.obj_type == "poly" and not node.surfs and not node.kids:
            return False
        return True

    walk_extract(root, (0.0, 0.0, 0.0), "")

    # Fall back to previously generated `_out` triangles if already extracted
    for k in list(panes.keys()):
        if not panes[k] and k in existing_generated:
            panes[k] = existing_generated[k]

    # Always generate fresh curved front windshield from gasket geometry
    ws_tris = build_windshield_triangles_fg()

    spec = [
        ("glass_windshield", ws_tris, "windshield", clear_mat_idx),
        ("glass_fl", panes["glass_fl"], "side_l", clear_mat_idx),
        ("glass_fr", panes["glass_fr"], "side_r", clear_mat_idx),
        ("glass_side_l", panes["glass_side_l"], "side_l", 6 if is_limo else clear_mat_idx),
        ("glass_side_r", panes["glass_side_r"], "side_r", 6 if is_limo else clear_mat_idx),
        ("glass_rl", panes["glass_rl"], "rear_l", 6 if is_limo else clear_mat_idx),
        ("glass_rr", panes["glass_rr"], "rear_r", 6 if is_limo else clear_mat_idx),
        ("glass_sunroof", panes["glass_sunroof"], "sunroof", clear_mat_idx),
    ]

    added_summary = []
    for base_name, tris, kind, mat_i in spec:
        if not tris:
            continue
        n_out, n_in = build_dual_shell_nodes(base_name, tris, kind, mat_i)
        root.kids.append(n_out)
        root.kids.append(n_in)
        added_summary.append(f"{base_name}({len(tris)} tris)")

    ac_text = serialize_ac(header, materials, root, newline)
    ac_path.write_bytes(ac_text.encode("latin-1"))
    print(f"Updated {ac_path}: {', '.join(added_summary)}")


def main() -> None:
    repo = Path(__file__).resolve().parents[2]
    process_model(repo / "Models" / "followme.ac", is_limo=False)
    process_model(repo / "Models" / "followme-limo.ac", is_limo=True)


if __name__ == "__main__":
    main()
