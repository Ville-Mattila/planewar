#!/usr/bin/env python3
"""TA-35: world golden runner and perceptual compare (01 ADR-11, R0 C2-30).

  golden_world.py run     [--godot BIN] [--out DIR] [--only ID ...]   render the 12 scenes, then compare
  golden_world.py compare --shots DIR --adapter NAME [--out DIR]      compare already rendered PNGs
  golden_world.py update  --shots DIR --adapter NAME                  copy PNGs in as the baselines of that adapter

Baselines live in godot/test/golden/world/baselines/<adapter slug>/<id>.png (Git LFS), keyed by the adapter string
the scenes print in `Z_RESULT ... adapter=<name>`. An adapter without baselines reports NEW (exit 0 unless --require-baselines) so the
first nightly on a new runner image yields the artifacts to commit; a baseline that exists must match.
Perceptual metric: per-pixel CIE76 dE (sRGB -> Lab D65). A scene fails when more than max_changed_fraction of its
pixels differ by more than de_pixel, or the mean dE exceeds max_mean_de, or the size differs, or the PNG is missing.
With --require-baselines (nightly) a NEW scene fails too. Exit codes: 0 pass, 1 compare failure, 2 render failure / usage.
"""
import argparse
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import zlib
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
WORLD = ROOT / "godot" / "test" / "golden" / "world"
MANIFEST = WORLD / "world12.json"
BASELINES = WORLD / "baselines"
SCENE = "res://test/golden/world/z_scene.tscn"
SCENE_TIMEOUT_S = 90   # 12 x 90 s = 18 min, inside the 30-minute nightly job with import and setup


def load_manifest(path: Path = MANIFEST) -> dict:
    data = json.loads(path.read_text(encoding="utf-8"))
    ids = [s["id"] for s in data["scenes"]]
    if len(ids) != 12 or len(set(ids)) != 12:
        raise ValueError(f"{path}: need exactly 12 unique scene ids, got {len(ids)}")
    return data


def adapter_slug(name: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")
    return s or "unknown"


def read_png(path: Path) -> np.ndarray:
    """8-bit RGB/RGBA non-interlaced PNG -> uint8 array (h, w, 3). Stdlib zlib + numpy."""
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: not a PNG")
    pos, idat, w, h, ctype = 8, b"", 0, 0, 0
    while pos < len(data):
        (ln,) = struct.unpack(">I", data[pos:pos + 4])
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if kind == b"IHDR":
            w, h, depth, ctype, _, _, inter = struct.unpack(">IIBBBBB", body)
            if depth != 8 or inter != 0 or ctype not in (2, 6):
                raise ValueError(f"{path}: unsupported PNG depth={depth} colour={ctype} interlace={inter}")
        elif kind == b"IDAT":
            idat += body
    bpp = 3 if ctype == 2 else 4
    raw = np.frombuffer(zlib.decompress(idat), dtype=np.uint8)
    stride = w * bpp
    img = np.zeros((h, stride), dtype=np.uint8)
    prev = np.zeros(stride, dtype=np.int32)
    for y in range(h):
        row = raw[y * (stride + 1):(y + 1) * (stride + 1)]
        f, line = int(row[0]), row[1:].astype(np.int32)
        if f == 0:
            cur = line
        elif f == 2:
            cur = (line + prev) & 255
        else:  # 1, 3, 4 depend on the left neighbour: sequential
            cur = line.copy()
            for x in range(stride):
                a = cur[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                if f == 1:
                    p = a
                elif f == 3:
                    p = (a + b) // 2
                else:
                    pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                    p = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                cur[x] = (cur[x] + p) & 255
        img[y] = cur
        prev = cur
    return img.reshape(h, w, bpp)[:, :, :3]


def write_png(path: Path, rgb: np.ndarray) -> None:
    h, w, _ = rgb.shape
    raw = b"".join(b"\x00" + rgb[y].tobytes() for y in range(h))

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def to_lab(rgb: np.ndarray) -> np.ndarray:
    c = rgb.astype(np.float64) / 255.0
    lin = np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    m = np.array([[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750], [0.0193339, 0.1191920, 0.9503041]])
    xyz = lin @ m.T / np.array([0.95047, 1.0, 1.08883])
    d = 6.0 / 29.0
    f = np.where(xyz > d ** 3, np.cbrt(xyz), xyz / (3 * d * d) + 4.0 / 29.0)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], axis=-1)


def compare_images(a: np.ndarray, b: np.ndarray, cfg: dict) -> dict:
    """Perceptual diff of two RGB arrays; returns metrics and `ok`."""
    if a.shape != b.shape:
        return {"ok": False, "reason": f"size {b.shape[1]}x{b.shape[0]} vs baseline {a.shape[1]}x{a.shape[0]}"}
    de = np.sqrt(((to_lab(a) - to_lab(b)) ** 2).sum(axis=-1))
    changed = float((de > cfg["de_pixel"]).mean())
    mean = float(de.mean())
    ok = changed <= cfg["max_changed_fraction"] and mean <= cfg["max_mean_de"]
    return {"ok": ok, "changed_fraction": changed, "mean_de": mean, "max_de": float(de.max()),
            "reason": "" if ok else f"changed {changed:.4f} (max {cfg['max_changed_fraction']}), mean dE {mean:.3f} (max {cfg['max_mean_de']})"}


