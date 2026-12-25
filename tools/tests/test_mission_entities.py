"""mission_entities.py (GD-64; 02 s16.3, R0 A-195 (5)): the rules of `entities` that need the defs and the baked map."""

from __future__ import annotations

import copy
import json
import tempfile
import unittest
from pathlib import Path

import helpers  # noqa: F401  (puts tools/ on the path)

import mission_entities
import validate_content

DEFS = {
    "ships": {"ships": [{"id": "dart"}]},
    "ground_units": {"ground_units": [{"id": "harvester"}]},
    "structures": {"structures": [{"id": "core", "pads": 1}, {"id": "refinery", "pads": 0}, {"id": "hangar", "launch_pad": True}]},
    "towers": {"towers": [{"id": "flak", "pads": 0}]},
}
MAP = {"nodes": [{"id": "ridge"}], "named_features": [{"id": "rim"}], "start_slots": [{"slot": 0}, {"slot": 1}]}
MISSION = {
    "map": "m", "teams": [[0], [1]], "rules": {"start_kit": [1]}, "objectives": [{"id": "o1"}],
    "entities": [
        {"tag": "base", "def": "core", "slot": 0, "place": {"slot": 0}},
        {"tag": "ship", "def": "dart", "slot": 0, "place": {"dock": "tag:base"}},
        {"def": "dart", "slot": 1, "place": {"dock": "shipyard"}, "after": "o1", "delay_s": 3},
        {"def": "dart", "slot": 1, "place": {"feature": "ridge", "alt_m": 300}, "at_s": 5},
        {"def": "harvester", "slot": 1, "place": {"feature": "rim", "bearing_deg": 0, "distance_m": 90}},
        {"tag": "ring", "place": {"lat": 1, "lon": 2, "alt_m": 0}}]}


class MissionEntitiesRules(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for stem, data in DEFS.items():
            self.put(f"{mission_entities.DEFS}/{stem}.json", data)
        self.put(f"{mission_entities.MAPS}/m/features.json", MAP)

    def put(self, rel: str, data: object) -> None:
        (self.root / rel).parent.mkdir(parents=True, exist_ok=True)
        (self.root / rel).write_text(json.dumps(data), encoding="utf-8")

    def errors(self, mission: object, root: Path | None = None) -> list[str]:
        rep = validate_content.Report()
        mission_entities.check(rep, root or self.root, "m.json", mission)
        return rep.errors

    def one(self, needle: str, entity: int | None = None, **fields: object) -> None:
        """Exactly one finding, with `needle`, after `fields` replace those of entry `entity` (None: a new entry)."""
        m = copy.deepcopy(MISSION)
        if entity is None:
            m["entities"].append(fields)
        else:
            m["entities"][entity].update(fields)
        got = self.errors(m)
        self.assertEqual(len(got), 1, got)
        self.assertIn(needle, got[0])

    def test_a_sound_mission_passes(self) -> None:
        self.assertEqual(self.errors(MISSION), [])
        self.assertEqual(self.errors({"map": "m", "teams": [[0, 1]], "rules": {"start_kit": None}, "objectives": []}), [])
        self.assertEqual(mission_entities.declared_tags(MISSION), {"base", "ship", "ring"})

    def test_defs_and_kinds(self) -> None:
        self.one("unknown entity def 'ghost'", 4, **{"def": "ghost"})
        self.one("on no team", 4, slot=5)
        self.one("either alt_m > 0 or dock", 3, place={"slot": 0})
        self.one("either alt_m > 0 or dock", 3, place={"slot": 0, "alt_m": 0})
        self.one("is not a ship", 4, place={"slot": 0, "alt_m": 50})

    def test_places_name_real_features_and_slots(self) -> None:
        self.one("unknown map feature 'nope'", 5, place={"feature": "nope"})
        self.one("no start slot 4", 5, place={"slot": 4})
        self.one("is a feature id", 5, tag="ridge")
        self.one("duplicate tag", 5, tag="ship")
        self.one("go together", 5, place={"slot": 0, "bearing_deg": 5})
        self.assertIn("no features.json", self.errors(dict(MISSION, map="other"))[0])

    def test_timing(self) -> None:
        self.one("unknown objective 'o9'", 2, after="o9")
        self.one("exclude each other", 2, at_s=4)
        self.one("needs after", 3, delay_s=1)

    def test_docks(self) -> None:
        self.one("names no earlier entry", 1, place={"dock": "tag:ring"})
        self.one("neither tag:<tag>", 1, place={"dock": "core"})
        self.one("belongs to another team", 2, place={"dock": "tag:base"})
        self.one("not a structure with a pad", tag="again", slot=0, place={"dock": "tag:ship"}, **{"def": "dart"})
        self.one("a place-only entry has no dock", tag="again", place={"dock": "tag:base"})
        m = copy.deepcopy(MISSION)
        m["entities"] += [{"tag": "late", "def": "hangar", "slot": 0, "place": {"slot": 0}, "at_s": 9},
                          {"def": "dart", "slot": 0, "place": {"dock": "tag:late"}}]
        self.assertIn("placed later", self.errors(m)[0])

    def test_every_slot_has_one_core(self) -> None:
        self.assertIn("slot 0 has 0 Cores", self.errors(dict(MISSION, entities=[]))[0])
        self.assertIn("slot 0 has 2 Cores", self.errors(dict(MISSION, rules={}))[0])
        self.assertIn("slot 7 is on no team", self.errors(dict(MISSION, rules={"start_kit": [1, 7]}))[0])
        m = copy.deepcopy(MISSION)
        m["entities"][0]["at_s"] = 5
        self.assertIn("before the first tick", self.errors(m)[0])

    def test_a_tree_without_defs_or_maps_skips_what_needs_them(self) -> None:
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(self.errors(MISSION, Path(empty)), [])


if __name__ == "__main__":
    unittest.main()
