"""Double-sided NIO Power wayfinding, in the vehicle's station frame.
SPDX-License-Identifier: GPL-2.0-or-later
"""

import base64
import math
from pathlib import Path
from xml.sax.saxutils import escape

import numpy as np
from PIL import Image
import power_house as house
from finishes import alpha_dds, vector_sheet, EDGE, RUBBER, PAVING
from station import MeshParts, profiles

# One common, high resolution sheet, with separate materials for the lit
# acrylic, the enamel, screen-printed names and the shadow on the concrete.
HEAD, BODY, NAME, AO = range(55, 59)
for material in (HEAD, BODY, NAME, AO):
    house.SIZES[material] = (2048, 2048)
RETURN = (BODY, 1536, 1632, 256, 416)
BEVEL = (BODY, 1792, 1632, 128, 416)
SEAL = (BODY, 1920, 1632, 128, 304)
TEAL = (HEAD, 1920, 1936, 128, 112)
R = 0.45
EDGE_WIDTH = 0.006
HALF_THICKNESS = 0.096
BOTTOM = 0.206
JOINT = 2.638
LID = 2.65
TOP = 3.165
# The labelled areas use square texels. The lower panel is unlettered.
TEXT_TOP = JOINT - (R - EDGE_WIDTH) * 2 * 1208 / 1008
TEXT_BASE = TEXT_TOP - (R - EDGE_WIDTH) * 2 * 80 / 1008


def brand_path(emblem, cx, cy, width):
    """Use the station's vetted contours, with the O counter left open."""
    _, rings = profiles(emblem)
    paths = [np.asarray(r.coords) for r in rings]
    if not emblem:
        # On the horizontal source the mark sits to the left of NIO.
        paths = [q for q in paths if q[:, 0].min() > -0.06]
    bounds = np.concatenate(paths)
    scale = width / np.ptp(bounds[:, 0])
    centre = (bounds.min(0) + bounds.max(0)) / 2
    return " ".join(
        "M" + " ".join(f"{x:.2f},{y:.2f}" for x, y in ((q - centre) * [scale, -scale] + [cx, cy])) + "Z"
        for q in paths
    )


def texture(sites):
    """Typeset in the original sign's physical proportions, before BC3 encoding."""
    from PyQt5.QtGui import QFont, QFontMetricsF, QGuiApplication

    app = QGuiApplication.instance() or QGuiApplication(["station-sign", "-platform", "offscreen"])
    brand = f"""
        <path fill="#f7fcfc" fill-rule="evenodd" d="{brand_path(False,312,300,259)}"/>
        <text x="452" y="351" fill="#f7fcfc" font-family="Helvetica Neue" font-weight="300" font-size="144px">Power</text>
        <path fill="#191c1b" fill-rule="evenodd" d="{brand_path(True,512,1108,792)}"/>
    """
    # The direction of travel in a parenthesised suffix remains part of
    # the name. Size the whole line by glyph advances instead of stretching.
    font = QFont("Heiti SC")
    font.setPixelSize(66)
    metrics = QFontMetricsF(font)
    lettering = []
    for i, c in enumerate("蔚来换电站"):
        lettering.append(
            f'<text x="{512+(i-2)*109}" y="1736" font-size="100px" stroke="#121f21" stroke-width="3">{c}</text>'
        )
    if sorted(s["power_slot"] for s in sites) != list(range(17)):
        raise ValueError("The pylon sheet needs one unique row for each of the 17 stations")
    for site in sites:
        name = site["title"].removesuffix("蔚来换电站")
        y = 96 * site["power_slot"]
        size = min(66, int(66 * 912 / metrics.horizontalAdvance(name)))
        lettering.append(f'<rect x="1024" y="{y}" width="1024" height="96" fill="#e0e6e7"/>')
        lettering.append(
            f'<text x="1536" y="{y+48+.354*size:.1f}" font-size="{size}px" stroke="#263337" stroke-width="1.4">{escape(name)}</text>'
        )
    text = '<g font-family="Heiti SC" text-anchor="middle" fill="#18272a">' + "".join(lettering) + "</g>"
    svg = Path(__file__).with_name("pylon.svg").read_text()
    # Resolve the SVG material references from the project rather than the
    # caller's working directory. Nothing is loaded by FlightGear at runtime
    # except the finished DDS.
    for name in ("cladding", "apron"):
        ref = f"materials/{name}.jpg"
        src = (Path(__file__).parent / ref).read_bytes()
        svg = svg.replace(ref, "data:image/jpeg;base64," + base64.b64encode(src).decode("ascii"))
    raw = vector_sheet(svg.replace("<!-- BRAND -->", brand).replace("<!-- TYPE -->", text), 2048, 2048)
    return alpha_dds(Image.frombytes("RGBA", (2048, 2048), raw))


