"""TA-35: tools/golden_world.py. Manifest shape, perceptual compare (positive and negative), adapter keying, report."""
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import golden_world as gw  # noqa: E402

CFG = gw.load_manifest()["compare"]


def scene(seed: int = 1) -> np.ndarray:
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:72, 0:128]
    img = np.stack([x * 2, y * 3, (x + y)], axis=-1).astype(np.int32) + rng.integers(0, 3, (72, 128, 3))
    return np.clip(img, 0, 255).astype(np.uint8)


class ManifestTest(unittest.TestCase):
    def test_twelve_scenes_all_tiers_and_z8(self) -> None:
        m = gw.load_manifest()
        scenes = m["scenes"]
        self.assertEqual(len(scenes), 12)
        self.assertEqual({s["tier"] for s in scenes}, {"low", "medium", "high"})
        self.assertEqual({s["z"] for s in scenes if s["tier"] == "high"}, {1, 2, 3, 4, 5, 8})
        self.assertTrue(all(s["z"] in (1, 2, 3, 4, 5, 8) for s in scenes))

    def test_manifest_with_eleven_scenes_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "m.json"
            p.write_text('{"compare": {}, "scenes": [{"id": "a"}]}')
            with self.assertRaises(ValueError):
                gw.load_manifest(p)


class CompareTest(unittest.TestCase):
    def test_identical_passes(self) -> None:
        self.assertTrue(gw.compare_images(scene(), scene(), CFG)["ok"])

    def test_deliberate_colour_change_fails(self) -> None:
        a = scene()
        b = a.copy()
        b[..., 0] = np.clip(b[..., 0].astype(np.int32) + 12, 0, 255).astype(np.uint8)   # red +12 everywhere
        r = gw.compare_images(a, b, CFG)
        self.assertFalse(r["ok"])
        self.assertGreater(r["mean_de"], CFG["max_mean_de"])

    def test_local_patch_fails_on_changed_fraction(self) -> None:
        a = scene()
        b = a.copy()
        b[10:40, 10:60] = (255, 0, 255)
        self.assertFalse(gw.compare_images(a, b, CFG)["ok"])

    def test_measured_noise_passes(self) -> None:
        a = np.zeros((720, 1280, 3), np.uint8) + 90
        b = a.copy()
        b[10, 10:13] = 200                                   # 3 px, the largest measured nightly noise
        self.assertTrue(gw.compare_images(a, b, CFG)["ok"])

    def test_one_pixel_line_across_the_frame_fails(self) -> None:
        a = np.zeros((720, 1280, 3), np.uint8) + 90
        b = a.copy()
        b[360, :] = (160, 90, 90)
        self.assertFalse(gw.compare_images(a, b, CFG)["ok"])

    def test_low_tier_override_is_looser_but_still_fails_a_line(self) -> None:
        low = [x for x in gw.load_manifest()["scenes"] if x["tier"] == "low"]
        self.assertEqual(len(low), 3)
        cfg = {**CFG, **low[0]["compare"]}
        a = np.zeros((720, 1280, 3), np.uint8) + 90
        b = a.copy()
        b[360, :] = (160, 90, 90)
        self.assertFalse(gw.compare_images(a, b, cfg)["ok"])
        c = a.copy()
        c[100:300:2, 100:200] = 200                           # 5000 px: over the limit
        self.assertFalse(gw.compare_images(a, c, cfg)["ok"])

    def test_calibrated_thresholds(self) -> None:
        self.assertLessEqual(CFG["max_changed_fraction"], 1e-4)
        self.assertLessEqual(CFG["max_mean_de"], 0.05)

    def test_size_mismatch_fails(self) -> None:
        self.assertFalse(gw.compare_images(scene(), scene()[:70], CFG)["ok"])


class PipelineTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.m = gw.load_manifest()
        self.shots = self.root / "shots"
        self.shots.mkdir()
        self.base = self.root / "base"
        for s in self.m["scenes"]:
            gw.write_png(self.shots / f"{s['id']}.png", scene(len(s["id"])))

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_png_roundtrip(self) -> None:
        p = self.root / "x.png"
        gw.write_png(p, scene())
        self.assertTrue(np.array_equal(gw.read_png(p), scene()))

    def test_adapter_slug(self) -> None:
        self.assertEqual(gw.adapter_slug("llvmpipe (LLVM 15.0.7, 256 bits)"), "llvmpipe_llvm_15_0_7_256_bits")
        self.assertEqual(gw.adapter_slug(""), "unknown")

    def test_unknown_adapter_is_new_and_fails_only_when_baselines_required(self) -> None:
        res = gw.compare_all(self.m, self.shots, "llvmpipe", self.base)
        self.assertTrue(all(r["status"] == "NEW" for r in res))
        self.assertEqual(gw.exit_code(res), 0)
        self.assertEqual(gw.exit_code(res, require_baselines=True), 1)

    def test_baselines_are_keyed_by_adapter(self) -> None:
        d = self.base / gw.adapter_slug("A")
        d.mkdir(parents=True)
        for s in self.m["scenes"]:
            gw.write_png(d / f"{s['id']}.png", scene(len(s["id"])))
        self.assertEqual(gw.exit_code(gw.compare_all(self.m, self.shots, "A", self.base)), 0)
        other = gw.compare_all(self.m, self.shots, "B", self.base)
        self.assertTrue(all(r["status"] == "NEW" for r in other))

    def test_colour_change_in_one_scene_fails_the_run_and_report_names_it(self) -> None:
        d = self.base / gw.adapter_slug("A")
        d.mkdir(parents=True)
        for s in self.m["scenes"]:
            gw.write_png(d / f"{s['id']}.png", scene(len(s["id"])))
        victim = self.m["scenes"][2]["id"]
        img = gw.read_png(self.shots / f"{victim}.png").astype(np.int32)
        img[..., 2] = np.clip(img[..., 2] + 20, 0, 255)
        gw.write_png(self.shots / f"{victim}.png", img.astype(np.uint8))
        res = gw.compare_all(self.m, self.shots, "A", self.base)
        self.assertEqual(gw.exit_code(res), 1)
        text = gw.write_report(res, "A", self.root / "out")
        self.assertIn(f"| {victim} | FAIL |", text)
        self.assertTrue((self.root / "out" / "report.json").is_file())

    def test_missing_png_fails(self) -> None:
        (self.shots / f"{self.m['scenes'][0]['id']}.png").unlink()
        res = gw.compare_all(self.m, self.shots, "A", self.base)
        self.assertEqual(res[0]["status"], "FAIL")


if __name__ == "__main__":
    unittest.main()
