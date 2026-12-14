"""ART-12 recipe: proj_bomb (proj, bomb: faceted body with tail band, 44 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/proj_bomb.py <abs path to godot/assets/models/projectiles>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "proj_bomb"
pw.begin(ID)
body = s.lumpy("Bomb", 6, [(0.0, 0.2), (0.4, 0.25), (0.9, 0.22), (1.3, 0.06)], (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), "hull_200", seed=111, jitter=0.04)
pw.paint(body, "team_paint_lo", faces=[0, 1, 2, 3, 4, 5])  # tail band in team code (V14)
s.export(ID)
