"""ART-12 recipe: proj_rocket (proj, rocket: faceted body with two fins, 56 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/proj_rocket.py <abs path to godot/assets/models/projectiles>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "proj_rocket"
pw.begin(ID)
body = s.lumpy("Rocket", 6, [(0.0, 0.12), (1.2, 0.12), (1.5, 0.02)], (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), "hull_100", seed=121, jitter=0.0)
fina = s.tilted_box("FinA", (0.04, 0.5, 0.35), (0.16, 0.0, 0.22), (0.0, 0.0, 0.0), "hull_400")
finb = s.tilted_box("FinB", (0.04, 0.5, 0.35), (-0.16, 0.0, 0.22), (0.0, 0.0, 0.0), "hull_400")
pw.paint(fina, "team_paint_lo")
s.export(ID)
