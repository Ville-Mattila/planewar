"""ART-12 recipe: wreck_rubble_m (wreck, broken hull, wing and struts, about 6 m, under 150 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/wreck_rubble_m.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "wreck_rubble_m"
pw.begin(ID)
hull = s.tilted_box("Hull", (4.5, 2.0, 1.4), (0.0, 0.0, 0.9), (0.1, 0.12, 0.35), "hull_700")
pw.paint(hull, "team_paint_lo", faces=[1])  # team-coded upper plate (V14)
s.prism("Engine", 6, 0.55, 0.45, 1.6, (-1.7, 0.3, 0.6), (0.2, 1.2, 0.2), "hull_800")
s.tilted_box("Deck", (2.0, 1.6, 0.25), (1.6, -0.9, 0.3), (-0.3, 0.1, 0.6), "hull_600")
s.rotated_plate("Wing", [(0.0, 0.0), (2.6, 0.4), (3.2, 1.8), (1.2, 2.6), (-0.4, 1.6), (-0.6, 0.4)], 0.18,
                (0.8, -0.8, 1.1), (0.5, 0.1, 0.3), "hull_600")
s.lumpy("Strut_0", 5, [(0.0, 0.35), (1.6, 0.05)], (1.8, 1.2, 0.0), (0.2, 0.3, 0.0), "metal_gun", seed=141, jitter=0.1)
s.lumpy("Strut_1", 5, [(0.0, 0.3), (1.2, 0.05)], (-2.6, -0.8, 0.0), (-0.3, 0.2, 0.0), "metal_gun", seed=142, jitter=0.1)
s.lumpy("Strut_2", 5, [(0.0, 0.3), (1.4, 0.05)], (0.2, -1.6, 0.0), (0.4, -0.2, 0.0), "metal_gun", seed=143, jitter=0.1)
s.export(ID)
