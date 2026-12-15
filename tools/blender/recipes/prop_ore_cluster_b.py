"""ART-12 recipe: prop_ore_cluster_b (prop, ochre crystal cluster, ore_rock). Geometry from pw_shapes; team coding per 07 s4.3 (V14 needs 6-35 % team area).
Run: python tools/blender/run_headless.py tools/blender/recipes/prop_ore_cluster_b.py <abs path to godot/assets/models/props>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pw  # noqa: E402
import pw_shapes as s  # noqa: E402

ID = "prop_ore_cluster_b"
pw.begin(ID)
SHARDS = [
    (0.0, 0.0, 3.2, 0.08, 0.05),
    (1.1, 0.3, 2.2, -0.22, 0.10),
    (-0.8, 0.6, 2.6, 0.16, -0.18),
    (0.4, -0.9, 1.7, 0.25, 0.20),
]
for i, (x, y, h, rx, ry) in enumerate(SHARDS):
    shard = s.lumpy(f"Crystal_{i}", 5, [(0.0, 0.42), (h, 0.05)], (x, y, 0.0), (rx, ry, 0.0), "ore_rock", seed=71 + i, jitter=0.08)
    if i == 0:
        pw.paint(shard, "team_paint_lo", faces=[0, 1, 2, 3, 4])  # one crystal banded in team code (V14)
s.export(ID)
