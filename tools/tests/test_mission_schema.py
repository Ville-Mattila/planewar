"""mission.schema.json (GD-29; 02 s16.3, R0 A-185): campaign mission fixtures, and the enum mirror of mission_def.gd."""

from __future__ import annotations

import json
import re
import shutil
import unittest

from helpers import TOOLS

from test_validate_content import FIX, REPO, Tree, run

MISSIONS = FIX.parent / "campaign"
REL = "godot/content/campaign/m05_long_night.json"


class MissionSchema(Tree):
    def setUp(self) -> None:
        super().setUp()
        (self.root / "godot/content/campaign").mkdir(parents=True, exist_ok=True)
        shutil.copy(MISSIONS / "pass_long_night.json", self.root / REL)

    def fails(self, op: str, path: list, value: object, needle: str) -> None:
        self.patch(REL, op, path, value)
        code, out = run(self.root)
        self.assertEqual(code, 1, out)
        self.assertIn(REL, out)
        self.assertIn(needle, out)

    def test_pass_fixture_and_empty_dir(self) -> None:
        code, out = run(self.root)
        self.assertEqual(code, 0, out)
        (self.root / REL).unlink()
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_sun_axis_y_fails(self) -> None:
        self.fails("set", ["rules", "sun_axis"], "y", "/rules/sun_axis")

    def test_sun_axis_is_optional(self) -> None:
        self.patch(REL, "del", ["rules", "sun_axis"])
        code, out = run(self.root)
        self.assertEqual(code, 0, out)

    def test_unknown_objective_and_fail_kinds_fail(self) -> None:
        self.fails("set", ["objectives", 0, "kind"], "DANCE", "DANCE")
        self.fails("set", ["fail", 0, "kind"], "SULK", "SULK")

    def test_required_param_per_kind(self) -> None:
        self.fails("del", ["objectives", 3, "params", "amount"], None, "amount")

    def test_enemy_delivers_requires_def(self) -> None:
        entry = {"kind": "ENEMY_DELIVERS", "params": {"def": "harvester", "count": 3}}
        self.patch(REL, "set", ["fail", 0], entry)   # control: with `def` it passes, so the failure below is the missing key
        code, out = run(self.root)
        self.assertEqual(code, 0, out)
        self.fails("del", ["fail", 0, "params", "def"], None, "/fail/0")


class MirrorsMissionDef(unittest.TestCase):
    def test_enums_match_the_gdscript_tables(self) -> None:
        gd = (REPO / "godot/src/content/mission_def.gd").read_text(encoding="utf-8")
        defs = json.loads((TOOLS / "schemas/mission.schema.json").read_text(encoding="utf-8"))["$defs"]
        pairs = {"objective_kind": "OBJECTIVE_KINDS", "fail_kind": "FAIL_KINDS", "trigger_kind": "TRIGGER_KINDS",
                 "assist": "ASSIST_TAGS", "land_mode": "LAND_MODES", "resource": "RESOURCES", "camera_tier": "CAMERA_TIERS",
                 "grade": "GRADE_NAMES", "order": "ORDER_NAMES", "event": "EVENT_NAMES", "alert": "ALERT_NAMES"}
        for key, table in pairs.items():
            body = re.search(rf"const {table}: PackedStringArray = \[(.*?)\]", gd, re.S)
            self.assertIsNotNone(body, table)
            self.assertEqual(defs[key]["enum"], re.findall(r'"(\w+)"', body.group(1)), table)

    def test_required_params_match(self) -> None:
        gd = (REPO / "godot/src/content/mission_def.gd").read_text(encoding="utf-8")
        body = re.search(r"const REQUIRED: Dictionary = \{(.*?)\}", gd, re.S)
        self.assertIsNotNone(body)
        required = {k: set(v.split()) for k, v in re.findall(r'"(\w+)": "([^"]*)"', body.group(1))}
        defs = json.loads((TOOLS / "schemas/mission.schema.json").read_text(encoding="utf-8"))["$defs"]
        for group in ("objective", "fail_entry"):
            for branch in defs[group]["oneOf"]:
                kind = branch["properties"]["kind"]["const"]
                got = set(branch["properties"]["params"].get("required", []))
                self.assertEqual(got, required.get(kind, set()), kind)


if __name__ == "__main__":
    unittest.main()
