"""Build and validate Follow Me EV models with the G318 design tools.
Run after sourcing the G318 environment for the R2 station network.
SPDX-License-Identifier: GPL-2.0-or-later
"""

from pathlib import Path
import argparse
import json
import csv
import gzip
import re
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import numpy as np
from scipy.spatial import cKDTree

import power_pack as pack
import power_house as house
import pylon
from finishes import material, shadows, labels, apron, rock, PAVING, WHITE, BLUE, PAINT
from station import model

DEST = Path(__file__).resolve().parents[3] / pack.REL
NAME = "pss-surface.dds"
SHADOW = "pss-contact.dds"
TYPE = "pss-labels.dds"
YARD = "pss-apron.dds"
BANK = "pss-bank.dds"
PYLON = "pss-pylon.dds"
# Indexed by the same ids as finishes.py and lighting.hxx. Repeated atlas
# references carry different diffuse and emissive responses.
SHELL, LIGHT = pack.TEXTURES
TABLE = pack.MATERIALS + [
    (Path(fn).stem, (1.0, 1.0, 1.0), 0)
    for fn in (
        NAME,
        SHADOW,
        NAME,
        NAME,
        SHELL,  # 34–38
        YARD,
        TYPE,
        TYPE,
        NAME,
        NAME,  # 39–43
        SHELL,
        YARD,
        BANK,
        NAME,
        NAME,  # 44–48
        SHELL,
        LIGHT,
        SHELL,
        NAME,
        TYPE,
        NAME,  # 49–54
        PYLON,
        PYLON,
        PYLON,
        PYLON,  # 55–58
        NAME,
        NAME,
        NAME,  # 59–61
    )
]
GENERATED = [NAME, SHADOW, TYPE, YARD, BANK, PYLON]
TEXTURES = pack.TEXTURES + GENERATED


def geometry(site):
    """Use the original projection and the WS2 road writer's AC axis order."""
    mesh = pack.Mesh()
    c, f, left = pack.coords(site)
    model(mesh, site)
    pylon.emit(mesh, site, c + np.r_[left * pack.SIGN_LEFT + f * pack.SIGN_Y, 0], f)
    # Reuse the exact road-design line geometry, including the starting box.
    # Keep concrete grain continuous through the white and blue paint.
    paint = pack.Mesh()
    pack.paint(paint, site)
    for (lod, mat), blocks in paint.chunks.items():
        for block in blocks:
            for i in range(0, len(block), 2):
                quad = block[i : i + 2].copy()
                blue = mat == house.LIGHT and np.allclose(quad[0, 0, 3:], house._uv(house._CYAN, 0)[0])
                rel = quad[:, :, :2] - c[:2]
                if site["key"] == "xinduqiao" and (rel @ f).mean() > -7:
                    blue = False
                quad[:, :, 3] = (8.385 - rel @ left) * 3 / 21.77
                quad[:, :, 4] = (6.78 - rel @ f) * 3 / 23.26
                if not blue:
                    quad[:, :, 3:] = np.array(house._uv(PAINT, 0))[[0, 1, 2, 0, 2, 3]].reshape(2, 3, 2)
                mesh.add(BLUE if blue else WHITE, lod, quad)
    origin = pack.world(c[None])
    axis = pack.frame(*pack.ll(c[:2]))
    for (lod, mat), blocks in sorted(mesh.chunks.items()):
        v = np.concatenate(blocks).reshape(-1, 5)
        enu = (pack.world(v[:, :3]) - origin) @ axis.T
        data = np.c_[-enu[:, 1], enu[:, 2], -enu[:, 0], v[:, 3:]].astype("<f4")
        pack.check(
            np.isfinite(data).all()
            and data[:, 3:].min() >= 0
            and data[:, 3:].max() <= (3.001 if mat in (PAVING, BLUE) else 1),
            "bad vertex or UV",
        )
        a, b, d = data[:, :3].reshape(-1, 3, 3).transpose(1, 0, 2)
        pack.check(np.linalg.norm(np.cross(b - a, d - a), axis=1).min() > 1.0e-10, "degenerate faces")
        yield lod, mat, data


