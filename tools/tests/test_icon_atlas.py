"""tools/art/build_icon_atlas.py (ART-20, docs/07 s7): rasteriser, 100-icon atlas, 16 px legibility, id references."""

from __future__ import annotations

import json
import sys
import unittest
from collections import defaultdict
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
REPO = TOOLS.parent
sys.path.insert(0, str(TOOLS / "art"))

import build_icon_atlas as B  # noqa: E402

TEAM_MIN_DIST = 0.25      # normalised L1 between any two team shapes at 16 px
GROUP_MIN_DIST = 0.10     # within one icon family at 16 px: never near-identical
MIN_INK_PX16 = 8.0        # alpha mass at 16 px, in whole pixels
W = B.COLS * B.CELL


def svg(body: str) -> str:
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">%s</svg>' % body


def coverage(alpha: list[bytes]) -> float:
    return sum(sum(r) for r in alpha) / 255.0


class RasteriserTest(unittest.TestCase):
    def test_filled_rect_area_and_position(self) -> None:
        a = B.render(svg('<rect x="8" y="8" width="16" height="16" fill="#fff"/>'))
        self.assertEqual(a[32][32], 255)
        self.assertEqual(a[10][10], 0)
        self.assertAlmostEqual(coverage(a), 32 * 32, delta=2)

    def test_stroke_only_leaves_the_inside_empty(self) -> None:
        a = B.render(svg('<rect x="8" y="8" width="16" height="16" fill="none" stroke="#fff" stroke-width="2"/>'))
        self.assertEqual(a[32][32], 0)
        self.assertEqual(a[32][16], 255)   # on the left edge, x = 8 du
        self.assertAlmostEqual(coverage(a), (18 * 18 - 14 * 14) * 4, delta=12)

    def test_circle_area(self) -> None:
        a = B.render(svg('<circle cx="16" cy="16" r="10" fill="#fff"/>'))
        self.assertAlmostEqual(coverage(a), 3.14159 * 20 * 20, delta=12)

    def test_even_odd_hole_in_a_path(self) -> None:
        a = B.render(svg('<path d="M4 4 L28 4 L28 28 L4 28 Z M12 12 L20 12 L20 20 L12 20 Z" fill="#fff"/>'))
        self.assertEqual(a[32][32], 0)
        self.assertEqual(a[12][12], 255)

    def test_stroke_round_cap_and_width(self) -> None:
        a = B.render(svg('<line x1="8" y1="16" x2="24" y2="16" stroke="#fff" stroke-width="4"/>'))
        self.assertEqual(a[32][32], 255)
        self.assertEqual(a[32][14], 255)   # cap reaches x = 7 du = 14 px
        self.assertEqual(a[32][10], 0)

    def test_antialiased_edge_is_partial(self) -> None:
        a = B.render(svg('<polygon points="4,4 28,4 4,28" fill="#fff"/>'))
        self.assertTrue(any(0 < v < 255 for v in a[30]))

    def test_rejects_bad_sources(self) -> None:
        with self.assertRaises(B.IconError):
            B.render('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"/>')
        with self.assertRaises(B.IconError):
            B.render(svg('<path d="M0 0 C 1 1 2 2 3 3"/>'))
        with self.assertRaises(B.IconError):
            B.render(svg('<text>x</text>'))

    def test_render_is_deterministic(self) -> None:
        s = svg('<circle cx="16" cy="16" r="9" fill="none" stroke="#fff" stroke-width="2"/>')
        self.assertEqual(B.render(s), B.render(s))


class AtlasTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.doc, cls.rgba = B.build()
        cls.icons: dict = cls.doc["icons"]

    def cell16(self, iid: str) -> list[int]:
        c = self.icons[iid]
        return [B.box16(self.rgba, W, c["x"], c["y"], x, y) for y in range(16) for x in range(16)]

    @staticmethod
    def dist(a: list[int], b: list[int]) -> float:
        return sum(abs(x - y) for x, y in zip(a, b)) / max(sum(a), sum(b))

    def test_exactly_100_icons_in_a_1024x512_atlas(self) -> None:
        self.assertEqual(len(self.icons), 100)
        self.assertEqual(self.doc["size"], [1024, 512])
        self.assertEqual(len(self.rgba), 1024 * 512 * 4)
        self.assertTrue(all(i.startswith("ico_") for i in self.icons))
        self.assertEqual(len({i["cell"] for i in self.icons.values()}), 100)

    def test_every_svg_is_in_the_index_and_family_counts_match_the_spec(self) -> None:
        self.assertEqual(sorted(self.icons), B.icon_ids())
        fam = defaultdict(int)
        for i in self.icons:
            fam[i.split("_")[1]] += 1
        self.assertEqual(fam["cls"], 26)    # class glyphs (07 s11 budget row)
        self.assertEqual(fam["team"], 8)    # team shapes
        self.assertEqual(fam["res"], 3)     # Ore, Ice, Power

    def test_safe_margin_is_empty(self) -> None:
        m = B.SAFE_DU * B.CELL // B.GRID
        for iid, c in self.icons.items():
            for y in range(B.CELL):
                for x in range(B.CELL):
                    if x < m or y < m or x >= B.CELL - m or y >= B.CELL - m:
                        self.assertEqual(self.rgba[((c["y"] + y) * W + c["x"] + x) * 4 + 3], 0, f"{iid} inks the safe margin at {x},{y}")

    def test_pixels_are_white_coverage_only(self) -> None:
        for i in range(0, len(self.rgba), 4 * 97):
            if self.rgba[i + 3]:
                self.assertEqual(self.rgba[i:i + 3], b"\xff\xff\xff")

    def test_team_shapes_distinct_at_16_px(self) -> None:
        team = [i for i in self.icons if i.startswith("ico_team_")]
        cells = {i: self.cell16(i) for i in team}
        for n, a in enumerate(team):
            for b in team[n + 1:]:
                self.assertGreaterEqual(self.dist(cells[a], cells[b]), TEAM_MIN_DIST, f"{a} vs {b}")

    def test_every_icon_has_ink_at_16_px_and_families_stay_distinguishable(self) -> None:
        fams = defaultdict(dict)
        for iid in self.icons:
            c = self.cell16(iid)
            self.assertGreaterEqual(sum(c) / 255.0, MIN_INK_PX16, iid)
            fams[iid.split("_")[1]][iid] = c
        for fam, cells in fams.items():
            names = sorted(cells)
            for n, a in enumerate(names):
                for b in names[n + 1:]:
                    self.assertGreaterEqual(self.dist(cells[a], cells[b]), GROUP_MIN_DIST, f"{fam}: {a} vs {b}")

    def test_committed_atlas_is_fresh(self) -> None:
        self.assertEqual(B.OUT_JSON.read_text(encoding="utf-8"), json.dumps(self.doc, indent=1) + "\n")
        w, h, got = B.read_png(B.OUT_PNG)
        self.assertEqual((w, h), (1024, 512))
        self.assertEqual(got, self.rgba, "icons_atlas.png is stale: run tools/art/build_icon_atlas.py")
        self.assertEqual(B.main(["--check"]), 0)


class ReferencesTest(unittest.TestCase):
    """content/ui/icons.json: every id 06 uses resolves to an atlas cell."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.m = json.loads((REPO / "godot/content/ui/icons.json").read_text(encoding="utf-8"))
        cls.ids = set(json.loads(B.OUT_JSON.read_text(encoding="utf-8"))["icons"])

    def refs(self) -> list[str]:
        out: list[str] = []
        for k, v in self.m.items():
            if k.startswith("_"):
                continue
            out += v if isinstance(v, list) else list(v.values())
        return out

    def test_all_references_exist(self) -> None:
        for r in self.refs():
            self.assertIn(r, self.ids)

    def test_every_alert_kind_and_def_id_is_mapped(self) -> None:
        self.assertEqual(sorted(int(k) for k in self.m["alert"]), list(range(32)))
        alerts = json.loads((REPO / "godot/content/ui/alerts.json").read_text(encoding="utf-8"))["alerts"]
        self.assertEqual({str(a["kind"]) for a in alerts}, set(self.m["alert"]))
        for f in ("ships", "structures", "ground_units", "towers"):
            doc = json.loads((REPO / f"godot/content/defs/{f}.json").read_text(encoding="utf-8"))
            for lst in (v for v in doc.values() if isinstance(v, list)):
                for e in lst:
                    self.assertEqual(self.m["def"][e["id"]], "ico_cls_" + e["id"])

    def test_team_slots_follow_palette_shapes(self) -> None:
        team = json.loads((REPO / "tools/blender/palette.json").read_text(encoding="utf-8"))["team"]
        self.assertEqual(self.m["team_shape"], ["ico_team_" + t["shape"] for t in team])

    def test_every_icon_is_referenced_by_id(self) -> None:
        free = sorted(self.ids - set(self.refs()))
        self.assertEqual(free, [], "icons with no reference in content/ui/icons.json")


if __name__ == "__main__":
    unittest.main()
