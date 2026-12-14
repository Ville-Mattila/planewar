"""ART-12 recipe: prop_boulder_c (prop, boulder, 4.0 m radius, 38 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_boulder_c.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_boulder_c"
pw.begin(ID)
R = 4.0
rock = s.lumpy("Boulder", 7, [(0.0, 0.92 * R), (0.6 * R, R), (1.0 * R, 0.55 * R)], (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), "hull_400", seed=37)
pw.paint(rock, "team_paint_lo", faces=[7, 8])  # side quads of the upper band: team marking (V14)
s.export(ID)
