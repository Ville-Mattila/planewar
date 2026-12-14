"""ART-12 recipe: prop_plateau_marker (prop, Solar Plateau corner marker, 32 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_plateau_marker.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_plateau_marker"
pw.begin(ID)
post = s.prism("Post", 6, 0.25, 0.25, 1.2, (0.0, 0.0, 0.6), (0.0, 0.0, 0.0), "hull_200")
cap = s.tilted_box("Cap", (0.8, 0.8, 0.2), (0.0, 0.0, 1.3), (0.0, 0.0, 0.0), "hull_100")
pw.paint(cap, "team_paint_lo", faces=[1])  # top face in team code (V14)
s.export(ID)
