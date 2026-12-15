"""ART-12 recipe: prop_debris_b (prop, debris: three plates and one prism, 48 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_debris_b.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_debris_b"
pw.begin(ID)
plate_0 = s.tilted_box("Plate_0", (2.0, 1.0, 0.2), (0.0, 0.0, 0.3), (0.15, -0.1, 0.2), "hull_600")
plate_1 = s.tilted_box("Plate_1", (1.1, 0.7, 0.2), (1.2, -0.6, 0.2), (0.4, 0.0, 0.9), "hull_500")
plate_2 = s.tilted_box("Plate_2", (0.8, 0.8, 0.3), (-1.0, 0.7, 0.2), (-0.3, 0.2, -0.5), "hull_700")
s.prism("Pipe", 4, 0.18, 0.18, 1.6, (0.3, 1.3, 0.2), (1.3, 0.0, 0.4), "metal_gun")
pw.paint(plate_1, "team_paint_lo")
s.export(ID)
