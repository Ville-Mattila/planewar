"""ART-12 recipe: wreck_rubble_l (wreck, crashed hull section with wings and engine, about 10 m, under 300 tris). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/wreck_rubble_l.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "wreck_rubble_l"
pw.begin(ID)
fuselage = s.tilted_box("Fuselage", (6.0, 2.4, 2.0), (0.0, 0.0, 1.0), (0.08, 0.05, 0.2), "hull_700")
pw.paint(fuselage, "team_paint_lo", faces=[1])  # team-coded upper plate (V14)
s.tilted_box("Bow", (3.0, 2.0, 1.5), (3.8, -0.6, 0.6), (0.3, -0.1, -0.4), "hull_800")
s.prism("Engine", 8, 0.8, 0.7, 2.4, (-3.6, 0.2, 0.8), (0.0, 1.4, 0.3), "hull_800")
s.rotated_plate("WingA", [(0.0, 0.0), (3.0, 0.3), (4.2, 1.8), (3.4, 3.0), (1.0, 2.6), (-0.5, 1.4), (-0.8, 0.2)], 0.2,
                (-0.5, 1.6, 0.5), (0.6, 0.2, 0.4), "hull_600")
s.rotated_plate("WingB", [(0.0, 0.0), (2.6, -0.2), (3.0, -1.6), (1.0, -2.2), (-0.6, -1.4)], 0.2,
                (0.2, -1.5, 0.3), (-0.5, -0.1, -0.3), "hull_600")
s.lumpy("Strut_0", 5, [(0.0, 0.4), (2.0, 0.05)], (2.0, 1.4, 0.0), (0.2, 0.3, 0.0), "metal_gun", seed=151, jitter=0.1)
s.lumpy("Strut_1", 5, [(0.0, 0.35), (1.6, 0.05)], (-2.0, -1.4, 0.0), (-0.3, 0.2, 0.0), "metal_gun", seed=152, jitter=0.1)
s.lumpy("Strut_2", 5, [(0.0, 0.3), (1.4, 0.05)], (5.4, 1.2, 0.0), (0.4, -0.2, 0.0), "metal_gun", seed=153, jitter=0.1)
s.lumpy("Strut_3", 5, [(0.0, 0.3), (1.2, 0.05)], (-0.5, 2.4, 0.0), (0.1, 0.5, 0.0), "metal_gun", seed=154, jitter=0.1)
s.lumpy("Strut_4", 5, [(0.0, 0.35), (1.8, 0.05)], (-4.8, 1.8, 0.0), (-0.2, 0.4, 0.0), "metal_gun", seed=155, jitter=0.1)
s.export(ID)
