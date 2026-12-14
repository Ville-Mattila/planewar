"""Shared geometry for the ART-12 wreck, projectile and prop recipes (docs/07 s4.4-4.5, s5.1).

Pure helpers on top of `pw` (tools/blender/lib): lumpy faceted solids, tilted boxes and prisms, rotated plates.
Everything is built in place in Blender space (Z up) and goes through `pw._make`, so the usual `pw.finalize()`
rules (one PW_Atlas material, flat shading, swatch UVs) apply. Seeded jitter keeps the output reproducible.
"""

from __future__ import annotations

import math
import random

import pw

Vec = tuple[float, float, float]


def rotate(p: Vec, rot: Vec) -> Vec:
    """Euler rotation (radians), applied X then Y then Z."""
    x, y, z = p
    rx, ry, rz = rot
    y, z = y * math.cos(rx) - z * math.sin(rx), y * math.sin(rx) + z * math.cos(rx)
    x, z = x * math.cos(ry) + z * math.sin(ry), -x * math.sin(ry) + z * math.cos(ry)
    x, y = x * math.cos(rz) - y * math.sin(rz), x * math.sin(rz) + y * math.cos(rz)
    return (x, y, z)


def place(verts: list, faces: list, loc: Vec, rot: Vec) -> tuple[list, list]:
    """Rotate then translate a vertex list; face winding is kept."""
    out = []
    for p in verts:
        q = rotate(p, rot)
        out.append((q[0] + loc[0], q[1] + loc[1], q[2] + loc[2]))
    return out, faces


def mesh(name: str, verts: list, faces: list, swatch: str):
    return pw._make(name, verts, faces, swatch)


def tilted_box(name: str, size: Vec, loc: Vec, rot: Vec, swatch: str):
    """Box (12 tris) centred on loc, rotated about its own centre."""
    v, f = pw.core.box_geometry(size, (0.0, 0.0, 0.0), 1.0)
    v, f = place(v, f, loc, rot)
    return mesh(name, v, f, swatch)


def prism(name: str, sides: int, r0: float, r1: float, length: float, loc: Vec, rot: Vec, swatch: str):
    """Prism along +Z (r0 at the bottom, r1 at the top), centred on loc, rotated about it."""
    v, f = pw.core.prism_geometry(sides, r0, r1, length, "Z", (0.0, 0.0, 0.0))
    v, f = place(v, f, loc, rot)
    return mesh(name, v, f, swatch)


def lumpy(name: str, sides: int, levels: list, loc: Vec, rot: Vec, swatch: str, seed: int, jitter: float = 0.12):
    """Faceted solid: `levels` = [(z, radius), ...] bottom to top; each ring has `sides` vertices with a seeded
    radial jitter (+-jitter). Quads between rings, ngon caps. Tris = 2*sides*(levels-1) + 2*(sides-2)."""
    if sides < 3 or len(levels) < 2:
        raise ValueError("lumpy needs >= 3 sides and >= 2 levels")
    rnd = random.Random(seed)
    verts: list = []
    for z, r in levels:
        for k in range(sides):
            a = 2.0 * math.pi * k / sides
            j = 1.0 + jitter * (2.0 * rnd.random() - 1.0)
            verts.append((r * j * math.cos(a), r * j * math.sin(a), z))
    faces: list = []
    for li in range(len(levels) - 1):
        for k in range(sides):
            k2 = (k + 1) % sides
            a0, a1 = li * sides + k, li * sides + k2
            faces.append((a0, a1, a1 + sides, a0 + sides))
    faces.append(tuple(reversed(range(sides))))  # bottom cap, normal -Z
    top = (len(levels) - 1) * sides
    faces.append(tuple(range(top, top + sides)))  # top cap, normal +Z
    v, f = place(verts, faces, loc, rot)
    return mesh(name, v, f, swatch)


def rotated_plate(name: str, pts: list, thickness: float, loc: Vec, rot: Vec, swatch: str):
    """Polygon plate (pw.core.plate_geometry, XY plane) rotated about its centre."""
    v, f = pw.core.plate_geometry([tuple(p) for p in pts], thickness, (0.0, 0.0, 0.0))
    v, f = place(v, f, loc, rot)
    return mesh(name, v, f, swatch)


def export(asset_id: str) -> None:
    """Finalize, print the report, export to PW_OUT (set by run_headless.py); fails on a rule failure."""
    import json
    import os

    report = pw.finalize(asset_id)
    print("PW_REPORT " + json.dumps(report))
    if not report["ok"]:
        raise SystemExit(f"finalize() reported failures for {asset_id}")
    out = os.environ.get("PW_OUT", os.path.join(os.path.dirname(os.path.abspath(__file__)), "out"))
    os.makedirs(out, exist_ok=True)
    print("PW_GLB " + pw.export_glb(asset_id, out))
