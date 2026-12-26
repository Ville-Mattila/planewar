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

    def test_entities_shapes(self) -> None:
        for path, value, needle in (
                ([1, "slot"], 1.5, "/entities/1"), ([1, "place"], {"lat": 1}, "/entities/1"),
                ([1, "place"], {"lat": 1, "lon": 2, "slot": 0}, "/entities/1"), ([0, "at_s"], 5, "/entities/0"),
                ([3, "place", "dock"], "refinery", "/entities/3"), ([2, "respawn"], 5, "/entities/2"), ([0, "tag"], "Dusk", "/entities/0")):
            shutil.copy(MISSIONS / "pass_long_night.json", self.root / REL)
            self.fails("set", ["entities", *path], value, needle)
        shutil.copy(MISSIONS / "pass_long_night.json", self.root / REL)
        self.patch(REL, "del", ["entities"])
        code, out = run(self.root)
        self.assertEqual(code, 0, out)   # optional

    def test_start_kit_and_start_stock(self) -> None:
        for key, value in (("start_kit", {"core": 1}), ("start_kit", [0, 0]), ("start_kit", [0.5]), ("start_ore", 200.5), ("start_ice", -1)):
            shutil.copy(MISSIONS / "pass_long_night.json", self.root / REL)
            self.fails("set", ["rules", key], value, f"/rules/{key}")

    def test_a_wrong_type_is_a_finding_not_a_traceback(self) -> None:
        for path, value in ((["entities", 0, "place", "alt_m"], "high"), (["entities", 2, "after"], []), (["entities", 0, "tag"], ["a"]),
                            (["entities"], 5), (["bots"], 5), (["bots", 0, "script"], ["s"]), (["teams"], 5)):
            with self.subTest(path=path):
                shutil.copy(MISSIONS / "pass_long_night.json", self.root / REL)
                self.patch(REL, "set", path, value)
                code, out = run(self.root)
                self.assertEqual(code, 1, out)
                self.assertNotIn("Traceback", out)
                self.assertIn(f"{REL}:/{path[0]}", out)

    def test_cross_file_rules_run_on_campaign_files(self) -> None:
        self.fails("set", ["entities", 1, "def"], "no_such_mast", "no_such_mast")
        self.fails("set", ["rules", "start_kit"], [0, 1], "slot 2 has 0 Cores")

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

    def test_a_mission_needs_an_objective(self) -> None:
        self.fails("set", ["objectives"], [], "/objectives")

    def test_string_owner_is_player_only(self) -> None:
        entry = {"id": "o_owner", "kind": "HAVE_UNITS", "params": {"def": "dart", "count": 1, "owner": "player"}}
        self.patch(REL, "set", ["objectives", 0], entry)   # control
        code, out = run(self.root)
        self.assertEqual(code, 0, out)
        self.fails("set", ["objectives", 0, "params", "owner"], "everyone", "/objectives/0")

    def test_enemy_delivers_requires_def(self) -> None:
        entry = {"kind": "ENEMY_DELIVERS", "params": {"def": "harvester", "count": 3}}
        self.patch(REL, "set", ["fail", 0], entry)   # control: with `def` it passes, so the failure below is the missing key
        code, out = run(self.root)
        self.assertEqual(code, 0, out)
        self.fails("del", ["fail", 0, "params", "def"], None, "/fail/0")


EITHER_OF = {"REACH_GATES": [["features"], ["points"]], "NO_EVENT": [["event"], ["alert"]]}   # MissionDef._check_params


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
        for group, kinds in (("objective", "objective_kind"), ("fail_entry", "fail_kind")):
            branches = defs[group]["oneOf"]
            self.assertEqual([b["properties"]["kind"]["const"] for b in branches], defs[kinds]["enum"], f"{group}: one branch per kind")
            for branch in branches:
                kind = branch["properties"]["kind"]["const"]
                params = branch["properties"].get("params", {})
                self.assertEqual(set(params.get("required", [])), required.get(kind, set()), kind)
                self.assertEqual("params" in branch["required"], bool(required.get(kind) or kind in EITHER_OF), f"{kind}: params itself")
                either = [alt["required"] for alt in params.get("anyOf", [])]
                self.assertEqual(either, EITHER_OF.get(kind, []), f"{kind}: either-or keys")


if __name__ == "__main__":
    unittest.main()
