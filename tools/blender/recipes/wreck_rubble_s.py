"""ART-12 recipe: wreck_rubble_s (wreck, scorched hull fragment, about 3 m, under 80 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/wreck_rubble_s.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "wreck_rubble_s"
pw.begin(ID)
hull = s.tilted_box("Hull", (2.2, 1.1, 0.6), (0.0, 0.0, 0.45), (0.12, 0.08, 0.5), "hull_800")
pw.paint(hull, "team_paint_lo", faces=[1])  # team-coded upper plate (V14)
s.tilted_box("Deck", (1.4, 0.8, 0.25), (0.9, -0.5, 0.2), (0.45, 0.2, -0.6), "hull_700")
s.prism("Strut", 4, 0.06, 0.06, 1.2, (-0.9, 0.5, 0.5), (0.9, 0.0, 0.3), "metal_gun")
s.lumpy("Shard", 5, [(0.0, 0.3), (0.8, 0.05)], (0.6, 0.8, 0.0), (0.2, 0.5, 0.0), "hull_800", seed=131, jitter=0.1)
s.export(ID)
