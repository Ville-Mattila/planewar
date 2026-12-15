"""ART-12 recipe: prop_debris_c (prop, debris: four plates and one shard, 60 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_debris_c.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_debris_c"
pw.begin(ID)
plate_0 = s.tilted_box("Plate_0", (1.4, 0.8, 0.2), (0.0, 0.0, 0.2), (0.2, 0.1, 0.3), "hull_500")
plate_1 = s.tilted_box("Plate_1", (1.0, 0.6, 0.2), (1.0, 0.5, 0.25), (0.6, -0.2, 0.0), "hull_600")
plate_2 = s.tilted_box("Plate_2", (0.9, 0.5, 0.2), (-0.9, -0.4, 0.3), (-0.4, 0.3, 0.7), "hull_400")
plate_3 = s.tilted_box("Plate_3", (0.7, 0.7, 0.2), (0.2, -1.1, 0.25), (0.1, -0.6, -0.2), "hull_700")
s.lumpy("Shard_0", 4, [(0.0, 0.3), (1.2, 0.05)], (-1.4, 1.0, 0.0), (0.3, -0.2, 0.0), "metal_gun", seed=101, jitter=0.1)
pw.paint(plate_2, "team_paint_lo")
s.export(ID)
