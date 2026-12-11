#!/usr/bin/env python3
"""ART-36 (docs/07 s4.6): mesh LOD gate. Lists every asset whose generated LOD1/LOD2 silhouette, rendered at the LOD's
switch distance, overlaps the LOD0 silhouette (intersection over union) by less than 90 %. Such an asset needs an authored
`<PascalId>Far` replacement and `meshes/generate_lods=false` in its .glb.import.

Rendering needs a real renderer, so the work is split: godot/tools/lod_gate_render.gd (run under xvfb + llvmpipe in CI, or one
short windowed run locally) writes bit-packed silhouettes to JSON; this script does the maths and the report. Pure stdlib.

  python tools/art/lod_gate.py --godot "$GODOT_BIN" godot/assets/models          # render + report, exit 1 if any asset fails
  python tools/art/lod_gate.py --godot "$GODOT_BIN" --selftest                   # built-in sphere (passes LOD1-2, fails all LODs)
  python tools/art/lod_gate.py --masks masks.json                                 # report from an existing render output
  --threshold-px 3.0 (mobile/web tier), --min-iou 0.9, --report out.json, --list-only (always exit 0)
"""

from __future__ import annotations

import argparse
import base64
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
MIN_IOU = 0.9
RENDER_TIMEOUT_S = 240
MAX_LOD = 2  # 07 s4.6 gates LOD1 and LOD2


def switch_distance(lod_size: float, threshold_px: float, res: int, fov_deg: float) -> float:
    """Distance (m) at which an LOD with simplification error `lod_size` (m) projects to `threshold_px` pixels. Mirrors
    lod_gate_render.gd switch_distance()."""
    focal_px = res / (2.0 * math.tan(math.radians(fov_deg) * 0.5))
    return lod_size * focal_px / max(threshold_px, 0.001)


def clamp_distance(dist: float, extent: tuple[float, float, float]) -> float:
    """Camera distance never inside the model's bounding sphere. Mirrors lod_gate_render.gd clamp_distance()."""
    return max(dist, math.sqrt(sum(e * e for e in extent)) * 0.5 * 1.05)


def unpack_mask(data: bytes, n_pixels: int) -> bytes:
    """Bit-packed (row-major, MSB first) -> one byte (0/1) per pixel. Mirrors lod_gate_render.gd pack_mask()."""
    if len(data) * 8 < n_pixels:
        raise ValueError(f"mask has {len(data) * 8} bits, need {n_pixels}")
    return bytes((data[i >> 3] >> (7 - (i & 7))) & 1 for i in range(n_pixels))


def silhouette_iou(a: bytes | bytearray | list[int], b: bytes | bytearray | list[int]) -> float:
    """Intersection over union of two equal-sized binary masks (any non-zero = inside). Two empty masks count as 1.0."""
    if len(a) != len(b):
        raise ValueError(f"mask sizes differ: {len(a)} vs {len(b)}")
    inter = union = 0
    for x, y in zip(a, b):
        if x or y:
            union += 1
            if x and y:
                inter += 1
    return 1.0 if union == 0 else inter / union


def evaluate(doc: dict, min_iou: float = MIN_IOU, exempt: set[str] | None = None, max_lod: int = MAX_LOD) -> list[dict]:
    """One row per asset: {id, status ('ok'|'fail'|'exempt'|'no-lods'), worst_iou, lods:[{lod, distance_m, iou, tris, ref_px}]}."""
    exempt = exempt or set()
    res = int(doc["res"])
    rows = []
    for asset in doc["assets"]:
        lods = []
        for lod in (x for x in asset["lods"] if x["lod"] <= max_lod):
            ref = unpack_mask(base64.b64decode(lod["ref"]), res * res)
            got = unpack_mask(base64.b64decode(lod["mask"]), res * res)
            lods.append({"lod": lod["lod"], "distance_m": lod["distance"], "iou": silhouette_iou(ref, got),
                         "tris": lod["tris"], "ref_px": sum(ref)})
        worst = min((l["iou"] for l in lods), default=1.0)
        if asset["id"] in exempt:
            status = "exempt"
        elif not lods:
            status = "no-lods"
        else:
            status = "ok" if worst >= min_iou else "fail"
        rows.append({"id": asset["id"], "status": status, "worst_iou": worst, "tris0": asset.get("tris0", 0), "lods": lods})
    return rows