def make_writer(tmp):
    # Use the G318 build's indexed mesh code and its exact OSG ABI.
    source = (pack.NATIVE / "detail_pack.cpp").read_text()
    hook = "states.push_back(st);"
    pack.check(source.count(hook) == 1, "G318 material writer changed")
    cpp = tmp / "pack.cpp"
    cpp.write_text(
        '#include "lighting.hxx"\n' + source.replace(hook, "stationLighting(i,*mt,*st);" + hook)
    )
    return compile_tool(cpp, tmp / "station_pack")


def compile_tool(cpp, tool):
    import os

    osg = Path(os.environ.get("OSG_PREFIX", pack.NATIVE.parents[4] / "openscenegraph" / "osg-dist"))
    subprocess.run(
        [
            "c++",
            "-O2",
            "-std=c++17",
            "-DGL_SILENCE_DEPRECATION",
            "-I",
            str(Path(__file__).parent),
            "-I",
            str(osg / "include"),
            str(cpp),
            "-L",
            str(osg / "lib"),
            "-Wl,-rpath," + str(osg / "lib"),
            "-losgDB",
            "-losgUtil",
            "-losg",
            "-lOpenThreads",
            "-o",
            str(tool),
        ],
        check=True,
    )
    return tool


def encode(folder, sites):
    (folder / NAME).write_bytes(material())
    (folder / SHADOW).write_bytes(shadows())
    (folder / TYPE).write_bytes(labels(sites))
    (folder / YARD).write_bytes(apron())
    (folder / BANK).write_bytes(rock())
    (folder / PYLON).write_bytes(pylon.texture(sites))
    # Keep the existing sign and service atlases bit for bit.
    for name in pack.TEXTURES:
        shutil.copyfile(DEST / name, folder / name)
    with subprocess.Popen([str(make_writer(folder))], stdin=subprocess.PIPE) as writer:
        send = writer.stdin.write
        send(struct.pack("<I", len(TABLE)))
        for tex, rgb, mask in TABLE:
            path = (tex + ".dds" if tex else "").encode()
            send(struct.pack("<I", len(path)) + path + struct.pack("<3fI", *rgb, mask))
        for site in sites:
            path = str(folder / ("pss-" + site["key"] + ".osgb")).encode()
            batches = list(geometry(site))
            send(struct.pack("<I", len(path)) + path + struct.pack("<I", len(batches)))
            for lod, mat, data in batches:
                send(struct.pack("<III", lod, mat, len(data)) + data.tobytes())
        writer.stdin.close()
        pack.check(writer.wait() == 0, "OSGB writer failed")


def verify_signs(folder, sites, tmp):
    # A name changes in exactly one place on each atlas. Check both the
    # raster payloads and the UVs read from the final, indexed triangles.
    guide = Path(__file__).resolve().parents[1] / "Guide"
    with (guide / "站点清单.csv").open(encoding="utf-8-sig") as f:
        inventory = {row["代号"]: row["名称"] for row in csv.DictReader(f)}
    starts = {row["key"]: row["title"] for row in json.loads((guide / "starts.json").read_text())}
    pack.check(
        inventory == starts == {s["key"]: s["title"] for s in sites}, "Station text differs from guide"
    )
    pack.check(len(set(inventory.values())) == len(sites), "Repeated station name")
    pack.check((folder / TYPE).read_bytes() == labels(sites), "Header sign text changed")
    pack.check((folder / PYLON).read_bytes() == pylon.texture(sites), "Pylon sign text changed")
    tool = compile_tool(Path(__file__).with_name("check_signs.cpp"), tmp / "check_signs")
    for site in sites:
        fn = folder / ("pss-" + site["key"] + ".osgb")
        line = f'{site["power_slot"]} "{fn}"\n'
        check = subprocess.run([str(tool)], input=line, text=True)
        pack.check(check.returncode == 0, "Check signs at " + site["title"])


