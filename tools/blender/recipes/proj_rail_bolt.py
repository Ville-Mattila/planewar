"""ART-12 recipe: proj_rail_bolt (proj, rail bolt: four-sided bolt with a team glow face, 12 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/proj_rail_bolt.py <abs path to godot/assets/models/projectiles>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "proj_rail_bolt"
pw.begin(ID)
bolt = s.prism("Bolt", 4, 0.05, 0.05, 1.0, (0.0, 0.0, 0.5), (0.0, 0.0, 0.0), "metal_gun")
pw.paint(bolt, "team_glow", faces=[0])  # one lateral face glows in team code (V14)
s.export(ID)
