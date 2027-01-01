# Models and materials for FlightGear Next

FlightGear Next dropped the `material` animation and the colors, emission and
shininess of AC3D files. This folder holds what turns the modeller's files into
models for its PBR pipeline. Needs Python 3 with numpy and Pillow, and a C
compiler for the occlusion.

## When the modeller sends a new file

Put it in place of the old one (`Models/followme.ac`, `Models/Interior/...`),
then

    python3 dev/next/build_models.py followme     # or any part of a file name, or nothing for all
    python3 dev/next/bake_ao.py                   # if the body or the seats changed shape
    python3 dev/next/make_lamp.py                 # if the headlamps changed shape

The source files stay as they are. FlightGear loads the `*-next.ac` files that
`build_models.py` writes beside them, so never edit those by hand.

| Script | What it does |
| --- | --- |
| `build_models.py` | Sorts surfaces into materials, rounds the body, wheels and seats, cuts the shut lines, draws the tyres |
| `smooth.py` | Curved subdivision. All vertices of the source stay in place |
| `bake_ao.py`, `ao_rays.c` | Ambient occlusion over the volume of the car, one for the EV and one for the limousine |
| `make_details.py` | Grain of leather, cloth, plastic and so on, and the seams of the seats |
| `make_tyre.py` | Tread and lettering of the tyres |
| `make_lamp.py` | Opening of the headlamps, for the shader that traces their inside |
| `paint_finish.py` | Writes the finish of each livery into its alpha channel |

## Materials

`build_models.py` puts each surface into a group named `pbr:<material>`.
`Models/Effects/pbr/materials.xml` ties these names to the effects beside it.
To change how a material looks, edit its `.eff` file. To move a part to another
material, change `material()` or `texture_material()` in `build_models.py`.

- Model files include `materials.xml` in their `<PropertyList>` tag. A mesh that
  is loaded on its own needs a small XML file around it, see
  `Models/Interior/rearview_mirror.xml`.
- Brightness counts in units of 683 cd/m2, luminous intensity in 683 cd.
- Give every `<light>` an `<intensity>` taken from the real lamp. Without one FlightGear
  uses 1, which is 683 cd: a floodlight.
- Displays (`screen.eff`) dim in the dark by themselves. A lit display that stays
  bright at night pulls the exposure down and turns the road black.
- Animate colors, light and pictures with `<type>pbr</type>`.

## Liveries

A livery needs no change to work. For another finish than solid gloss paint add
its name to `paint_finish.py` and run it. Alpha 255 is solid, 128 metallic, 64
matte and 16 bare plastic.
