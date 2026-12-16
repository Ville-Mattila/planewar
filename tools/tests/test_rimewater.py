"""ART-30: the `rimewater` map passes M1-M13 (and X1) at face_resolution 1024, its committed outputs are fresh, highland share
is 65 % +-5, the mid-latitude traps sit at lat -35 (8,000 / 1.8), the Midnight nodes hold 6,000 / 0.9, its resource totals
follow 02 s9.2, and its deck-cover score (tools/moonbake/cover.py) is above cradle's (07 s9.5, R0 A-187.3)."""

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
RIME = MAPS / "rimewater"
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
class Rimewater(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        gates.require_blobs(RIME)
        gates.require_blobs(CRADLE)
        cls.recipe = load_recipe(RIME / "recipe.json")
        cls.baked = bake(cls.recipe)
        cls.files = render_files(cls.baked)

    def test_every_check_passes(self) -> None:
        results = validate.validate_static(build_plan(self.recipe)) + validate.validate_baked(self.baked, self.files)
        self.assertGreaterEqual({r.code for r in results}, {f"M{i}" for i in (1, 2, 3, 5, 7, 8, 9, 10, 11, 12)})
        self.assertEqual([str(r) for r in results if not r.ok], [])

    def test_committed_outputs_are_fresh(self) -> None:
        meta = json.loads((RIME / "meta.json").read_text(encoding="utf-8"))
        for name, want in meta["outputs"].items():
            self.assertEqual(hashlib.sha256(self.files[name]).hexdigest(), want, name)
            self.assertEqual(hashlib.sha256((RIME / name).read_bytes()).hexdigest(), want, f"committed {name}")

    def test_highland_share_is_65_percent_within_5(self) -> None:
        self.assertAlmostEqual(float(validate.biome_shares(self.baked)["highland"]), 65.0, delta=5.0)

    def test_mid_traps_at_lat_minus_35_and_midnight_nodes(self) -> None:
        f = json.loads((RIME / "features.json").read_text(encoding="utf-8"))
        mids = [n for n in f["nodes"] if n["id"].startswith("mid_trap")]
        self.assertEqual(len(mids), 8)
        for n in mids:
            c = np.array(n["dir"], dtype=float)
            self.assertAlmostEqual(math.degrees(math.asin(float(c[2] / np.linalg.norm(c)))), -35.0, delta=0.05)
            self.assertEqual((n["capacity"], n["rate_per_s"]), (8000, 1.8))
        mid_night = [n for n in f["nodes"] if n["id"].startswith("midnight_")]
        self.assertEqual(len(mid_night), 4)
        for n in mid_night:
            self.assertEqual((n["capacity"], n["rate_per_s"]), (6000, 0.9))

    def test_resource_totals_follow_02_s9_2(self) -> None:
        f = json.loads((RIME / "features.json").read_text(encoding="utf-8"))
        self.assertEqual(totals(f, LAYOUTS[2]), (124000.0, 103000.0))
        self.assertEqual(totals(f, LAYOUTS[8]), (96000.0 + 64000.0, 24000.0 + 64000.0 + 24000.0))

    def test_start_refinery_is_baked_at_bearing_80_500_m(self) -> None:
        plan = build_plan(self.recipe)
        refs = [n for n in plan.nodes if n.kind == "start_refinery"]
        self.assertEqual(len(refs), 8)
        for n in refs:
            core = plan.slots[n.slot]
            self.assertAlmostEqual(float(sphere.great_circle_m(core, n.c)), 500.0, delta=1.0)
            east = np.cross(sphere.Z_AXIS, core)
            east /= np.linalg.norm(east)
            north = np.cross(core, east)
            t = n.c - core * float(n.c @ core)
            bearing = math.degrees(math.atan2(float(t @ east), float(t @ north))) % 360.0
            self.assertAlmostEqual(bearing, 80.0, delta=0.5)

    def test_deck_cover_is_above_cradle(self) -> None:
        """07 s9.5 (R0 A-187.3): a comparison between maps, not an M-check."""
        cradle = bake(load_recipe(CRADLE / "recipe.json"))
        self.assertGreater(deck_cover(self.baked), deck_cover(cradle))


if __name__ == "__main__":
    unittest.main()
