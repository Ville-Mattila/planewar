"""ART-12 recipe: prop_debris_a (prop, debris: three plates and two shards, 60 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_debris_a.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_debris_a"
pw.begin(ID)
plate_0 = s.tilted_box("Plate_0", (1.6, 0.9, 0.2), (0.0, 0.0, 0.25), (0.1, 0.0, 0.4), "hull_600")
plate_1 = s.tilted_box("Plate_1", (1.2, 0.8, 0.25), (1.0, 0.6, 0.2), (0.5, 0.2, -0.3), "hull_700")
plate_2 = s.tilted_box("Plate_2", (1.0, 0.6, 0.2), (-0.9, -0.5, 0.15), (-0.2, 0.4, 0.8), "metal_gun")
s.lumpy("Shard_0", 4, [(0.0, 0.35), (1.4, 0.05)], (0.6, -0.9, 0.0), (0.3, 0.1, 0.0), "hull_500", seed=91, jitter=0.1)
s.lumpy("Shard_1", 4, [(0.0, 0.3), (1.0, 0.05)], (-1.6, 0.9, 0.0), (-0.2, 0.35, 0.0), "hull_400", seed=92, jitter=0.1)
pw.paint(plate_0, "team_paint_lo")
s.export(ID)
