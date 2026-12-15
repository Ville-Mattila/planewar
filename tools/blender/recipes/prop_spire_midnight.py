"""ART-12 recipe: prop_spire_midnight (prop, Midnight Pole spire, 28 m, 44 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_spire_midnight.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_spire_midnight"
pw.begin(ID)
spire = s.lumpy("IceSpire", 6, [(0.0, 2.4), (15.0, 1.9), (27.0, 1.0), (28.0, 0.1)], (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), "ice_rock", seed=47, jitter=0.06)
pw.paint(spire, "team_paint_lo", faces=[0, 1])  # lower band marking (V14)
s.export(ID)
