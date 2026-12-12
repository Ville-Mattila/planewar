"""ART-29: moonbake cover.py (the deck-cover score): range, the offset helper, and a flat world scoring near zero."""

from __future__ import annotations

import copy
import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
REPO = TOOLS.parent
sys.path.insert(0, str(TOOLS))

import gates  # noqa: E402

try:
    import numpy as np
    from moonbake import cover, sphere
    from moonbake.bake import bake
    from moonbake.recipe import load_recipe
except ImportError as exc:
    gates.numpy_import_failed(exc)
    np = None

TINY = REPO / "godot/content/maps/tiny_test/recipe.json"


@unittest.skipIf(np is None, gates.NUMPY_SKIP)
class Cover(unittest.TestCase):
    def test_offset_moves_the_requested_distance_along_the_bearing(self) -> None:
        p = sphere.from_lat_lon(np.array([0.0]), np.array([30.0]))
        q = cover._offset(p, 90.0, 300.0)
        self.assertAlmostEqual(float(np.linalg.norm(q[0])), 1.0, places=9)
        self.assertAlmostEqual(float(sphere.great_circle_m(p[0], q[0])), 300.0, places=3)
        self.assertGreater(float(sphere.lat_lon_deg(q[0])[1]), 30.0)   # bearing 90 is east

    def test_score_is_a_fraction_and_a_flat_world_has_no_cover(self) -> None:
        rec = load_recipe(TINY)
        self.assertTrue(0.0 <= cover.deck_cover(bake(rec)) <= 1.0)
        flat = copy.deepcopy(rec)
        flat["base_noise"]["amp_m"] = 0.0
        flat["craters"] = {"explicit": []}
        flat["rilles"] = []
        flat["regions"] = []
        self.assertLess(cover.deck_cover(bake(flat)), 0.01)


if __name__ == "__main__":
    unittest.main()
