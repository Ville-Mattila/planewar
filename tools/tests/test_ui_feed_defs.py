"""UX-08: godot/content/ui/alerts.json (06 s7.4, 07 s8.1, AlertKind R0 B.3) and pings.json (06 s9.5, QuickPing.Kind
R0 B.3 / C2-39) map their enums exactly; glyphs.json and camera.json conform to their shape schemas.

The checks live in validate_content.py (check_alerts, check_pings, check_ui_schema); these tests run them on the real
files and on negative copies that trip exactly one rule each.
"""

from __future__ import annotations

import json
import shutil
import tempfile
import unittest
from pathlib import Path

from helpers import TOOLS

import validate_content as vc  # noqa: E402  (helpers puts tools/ on sys.path)
from schemalite import SchemaStore, Validator  # noqa: E402

REPO = TOOLS.parent
UI = REPO / "godot" / "content" / "ui"


def stems() -> set[str]:
    return {p.name[: -len(".schema.json")] for p in (TOOLS / "schemas").glob("*.schema.json")}


def run_check(fn, root: Path) -> list[str]:
    rep = vc.Report()
    val = Validator(SchemaStore(TOOLS / "schemas"))
    fn(val, rep, root, stems())
    return rep.errors


def scratch_root(files: dict[str, str]) -> Path:
    d = Path(tempfile.mkdtemp(prefix="ui_feed_"))
    for rel, text in files.items():
        p = d / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
    return d


class RealFiles(unittest.TestCase):
    def test_alerts_maps_every_alert_kind_once(self) -> None:
        self.assertEqual(run_check(vc.check_alerts, REPO), [])

    def test_pings_lists_the_twelve_quickping_kinds(self) -> None:
        self.assertEqual(run_check(vc.check_pings, REPO), [])
        self.assertEqual(len(vc.PING_KIND_NAMES), 12)

    def test_glyphs_and_camera_match_their_shape_schemas(self) -> None:
        for rel, stem in ((vc.GLYPHS_JSON, "glyphs"), (vc.CAMERA_JSON, "camera"), (vc.VFX_PREWARM_JSON, "vfx_prewarm")):
            rep = vc.Report()
            val = Validator(SchemaStore(TOOLS / "schemas"))
            vc.check_ui_schema(val, rep, REPO, stems(), rel, stem)
            self.assertEqual(rep.errors, [], stem)

    def test_alert_sounds_follow_the_07_map(self) -> None:
        data = json.loads((UI / "alerts.json").read_text(encoding="utf-8"))
        by_name = {e["name"]: e for e in data["alerts"]}
        self.assertEqual(by_name["CORE_SHIELD_DOWN"]["sound"], "alert_core_exposure")
        self.assertEqual(by_name["LINK_WEAK"]["sound"], "uplink_fade_static")
        self.assertEqual(by_name["CORE_UNDER_ATTACK"]["jump"], "Core")
        self.assertEqual(by_name["ADJUTANT"]["lane"], "Adjutant")


class NegativeFixtures(unittest.TestCase):
    def setUp(self) -> None:
        self.alert_gd = (REPO / vc.ALERT_KIND_GD).read_text(encoding="utf-8")
        self.alerts = (UI / "alerts.json").read_text(encoding="utf-8")
        self.pings = (UI / "pings.json").read_text(encoding="utf-8")

    def test_unmapped_alert_kind_fails_only_the_coverage_rule(self) -> None:
        data = json.loads(self.alerts)
        data["alerts"] = [e for e in data["alerts"] if e["kind"] != 5]   # drop LOW_POWER
        root = scratch_root({vc.ALERT_KIND_GD: self.alert_gd, vc.ALERTS_JSON: json.dumps(data)})
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        errors = run_check(vc.check_alerts, root)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("AlertKind 5 LOW_POWER must be mapped exactly once", errors[0])

    def test_wrong_alert_id_fails_only_the_id_rule(self) -> None:
        data = json.loads(self.alerts)
        data["alerts"][0]["id"] = "alert.wrong"
        root = scratch_root({vc.ALERT_KIND_GD: self.alert_gd, vc.ALERTS_JSON: json.dumps(data)})
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        errors = run_check(vc.check_alerts, root)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("must carry name CORE_UNDER_ATTACK", errors[0])

    def test_swapped_ping_ordinals_fail_the_parity_rule(self) -> None:
        data = json.loads(self.pings)
        data["pings"][0], data["pings"][1] = data["pings"][1], data["pings"][0]
        root = scratch_root({vc.PINGS_JSON: json.dumps(data)})
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        errors = run_check(vc.check_pings, root)
        self.assertEqual(len(errors), 2, errors)
        self.assertTrue(all("ordinal" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