def format_report(rows: list[dict], min_iou: float) -> str:
    lines = []
    failing = [r for r in rows if r["status"] == "fail"]
    for r in rows:
        for l in r["lods"]:
            tag = "FAIL" if r["status"] == "fail" and l["iou"] < min_iou else "ok"
            lines.append(f"{r['id']}: LOD{l['lod']} at {l['distance_m']:.1f} m  IoU {l['iou'] * 100:.1f} %  "
                         f"({l['tris']} tris, {l['ref_px']} px)  {tag}")
        if r["status"] in ("exempt", "no-lods"):
            lines.append(f"{r['id']}: {r['status']}")
    lines.append(f"lod_gate: {len(failing)} of {len(rows)} assets under {min_iou * 100:.0f} % overlap"
                 + (": " + ", ".join(r["id"] for r in failing) if failing else ""))
    return "\n".join(lines)


def lods_disabled(glb: Path) -> bool:
    """True if the committed .glb.import already sets meshes/generate_lods=false (the asset has its Far replacement)."""
    imp = glb.with_name(glb.name + ".import")
    return imp.is_file() and "meshes/generate_lods=false" in imp.read_text(encoding="utf-8")


def render(godot: str, glbs: list[Path], selftest: bool, threshold_px: float, out: Path) -> None:
    """Run lod_gate_render.gd. Under Linux without a display, wrap in xvfb-run (llvmpipe)."""
    cmd = [godot, "--path", str(REPO / "godot"), "--rendering-driver", "opengl3", "--resolution", "64x64",
           "-s", "res://tools/lod_gate_render.gd", "--", f"--out={out}", f"--threshold-px={threshold_px}"]
    cmd += [f"--glb={g.resolve()}" for g in glbs] + (["--selftest"] if selftest else [])
    if sys.platform.startswith("linux") and not os.environ.get("DISPLAY") and shutil.which("xvfb-run"):
        cmd = ["xvfb-run", "-a", "-s", "-screen 0 1280x720x24"] + cmd
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=RENDER_TIMEOUT_S)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"lod_gate: render timed out after {RENDER_TIMEOUT_S} s (CI job limit is 15 min)")
    sys.stderr.write(proc.stderr)
    if proc.returncode != 0 or not out.is_file():
        raise SystemExit(f"lod_gate: render failed (exit {proc.returncode})\n{proc.stdout[-2000:]}")


def collect_glbs(paths: list[str]) -> list[Path]:
    out: list[Path] = []
    for p in map(Path, paths):
        out += sorted(p.rglob("*.glb")) if p.is_dir() else [p]
    return out


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="*", help=".glb files or directories")
    ap.add_argument("--godot", default=os.environ.get("GODOT_BIN") or shutil.which("godot"))
    ap.add_argument("--masks", help="skip rendering, read this render JSON")
    ap.add_argument("--selftest", action="store_true", help="render the built-in sphere and check the verdicts")
    ap.add_argument("--threshold-px", type=float, default=1.0, help="1.0 PC, 3.0 mobile/web (07 s4.6)")
    ap.add_argument("--min-iou", type=float, default=MIN_IOU)
    ap.add_argument("--max-lod", type=int, default=MAX_LOD, help="gate LOD1..N (07 s4.6: 2)")
    ap.add_argument("--report", help="write the rows as JSON")
    ap.add_argument("--list-only", action="store_true", help="always exit 0")
    a = ap.parse_args(argv)
    glbs = collect_glbs(a.paths)
    if a.masks:
        doc = json.loads(Path(a.masks).read_text(encoding="utf-8"))
    elif not glbs and not a.selftest:
        print("lod_gate: no models")
        return 0
    else:
        if not a.godot:
            raise SystemExit("lod_gate: need --godot or $GODOT_BIN")
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "masks.json"
            render(a.godot, glbs, a.selftest, a.threshold_px, out)
            doc = json.loads(out.read_text(encoding="utf-8"))
    exempt = {g.stem for g in glbs if lods_disabled(g)}
    rows = evaluate(doc, a.min_iou, exempt, a.max_lod)
    print(format_report(rows, a.min_iou))
    if a.report:
        Path(a.report).write_text(json.dumps(rows, indent=1), encoding="utf-8")
    if a.selftest:
        # The sphere keeps its silhouette through LOD2 (must pass) but not through its coarsest LODs (the gate must be able to fail).
        deep = {r["id"]: r["status"] for r in evaluate(doc, a.min_iou, set(), 99)}
        shallow = {r["id"]: r["status"] for r in rows}
        if shallow.get("selftest_sphere") != "ok" or deep.get("selftest_sphere") != "fail":
            print(f"lod_gate: selftest verdicts wrong: LOD1-2 {shallow}, all LODs {deep}", file=sys.stderr)
            return 1
        return 0
    failing = [r for r in rows if r["status"] == "fail"]
    return 0 if (a.list_only or not failing) else 1


if __name__ == "__main__":
    sys.exit(main())
