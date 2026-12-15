"""ART-12 recipe: prop_ice_spire_b (prop, ice spire, 16 m, 32 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_ice_spire_b.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_ice_spire_b"
pw.begin(ID)
spire = s.lumpy("IceSpire", 6, [(0.0, 1.8), (9.6, 1.5), (16.0, 0.1)], (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), "ice_rock", seed=43, jitter=0.06)
pw.paint(spire, "team_paint_lo", faces=[0, 1])  # lower band marking (V14)
s.export(ID)
