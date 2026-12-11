"""tools/art/lod_gate.py (ART-36, docs/07 s4.6): silhouette IoU, switch distance, report and exit codes.
The render step (godot/tools/lod_gate_render.gd) needs a real renderer; it runs in CI under xvfb and here only when
PW_LOD_GATE_RENDER=1 and a Godot 4.7.2 binary ($GODOT_BIN) is available."""

from __future__ import annotations

import base64
import json
import math
import os
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS / "art"))

import lod_gate as L  # noqa: E402

RES = 8


def pack(mask: list[int]) -> str:
    out = bytearray(len(mask) // 8)
    for i, v in enumerate(mask):
        if v:
            out[i >> 3] |= 0x80 >> (i & 7)
    return base64.b64encode(bytes(out)).decode()


def square(x0: int, x1: int, y0: int = 0, y1: int = RES) -> list[int]:
    return [1 if x0 <= i % RES < x1 and y0 <= i // RES < y1 else 0 for i in range(RES * RES)]


def lod(n: int, mask: list[int], ref: list[int], distance: float = 10.0) -> dict:
    return {"lod": n, "lod_size": 0.1, "distance": distance, "tris": 10, "mask": pack(mask), "ref": pack(ref)}


def doc(*assets: dict) -> dict:
    return {"version": 1, "res": RES, "fov_deg": 60.0, "threshold_px": 1.0, "assets": list(assets)}


FULL = square(0, 8)
HALF = square(0, 4)


class Iou(unittest.TestCase):
    def test_identical_is_one(self):
        self.assertEqual(L.silhouette_iou(FULL, FULL), 1.0)

    def test_disjoint_is_zero(self):
        self.assertEqual(L.silhouette_iou(square(0, 4), square(4, 8)), 0.0)

    def test_half_covered_is_half(self):
        self.assertEqual(L.silhouette_iou(FULL, HALF), 0.5)

    def test_nonzero_bytes_count_as_inside(self):
        self.assertEqual(L.silhouette_iou(bytes([255, 0, 7, 0]), bytes([1, 0, 1, 1])), 2 / 3)

    def test_two_empty_masks_are_one(self):
        self.assertEqual(L.silhouette_iou(bytes(16), bytes(16)), 1.0)

    def test_size_mismatch_raises(self):
        with self.assertRaises(ValueError):
            L.silhouette_iou(bytes(4), bytes(5))

    def test_pack_unpack_roundtrip(self):
        m = square(2, 5, 1, 6)
        self.assertEqual(list(L.unpack_mask(base64.b64decode(pack(m)), RES * RES)), m)

    def test_unpack_rejects_short_data(self):
        with self.assertRaises(ValueError):
            L.unpack_mask(b"\x00", 64)


class SwitchDistance(unittest.TestCase):
    def test_formula(self):
        # 256 px wide, 90 deg fov -> focal 128 px; 0.5 m error at 1 px threshold -> 64 m
        self.assertAlmostEqual(L.switch_distance(0.5, 1.0, 256, 90.0), 64.0)

    def test_higher_threshold_switches_sooner(self):
        self.assertLess(L.switch_distance(0.5, 3.0, 256, 60.0), L.switch_distance(0.5, 1.0, 256, 60.0))

    def test_scales_with_error(self):
        self.assertAlmostEqual(L.switch_distance(1.0, 1.0, 256, 60.0), 2 * L.switch_distance(0.5, 1.0, 256, 60.0))
        self.assertTrue(math.isfinite(L.switch_distance(0.0, 0.0, 256, 60.0)))


class ClampDistance(unittest.TestCase):
    def test_tiny_lod_size_cannot_put_the_camera_inside(self):
        self.assertAlmostEqual(L.clamp_distance(0.1, (6.0, 8.0, 0.0)), 5.25)

    def test_far_distance_is_untouched(self):
        self.assertEqual(L.clamp_distance(50.0, (6.0, 8.0, 0.0)), 50.0)


class Evaluate(unittest.TestCase):
    def rows(self, *assets, **kw):
        return {r["id"]: r for r in L.evaluate(doc(*assets), **kw)}

    def test_pass_at_exactly_ninety_percent(self):
        ref = [1] * 40 + [0] * 24
        got = [1] * 36 + [0] * 28
        self.assertEqual(L.silhouette_iou(bytes(ref), bytes(got)), 0.9)
        r = self.rows({"id": "a", "lods": [lod(1, got, ref)]})
        self.assertEqual(r["a"]["status"], "ok")

    def test_fail_below_ninety_percent(self):
        r = self.rows({"id": "a", "lods": [lod(1, FULL, FULL), lod(2, HALF, FULL)]})
        self.assertEqual(r["a"]["status"], "fail")
        self.assertEqual(r["a"]["worst_iou"], 0.5)

    def test_only_lod1_and_lod2_are_gated(self):
        a = {"id": "a", "lods": [lod(1, FULL, FULL), lod(2, FULL, FULL), lod(3, HALF, FULL)]}
        self.assertEqual(self.rows(a)["a"]["status"], "ok")
        self.assertEqual(self.rows(a, max_lod=3)["a"]["status"], "fail")

    def test_exempt_and_no_lods(self):
        bad = {"id": "bad", "lods": [lod(1, HALF, FULL)]}
        r = self.rows(bad, {"id": "tiny", "lods": []}, exempt={"bad"})
        self.assertEqual(r["bad"]["status"], "exempt")
        self.assertEqual(r["tiny"]["status"], "no-lods")

    def test_report_lists_failing_assets(self):
        rows = L.evaluate(doc({"id": "good", "lods": [lod(1, FULL, FULL)]}, {"id": "bad", "lods": [lod(1, HALF, FULL)]}))
        text = L.format_report(rows, 0.9)
        self.assertIn("1 of 2 assets under 90 % overlap: bad", text)
        self.assertIn("bad: LOD1 at 10.0 m  IoU 50.0 %", text)
        self.assertIn("FAIL", text)


class Timeout(unittest.TestCase):
    def test_render_timeout_exits_with_a_message(self):
        import subprocess
        from unittest import mock
        with mock.patch.object(L.subprocess, "run", side_effect=subprocess.TimeoutExpired("godot", 1)):
            with self.assertRaises(SystemExit) as cm:
                L.render("godot", [], True, 1.0, Path("x.json"))
        self.assertIn("timed out", str(cm.exception))


class Cli(unittest.TestCase):
    def run_cli(self, d: dict, *extra: str) -> int:
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "m.json"
            p.write_text(json.dumps(d), encoding="utf-8")
            return L.main(["--masks", str(p), *extra])

    def test_exit_codes(self):
        good = doc({"id": "good", "lods": [lod(1, FULL, FULL)]})
        bad = doc({"id": "bad", "lods": [lod(1, HALF, FULL)]})
        self.assertEqual(self.run_cli(good), 0)
        self.assertEqual(self.run_cli(bad), 1)
        self.assertEqual(self.run_cli(bad, "--list-only"), 0)
        self.assertEqual(self.run_cli(bad, "--min-iou", "0.4"), 0)

    def test_no_models_is_not_an_error(self):
        self.assertEqual(L.main(["--godot", "x"]), 0)

    def test_lods_disabled_reads_the_import_file(self):
        with tempfile.TemporaryDirectory() as td:
            glb = Path(td) / "ship_x.glb"
            self.assertFalse(L.lods_disabled(glb))
            glb.with_name("ship_x.glb.import").write_text("[params]\nmeshes/generate_lods=false\n", encoding="utf-8")
            self.assertTrue(L.lods_disabled(glb))


@unittest.skipUnless(os.environ.get("PW_LOD_GATE_RENDER") == "1" and os.environ.get("GODOT_BIN"), "needs a renderer (xvfb or a window)")
class RenderSelftest(unittest.TestCase):
    def test_selftest_scene(self):
        self.assertEqual(L.main(["--selftest"]), 0)


if __name__ == "__main__":
    unittest.main()
