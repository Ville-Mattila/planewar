"""ART-29: the `anvil` map passes M1-M13 (and X1) at face_resolution 1024, its committed outputs are fresh, its resource
totals equal the cradle ones (02 s9.3), the Start Refinery is baked at bearing 70 / 480 m, and its deck-cover score
(tools/moonbake/cover.py) is at least 1.10 x cradle's (R0 A-187.3)."""

from __future__ import annotations

import hashlib
import json
import math
import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
REPO = TOOLS.parent
sys.path.insert(0, str(TOOLS))

import gates  # noqa: E402

try:
    import numpy as np
    from moonbake import sphere, validate
    from moonbake.bake import bake, render_files
    from moonbake.cover import deck_cover
    from moonbake.recipe import build_plan, load_recipe
except ImportError as exc:
    gates.numpy_import_failed(exc)
    np = None

MAPS = REPO / "godot/content/maps"
ANVIL = MAPS / "anvil"
CRADLE = MAPS / "cradle"
LAYOUTS = {2: {0, 2}, 4: {0, 2, 4, 6}, 8: set(range(8))}


def totals(features: dict, used: set) -> tuple:
    ore = ice = 0.0
    for n in features["nodes"]:
        if n["kind"] not in ("ore_field", "cold_trap"):
            continue
        cap = n["capacity"] * (0.5 if n["slot"] >= 0 and n["slot"] not in used else 1.0)
        if n["kind"] == "ore_field":
            ore += cap
        else:
            ice += cap
    return ore, ice


@unittest.skipIf(np is None, gates.NUMPY_SKIP)
class Anvil(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        gates.require_blobs(ANVIL)
        gates.require_blobs(CRADLE)
        cls.recipe = load_recipe(ANVIL / "recipe.json")
        cls.baked = bake(cls.recipe)
        cls.files = render_files(cls.baked)

    def test_every_check_passes(self) -> None:
        results = validate.validate_static(build_plan(self.recipe)) + validate.validate_baked(self.baked, self.files)
        self.assertGreaterEqual({r.code for r in results}, {f"M{i}" for i in (1, 2, 3, 5, 7, 8, 9, 10, 11, 12)})
        self.assertEqual([str(r) for r in results if not r.ok], [])

    def test_committed_outputs_are_fresh(self) -> None:
        meta = json.loads((ANVIL / "meta.json").read_text(encoding="utf-8"))
        for name, want in meta["outputs"].items():
            self.assertEqual(hashlib.sha256(self.files[name]).hexdigest(), want, name)
            self.assertEqual(hashlib.sha256((ANVIL / name).read_bytes()).hexdigest(), want, f"committed {name}")

    def test_resource_totals_equal_cradle(self) -> None:
        a = json.loads((ANVIL / "features.json").read_text(encoding="utf-8"))
        c = json.loads((CRADLE / "features.json").read_text(encoding="utf-8"))
        for players, used in LAYOUTS.items():
            self.assertEqual(totals(a, used), totals(c, used), f"{players} players")
        self.assertEqual(totals(a, LAYOUTS[2]), (140000.0, 78000.0))

    def test_start_refinery_is_baked_at_bearing_70_480_m(self) -> None:
        plan = build_plan(self.recipe)
        refs = [n for n in plan.nodes if n.kind == "start_refinery"]
        self.assertEqual(len(refs), 8)
        for n in refs:
            core = plan.slots[n.slot]
            self.assertAlmostEqual(float(sphere.great_circle_m(core, n.c)), 480.0, delta=1.0)
            east = np.cross(sphere.Z_AXIS, core)
            east /= np.linalg.norm(east)
            north = np.cross(core, east)
            t = n.c - core * float(n.c @ core)
            bearing = math.degrees(math.atan2(float(t @ east), float(t @ north))) % 360.0
            self.assertAlmostEqual(bearing, 70.0, delta=0.5)

    def test_rille_runs_six_to_ten_km(self) -> None:
        plan = build_plan(self.recipe)
        pts = plan.rilles[0]["pts"]
        length = sum(float(sphere.angle_between(a, b)) for a, b in zip(pts[:-1], pts[1:])) * sphere.PLANET_RADIUS
        self.assertTrue(6000.0 <= length <= 10000.0, length)

    def test_deck_cover_is_at_least_1_10_times_cradle(self) -> None:
        """07 s9.5 (R0 A-187.3): a comparison between maps, not an M-check."""
        cradle = bake(load_recipe(CRADLE / "recipe.json"))
        self.assertGreaterEqual(deck_cover(self.baked), 1.10 * deck_cover(cradle))


if __name__ == "__main__":
    unittest.main()