class Pylon(MeshParts):
    def __init__(self, position, forward, slot):
        super().__init__(position, forward)
        self.slot = slot

    def strip(self, mat, z0, z1, rect):
        u, v, w, h = rect
        r = R - EDGE_WIDTH
        t = HALF_THICKNESS
        # A true half-turn on the reverse preserves reading direction.
        for s in (1, -1):
            self.face(
                [(-s * r, -s * t, z0), (s * r, -s * t, z0), (s * r, -s * t, z1), (-s * r, -s * t, z1)],
                (mat,),
                2,
                [
                    (u / 2048, (v + h) / 2048),
                    ((u + w) / 2048, (v + h) / 2048),
                    ((u + w) / 2048, v / 2048),
                    (u / 2048, v / 2048),
                ],
            )

    def wrap(self):
        self.strip(BODY, BOTTOM, TEXT_BASE, (8, 1832, 1008, 208))
        self.strip(NAME, TEXT_BASE, TEXT_TOP, (1032, 96 * self.slot + 8, 1008, 80))
        self.strip(BODY, TEXT_TOP, JOINT, (8, 608, 1008, 1208))
        for s in (1, -1):
            # Fold the sheet over both vertical edges. The end surfaces are
            # kept separate from the print, so light does not bend the copy.
            r = R - EDGE_WIDTH
            t = HALF_THICKNESS
            pts = [(r, -t), (R, -t + EDGE_WIDTH), (R, t - EDGE_WIDTH), (r, t)]
            for j, ((x, y), (a, b)) in enumerate(zip(pts, pts[1:])):
                self.quad(
                    [
                        (s * x, s * y, BOTTOM),
                        (s * a, s * b, BOTTOM),
                        (s * a, s * b, JOINT),
                        (s * x, s * y, JOINT),
                    ],
                    RETURN if j == 1 else BEVEL,
                    2,
                    j,
                )
        self.box((-R + 0.002, R - 0.002), (-t + 0.002, t - 0.002), (JOINT, LID), TEAL, 2)
        # A flush service cover and its fasteners are on the narrow return
        # only. Both broad faces remain unobstructed at driver eye level.
        self.box((R - 0.001, R + 0.002), (-0.064, 0.064), (0.277, 0.652), SEAL, 4, omit=("left",))
        self.box((R + 0.002, R + 0.004), (-0.062, 0.062), (0.279, 0.650), BEVEL, 4, omit=("left",))
        for z in (0.294, 0.634):
            for y in (-0.047, 0.047):
                self.quad(
                    [
                        (R + 0.005, y - 0.004, z - 0.004),
                        (R + 0.005, y + 0.004, z - 0.004),
                        (R + 0.005, y + 0.004, z + 0.004),
                        (R + 0.005, y - 0.004, z + 0.004),
                    ],
                    house._STEEL,
                    4,
                )

    def crown(self):
        # The head is flush. Radius is in the vertical plane, not a rounded
        # rectangle drawn on the front of an otherwise square cuboid.
        def outline(inset):
            r = 0.086 - inset
            pts = [(-R + inset, LID), (R - inset, LID)]
            for sign, start in ((1, 0), (-1, 90)):
                for t in np.deg2rad(np.linspace(start, start + 90, 10)):
                    pts.append((sign * (R - 0.086) + r * math.cos(t), TOP - 0.086 + r * math.sin(t)))
            return np.array(pts)

        outer = outline(0)
        inner = outline(EDGE_WIDTH)
        for sign in (1, -1):
            t = HALF_THICKNESS
            self.face(
                [(sign * x, -sign * t, z) for x, z in inner],
                (HEAD,),
                2,
                [
                    (
                        (512 + x * 1008 / (2 * (R - EDGE_WIDTH))) / 2048,
                        (592 - (z - LID) * 584 / (TOP - EDGE_WIDTH - LID)) / 2048,
                    )
                    for x, z in inner
                ],
            )
            for i in range(len(inner) - 1):
                a, b = inner[i : i + 2]
                c, d = outer[i : i + 2]

                def v(q, y):
                    return (q[0] * sign, y * sign, q[1])

                self.quad((v(a, -t), v(c, -t + EDGE_WIDTH), v(d, -t + EDGE_WIDTH), v(b, -t)), SEAL, 2)
        for a, b in zip(outer, outer[1:]):

            def v(q, y):
                return (q[0], y, q[1])

            t = HALF_THICKNESS - EDGE_WIDTH
            self.quad((v(a, -t), v(a, t), v(b, t), v(b, -t)), SEAL, 2)

    def foot(self):
        self.lip((-0.505, 0.505), (-0.211, 0.211), (-0.032, 0.098), 0.026, (PAVING, 64, 216, 640, 124), 3)
        self.box((-0.471, 0.471), (-0.149, 0.149), (0.098, 0.131), EDGE, 3, top=BEVEL, omit=("bottom",))
        self.box((-0.436, 0.436), (-0.087, 0.087), (0.131, BOTTOM), RUBBER, 3, omit=("top", "bottom"))
        self.box((-0.448, 0.448), (-0.094, 0.094), (0.193, BOTTOM), BEVEL, 3, omit=("top",))
        for x in (-0.398, 0.398):
            for y in (-0.119, 0.119):
                self.cylinder(x, y, (0.13, 0.138), 0.021, SEAL, 4, 12)
                self.cylinder(x, y, (0.138, 0.155), 0.014, house._ALU, 4, 6)
        # Contact shadow, above the separate WS2 concrete layer only.
        self.quad(
            [(-0.96, -0.52, 0.012), (0.96, -0.52, 0.012), (0.96, 0.52, 0.012), (-0.96, 0.52, 0.012)],
            (AO, 1024, 1632, 512, 416),
            3,
        )


def emit(mesh, site, position, forward):
    p = Pylon(position, forward, site["power_slot"])
    p.wrap()
    p.crown()
    p.foot()
    return p.flush(mesh)