def compare_all(manifest: dict, shots: Path, adapter: str, baselines: Path = BASELINES) -> list:
    base_dir = baselines / adapter_slug(adapter)
    results = []
    for s in manifest["scenes"]:
        sid = s["id"]
        cfg = {**manifest["compare"], **s.get("compare", {})}   # per-scene override (low tier)
        shot, base = shots / f"{sid}.png", base_dir / f"{sid}.png"
        if not shot.is_file():
            results.append({"id": sid, "status": "FAIL", "reason": "no PNG rendered"})
        elif not base.is_file():
            results.append({"id": sid, "status": "NEW", "reason": f"no baseline for adapter '{adapter}'"})
        else:
            r = compare_images(read_png(base), read_png(shot), cfg)
            results.append({"id": sid, "status": "PASS" if r["ok"] else "FAIL", **{k: v for k, v in r.items() if k != "ok"}})
    return results


def write_report(results: list, adapter: str, out: Path) -> str:
    lines = ["# World golden diff report", "", f"adapter: `{adapter}` (baseline dir `{adapter_slug(adapter)}`)", "",
             "| scene | status | changed | mean dE | max dE | note |", "|---|---|---|---|---|---|"]
    for r in results:
        lines.append("| {id} | {status} | {c} | {m} | {x} | {reason} |".format(
            id=r["id"], status=r["status"], c=f"{r['changed_fraction']:.4f}" if "changed_fraction" in r else "",
            m=f"{r['mean_de']:.3f}" if "mean_de" in r else "", x=f"{r['max_de']:.1f}" if "max_de" in r else "",
            reason=r.get("reason", "")))
    text = "\n".join(lines) + "\n"
    out.mkdir(parents=True, exist_ok=True)
    (out / "report.md").write_text(text, encoding="utf-8")
    (out / "report.json").write_text(json.dumps({"adapter": adapter, "results": results}, indent=1), encoding="utf-8")
    return text


def exit_code(results: list, require_baselines: bool = False) -> int:
    """FAIL always fails; NEW fails only with require_baselines (nightly, so an image bump cannot pass silently)."""
    bad = ("FAIL", "NEW") if require_baselines else ("FAIL",)
    return 1 if any(r["status"] in bad for r in results) else 0


def render(manifest: dict, godot: str, out: Path, only: list) -> tuple:
    """Render every scene; returns (adapter, failures). Z_RESULT exit code != 0 (flicker over 2 %) counts as a failure."""
    out.mkdir(parents=True, exist_ok=True)
    adapter, failures = "", []
    for s in manifest["scenes"]:
        if only and s["id"] not in only:
            continue
        png = out / f"{s['id']}.png"
        cmd = [godot, "--path", str(ROOT / "godot"), "--rendering-driver", "opengl3", SCENE, "--",
               f"--z={s['z']}", f"--tier={s['tier']}", f"--poses={s['poses']}", f"--shot={png}"]
        if "shot_pose" in s:
            cmd.append(f"--shot-pose={s['shot_pose']}")
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=SCENE_TIMEOUT_S)
        m = re.search(r"Z_RESULT .*adapter=(.*?) driver=", p.stdout)
        if m and not adapter:
            adapter = m.group(1)
        print(f"{s['id']}: exit {p.returncode}", flush=True)
        if p.returncode != 0 or not png.is_file():
            failures.append(s["id"])
            print(p.stdout[-1500:] + p.stderr[-800:])
    return adapter, failures


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["run", "compare", "update"])
    ap.add_argument("--godot", default=os.environ.get("GODOT_BIN", "godot"))
    ap.add_argument("--out", type=Path, default=Path("golden-out"))
    ap.add_argument("--shots", type=Path)
    ap.add_argument("--adapter", default="")
    ap.add_argument("--only", nargs="*", default=[])
    ap.add_argument("--inject-tint", default="", help="CI proof of the gate: raise the red channel of this scene's PNG by 12 before comparing")
    ap.add_argument("--require-baselines", action="store_true", help="exit 1 when any scene has no baseline (NEW)")
    ap.add_argument("--manifest", type=Path, default=MANIFEST)
    ap.add_argument("--baselines", type=Path, default=BASELINES)
    a = ap.parse_args()
    manifest = load_manifest(a.manifest)
    shots, adapter, failures = a.shots, a.adapter, []
    if a.cmd == "run":
        shots = a.out.resolve() / "shots"
        adapter, failures = render(manifest, a.godot, shots, a.only)
        if not adapter:
            print("::error::no Z_RESULT adapter line; the scenes did not render")
            return 2
    if shots is None or not adapter:
        print("compare/update need --shots and --adapter", file=sys.stderr)
        return 2
    if a.cmd == "update":
        dest = a.baselines / adapter_slug(adapter)
        dest.mkdir(parents=True, exist_ok=True)
        for s in manifest["scenes"]:
            shutil.copy(shots / f"{s['id']}.png", dest / f"{s['id']}.png")
        print(f"baselines written to {dest}")
        return 0
    if a.inject_tint:
        png = shots / f"{a.inject_tint}.png"
        img = read_png(png).astype(np.int32)
        img[..., 0] = np.clip(img[..., 0] + 12, 0, 255)
        write_png(png, img.astype(np.uint8))
    results = compare_all(manifest, shots, adapter, a.baselines)
    if a.only:
        results = [r for r in results if r["id"] in a.only]
    print(write_report(results, adapter, a.out))
    for r in results:
        if r["status"] == "NEW":
            print(f"::{'error' if a.require_baselines else 'warning'}::{r['id']}: {r['reason']}; commit the nightly artifact as the baseline")
        elif r["status"] == "FAIL":
            print(f"::error::{r['id']}: {r.get('reason')}")
    if failures:
        print(f"::error::render failed: {', '.join(failures)}")
        return 2
    return exit_code(results, a.require_baselines)


if __name__ == "__main__":
    sys.exit(main())
