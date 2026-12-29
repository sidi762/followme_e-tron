"""UV layout and offline DDS packing for the G318 stations. GPL-2.0-or-later."""

from pathlib import Path
import io
import struct
import subprocess
from xml.sax.saxutils import escape

import numpy as np
from PIL import Image
import power_house as h
from site_style import SITES
from export import mipmapped_dds

CARBON, SMOKE, SLATE = 59, 60, 61
for i in (CARBON, SMOKE, SLATE):
    h.SIZES[i] = (4096, 2048)
HERE = Path(__file__).resolve().parent
FINISH, SHADOW, BOUNCE, FACADE, FITTINGS = range(34, 39)
PAVING, LETTERING, DISPLAY, PORCELAIN, GLASS = range(39, 44)
WHITE, BLUE = 44, 45
h.SIZES[WHITE] = h.SIZES[h.SHELL]
h.SIZES[BLUE] = (1024, 1024)
PAINT = WHITE, *h._WHITE[1:]
BANK, GRAPHITE, LINER, MECHANICS, DIFFUSER, RED, JACKET = range(46, 53)
h.SIZES[BANK] = (2048, 1024)
h.SIZES[MECHANICS] = h.SIZES[RED] = h.SIZES[h.SHELL]
h.SIZES[DIFFUSER] = h.SIZES[h.LIGHT]
for mat in (GRAPHITE, LINER, JACKET, FINISH, BOUNCE, FACADE, PORCELAIN, GLASS):
    h.SIZES[mat] = (4096, 2048)
h.SIZES[FITTINGS] = h.SIZES[h.SHELL]
h.SIZES[DISPLAY] = h.SIZES[LETTERING] = (2048, 2048)
h.SIZES[PAVING] = (1024, 1024)

# One continuous reflection across all three cladding panels. Avoid
# sampling the photographed seams twice at the actual geometry gaps.
CLADDING = [(FINISH, x, 0, w, 1152) for x, w in [(0, 682), (682, 682), (1364, 684)]]
ALLOY = CLADDING[1]
SATIN = [(FINISH, x, 1152, w, 896) for x, w in [(0, 682), (682, 682), (1364, 684)]]
ROCK = BANK, 0, 0, 2048, 1024
CASING = GRAPHITE, 3584, 1280, 512, 768
HOUSING = JACKET, 3584, 1280, 512, 768
WHITE_INK, ROLLER = 53, 54
h.SIZES[ROLLER] = (4096, 2048)
BANDS = [(ROLLER, 3584, 1148 + 22 * k, 512, 22) for k in range(6)]
h.SIZES[WHITE_INK] = h.SIZES[LETTERING]
VERMILION = RED, *h._RED[1:]
TRACK = FINISH, 2048, 0, 768, 1152
RAMP = FINISH, 2048, 224, 768, 690
WALL = FINISH, 2816, 0, 768, 1152
BLACK = GLASS, 2048, 1152, 768, 448
INTAKE = FINISH, 2816, 1152, 768, 448
DECK = FINISH, 2048, 1600, 768, 448
STRIPE = FINISH, 2816, 1600, 768, 448
SILL = FINISH, 3584, 0, 512, 128
EDGE = FINISH, 3584, 128, 512, 128
RUBBER = FINISH, 3584, 256, 512, 128
DRAIN = FINISH, 3584, 384, 512, 128
CEILING = FINISH, 3584, 512, 512, 636
SLAB = FINISH, 3584, 1280, 512, 768

# Design-space coordinates in labels.svg, using the same 6.5 px inset
# as the cladding atlas. Masked ink is projected onto the existing skins.
FACADE_LETTERS = WHITE_INK, 0, 1296, 640, 612
DUAL = WHITE_INK, 0, 1912, 240, 136
TRAVEL = WHITE_INK, 260, 1920, 236, 128
SAFETY = LETTERING, 640, 1296, 640, 424
EXIT = LETTERING, 640, 1720, 376, 160
TAG = LETTERING, 640, 1880, 376, 168
DANGER = LETTERING, 1016, 1720, 264, 328
CAR_PLATE = LETTERING, 1280, 1296, 768, 368
CLEARANCE = LETTERING, 1280, 1664, 768, 160
RATING = LETTERING, 1280, 1824, 768, 224


