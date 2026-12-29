"""Site-specific finishes inferred from station photographs. GPL-2.0-or-later."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Finish:
    skin: str
    display: str
    plant: str
    twin: bool = False
    chevrons: bool = False


# Keep generation and service timing independent of the visible enclosure.
SITES = {
    "mengding": Finish("warm", "screen", "side"),
    "panda": Finish("silver", "screen", "side"),
    "tianquanbus": Finish("slate", "recess", "rear"),
    "tianquan": Finish("warm", "screen", "side", False, True),
    "xinduqiao": Finish("silver", "dawn", "covered", False, True),
    "litang": Finish("smoke", "dusk", "rear", True, True),
    "batang": Finish("silver", "screen", "covered"),
    "rumei": Finish("smoke", "dusk", "rear", True, True),
    "zuogong": Finish("smoke", "screen", "covered", True),
    "basu": Finish("carbon", "recess", "rear", True, True),
    "bomi": Finish("carbon", "dusk", "rear", False, True),
    "nyingchi": Finish("silver", "recess", "rear"),
    "bangjietang": Finish("slate", "dusk", "rear", True, True),
    "jiaoyucheng": Finish("slate", "dusk", "covered"),
    "cijuelin": Finish("warm", "screen", "side"),
    "sangzhuzi": Finish("smoke", "dusk", "rear", True, True),
    "dingri": Finish("carbon", "dusk", "covered", False, True),
}