def validate(folder, sites):
    nodes = ET.parse(DEST / "catalogue.xml").findall("models")
    pack.check([n.findtext("key") for n in nodes] == [s["key"] for s in sites], "wrong station network")
    files = [Path(n.findtext("path")).name for n in nodes]
    pack.check(set(files) == {f.name for f in folder.glob("pss-*.osgb")}, "catalogue mismatch")
    for name in TEXTURES:
        buf = (folder / name).read_bytes()
        fmt = b"DXT5" if name in (SHADOW, TYPE, PYLON) else b"DXT1"
        levels = 13 if name == NAME else (11 if name in (SHADOW, YARD) else 12)
        pack.check(
            buf[:4] == b"DDS " and buf[84:88] == fmt and int.from_bytes(buf[28:32], "little") == levels,
            name,
        )
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        verify_signs(folder, sites, tmp)
        pack.unpack(folder, files, tmp)
        for site, node, fn in zip(sites, nodes, files):
            pack.check(abs(float(node.findtext("alt")) - site["center"][2]) < 0.001, fn + " wrong datum")
            pack.check(
                node.findtext("name") == site["title"]
                and int(node.findtext("generation")) == (site.get("gen") or 0),
                fn + " name/generation",
            )
            buf = (folder / fn).read_bytes()
            body = gzip.decompress(buf[buf.index(b"zlib\x1f\x8b") + 4 :])
            refs = {s.decode() for s in re.findall(rb"[!-~]+?\.dds", body)}
            expected_refs = set(TEXTURES) if site["key"] == "xinduqiao" else set(TEXTURES) - {BANK}
            pack.check(refs == expected_refs, fn + " bad texture references")
            pack.check((tmp / (fn + "--contacts")).stat().st_size == 0, fn + " contact mesh")
            raw = np.fromfile(tmp / (fn + "--all-triangles"), "<f4").reshape(-1, 3, 4)
            # Compare oriented triangles including their actual OSGB material IDs.
            expected = np.vstack([np.c_[v[:, :3], np.full(len(v), mat)] for _, mat, v in geometry(site)])
            pack.check(
                raw.size == expected.size
                and cKDTree(expected.reshape(-1, 12)).query(raw.reshape(-1, 12))[0].max() < 1e-5,
                fn + " geometry drift",
            )
            pts = raw[:, :, :3].reshape(-1, 3).astype(float)
            c, f, left = pack.coords(site)
            lon, lat, z = [float(node.findtext(k)) for k in ("lon", "lat", "alt")]
            surface, up = pack.surface(np.array([[lon, lat]]))
            world = surface + z * up + np.c_[-pts[:, 2], -pts[:, 0], pts[:, 1]] @ pack.frame(lon, lat)
            xy, alt = pack.geod(world)
            q = np.c_[pack.xy(xy), alt] - c
            local = np.c_[q[:, :2] @ left, q[:, :2] @ f, q[:, 2]].reshape(-1, 3, 3)
            pack.check(
                (local[:, :, :2] >= [-13.4, -16.5]).all() and (local[:, :, :2] <= [8.4, 6.8]).all(),
                fn + " outside apron",
            )
            # The sheet-metal roof bands establish the envelope, excluding
            # cameras, PV, gutters and the separate condenser plinth.
            vertices = local.reshape(-1, 3)
            rim = vertices[np.isclose(vertices[:, 2], 3.176, atol=0.0002)]
            pack.check(
                len(rim) > 0 and np.allclose(np.ptp(rim[:, :2], axis=0), [10.12, 6.12], atol=0.0005),
                fn + " roof dimensions",
            )
            pack.check(np.any(abs(vertices[:, 2] - 3.20) < 0.0002), fn + " cap height")
            # Main vehicle is 1.91 m tall including the rooftop sign. Test
            # 2.30 m clearance over the entire 3.6 m corridor to the stops.
            corners = np.array([[-1.80, -16, 0], [1.80, -16, 0], [1.80, 2.60, 0], [-1.80, 2.60, 0]])
            for floor in corners[[[0, 1, 2], [0, 2, 3]]]:
                hits = pack.intersects(local, np.broadcast_to(floor, local.shape), lt=0.06, ht=2.30)
                pack.check(len(hits) == 0, fn + " vehicle clearance")
            print(fn, site["title"], len(raw), "triangles, signs OK, no contacts or obstructions")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", action="store_true", help="inspect existing OSGBs without writing")
    args = parser.parse_args()
    stations = pack.read_inputs()
    if args.verify:
        validate(DEST, stations)
    else:
        with tempfile.TemporaryDirectory(prefix="swap-bay-") as temp:
            path = Path(temp)
            encode(path, stations)
            validate(path, stations)
            for asset in [*(path / k for k in GENERATED), *path.glob("pss-*.osgb")]:
                staged = DEST / (asset.name + ".writing")
                shutil.copyfile(asset, staged)
                staged.replace(DEST / asset.name)