def nameplate(slot):
    return DISPLAY, 1024 * (slot % 2), 144 * (slot // 2), 1024, 144


def vector_sheet(svg, width, height):
    # Text and symbols stay as editable vectors until the final texture build.
    from PyQt5.QtCore import Qt
    from PyQt5.QtGui import QGuiApplication, QImage, QPainter
    from PyQt5.QtSvg import QSvgRenderer

    app = QGuiApplication.instance() or QGuiApplication(["station-labels", "-platform", "offscreen"])
    renderer = QSvgRenderer(svg.encode("utf-8"))
    if not renderer.isValid():
        raise ValueError("Invalid station vector sheet")
    sheet = QImage(width, height, QImage.Format_ARGB32_Premultiplied)
    sheet.fill(Qt.transparent)
    painter = QPainter(sheet)
    painter.setRenderHint(QPainter.Antialiasing)
    painter.setRenderHint(QPainter.TextAntialiasing)
    renderer.render(painter)
    painter.end()
    result = sheet.convertToFormat(QImage.Format_RGBA8888)
    return result.constBits().asstring(result.sizeInBytes())


def alpha_dds(tex):
    """BC3 with the complete mip pyramid and its DirectDraw header."""
    blocks = []
    while True:
        blob = io.BytesIO()
        tex.save(blob, format="DDS", pixel_format="DXT5")
        raw = blob.getvalue()
        if not blocks:
            head = bytearray(raw[:128])
        blocks.append(raw[128:])
        if tex.size == (1, 1):
            break
        tex = tex.resize(tuple(max(v // 2, 1) for v in tex.size), Image.Resampling.BOX)
    struct.pack_into("<I", head, 8, struct.unpack_from("<I", head, 8)[0] | 0x20000)
    struct.pack_into("<I", head, 20, len(blocks[0]))
    struct.pack_into("<I", head, 28, len(blocks))
    struct.pack_into("<I", head, 108, 0x401008)
    return bytes(head) + b"".join(blocks)


def labels(sites):
    from PyQt5.QtGui import QFont, QFontMetricsF, QGuiApplication

    app = QGuiApplication.instance() or QGuiApplication(["station-type", "-platform", "offscreen"])
    screens = []
    if len({site["power_slot"] for site in sites}) != len(sites):
        raise ValueError("Two stations share a sign slot")
    for site in sites:
        _, x, y, _, _ = nameplate(site["power_slot"])
        if not 0 <= site["power_slot"] < 17:
            raise ValueError("No vacant station name slots")
        name = site["title"].removesuffix("蔚来换电站")
        f = QFont("Heiti SC")
        f.setPixelSize(65)
        length = QFontMetricsF(f).horizontalAdvance(name)
        size = min(65, int(65 * 926 / max(1, length)))
        screen = SITES[site["key"]].display
        if site["key"] == "xinduqiao":
            screens.append(f"""<g transform="translate({x} {y})">
            <rect width="1024" height="144" fill="url(#dawn)"/>
            <g transform="translate(43 72) scale(1 1.57)" font-family="Heiti SC" fill="#f0f7ff">
              <text x="0" y="13" font-size="36px">蔚来换电站 | {escape(name.replace(" ", ""))}上线</text>
              <text x="901" y="-2" font-size="20px" text-anchor="middle">蔚来加电</text>
              <text x="901" y="19" font-size="15px" text-anchor="middle">2024.11.20</text>
            </g></g>""")
            continue
        if screen in ("dusk", "recess"):
            # Match the wide, narrow displays. Do not copy inauguration dates.
            color = "#75818c" if screen == "recess" else "#e8f9ff"
            caption = "蔚来换电站  |  " + name
            w = QFontMetricsF(f).horizontalAdvance(caption)
            size = min(43, int(66 * 937 / w))
            screens.append(f"""<g transform="translate({x} {y})">
            <rect width="1024" height="144" fill="url(#{screen})"/>
            <g transform="translate(512 72) scale(1 1.62)">
            <text x="0" y="{size*.35}" font-family="Heiti SC" font-size="{size}px" fill="{color}" text-anchor="middle">{escape(caption)}</text>
            </g></g>""")
            continue
        screens.append(f"""<g transform="translate({x} {y})">
        <rect width="1024" height="144" fill="url(#{screen})"/>
        <path d="M12 10H1012M12 134H1012" stroke="#849195" stroke-opacity=".4" stroke-width="2"/>
        <text stroke="#e6eff6" stroke-width="1.25" x="512" y="{72+size*.35}" text-anchor="middle" font-family="Heiti SC" font-size="{size}px" fill="#f4ffff">{escape(name)}</text>
        </g>""")
    svg = (HERE / "labels.svg").read_text().replace("<!-- NAMEPLATES -->", "".join(screens))
    return alpha_dds(Image.frombytes("RGBA", (2048, 2048), vector_sheet(svg, 2048, 2048)))


def pack_maps(inputs, graph, size, *, stdin=None):
    # FFmpeg packs the source material islands at their authored positions.
    # The same BC1 encoder as the road scenery writes all 13 mip levels.
    cmd = ["ffmpeg", "-loglevel", "error", "-filter_complex_threads", "1"]
    for name in inputs:
        cmd += ["-noautorotate", "-i", str(HERE / "materials" / (name + ".jpg"))]
    if stdin is not None:
        cmd += ["-noautorotate", "-f", "rawvideo", "-s", "512x2048", "-pix_fmt", "rgba", "-i", "pipe:0"]
    cmd += ["-filter_complex", graph, "-frames:v", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"]
    raw = subprocess.run(cmd, input=stdin, check=True, stdout=subprocess.PIPE).stdout
    if len(raw) != 3 * size[0] * size[1]:
        raise ValueError(f"Unexpected atlas extent {len(raw)} {size}")
    return mipmapped_dds(Image.frombytes("RGB", size, raw))


def material():
    trim = vector_sheet((HERE / "trim.svg").read_text(), 512, 2048)
    return pack_maps(
        ["pearl", "cladding", "track", "liner", "trim"],
        """
        [0:v]scale=2048:1152:flags=lanczos,format=rgb24[a];
        [1:v]scale=2048:896:flags=lanczos,format=rgb24[b];
        [2:v]scale=768:1152:flags=lanczos,format=rgb24[c];
        [3:v]scale=768:1152:flags=lanczos,format=rgb24[d];
        [4:v]scale=1536:896:flags=lanczos,format=rgb24[e];
        [5:v]format=rgb24[f];
        [a][b]vstack[outer];[c][d]hstack[inner];[inner][e]vstack[right];[outer][right][f]hstack=inputs=3
    """,
        (4096, 2048),
        stdin=trim,
    )


def rock():
    return pack_maps(["bank"], "[0:v]scale=2048:1024:flags=lanczos,format=rgb24", (2048, 1024))


def apron():
    return pack_maps(["apron"], "[0:v]scale=1024:1024:flags=lanczos,format=rgb24", (1024, 1024))


BOUNDS = (-8.375, 5.375, -5.25, 4.875)


def shade_field(highland):

    lo, hi, front, back = BOUNDS
    y, x = np.mgrid[back:front:512j, lo:hi:1024j]
    ao = np.zeros_like(x)

    def occlude(a, b, c, d, near, far, size):
        dx = np.maximum(np.maximum(a - x, x - b), 0)
        dy = np.maximum(np.maximum(c - y, y - d), 0)
        dist = np.hypot(dx, dy)
        shade = near * np.exp(-dist / 0.059) + far * np.exp(-dist / size)
        ao[:] = 1 - (1 - ao) * (1 - shade)

    occlude(-7.54, -2.09, -3.238 if highland else -2.94, 3.035, 0.58, 0.34, 0.42)
    occlude(2.08, 2.50, -3.0, 3.052, 0.55, 0.33, 0.43)
    occlude(2.605, 3.983, -2.775, 2.54, 0.54, 0.31, 0.38)
    occlude(-1.9, 1.9, -2.46, 2.34, 0, 0.3, 0.59)
    for s in (-1, 1):
        occlude(*sorted((s * 1.91, s * 2.1)), -3.455, 2.88, 0.39, 0.22, 0.1)
        occlude(*sorted((s * 0.456, s * 1.33)), 2.777, 2.97, 0.47, 0.24, 0.094)
        for cy in (-1.26, 1.23):
            occlude(*sorted((s * 0.341, s * 1.12)), cy - 0.36, cy + 0.36, 0.13, 0.32, 0.145)
    occlude(-0.31, 0.31, -1.54, 1.54, 0.08, 0.34, 0.36)
    if highland:
        occlude(2.565, 3.023, -3.103, -2.53, 0.52, 0.29, 0.23)
        # Contact under the plinth and the retaining wall. No bollards here.
        occlude(-8.29, 5.1, 4.402, 4.84, 0.45, 0.29, 0.29)
        occlude(-7.565, -2.152, -3.18, 2.998, 0.04, 0.23, 0.73)
    else:
        for px in (2.796, 3.822):
            occlude(px - 0.067, px + 0.067, -3.16, -3.02, 0.66, 0.29, 0.125)
        for px in (-6.978, -5.401):
            occlude(px - 0.266, px + 0.266, -4.058, -3.907, 0.48, 0.28, 0.085)
    ao *= np.clip(np.minimum.reduce([x - lo, hi - x, y - front, back - y]) / 0.36, 0, 1)
    return ao


def shadows():
    ao = np.vstack([shade_field(False), shade_field(True)])
    tex = Image.fromarray(np.uint8(np.dstack([np.zeros_like(ao)] * 3 + [ao * 255])))
    return alpha_dds(tex)
