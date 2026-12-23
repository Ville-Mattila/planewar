"""NET-22 (R0 A-181): match_config.schema.json checks bot difficulty against the bot_profiles.json tier ids."""

import json
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
USER = "3f2b8c1e-9a4d-4e6f-8b21-5c7d9e0a1b2c"
sys.path.insert(0, str(REPO / "tools"))

from schemalite import SchemaStore, Validator, check_schema


def config(**over):
    base = {"mode": "pvp_1v1", "map_id": "cradle", "team_count": 2, "slots": [0, 2], "caps_profile": "standard",
            "core_exposure_s": 1200, "hard_end_s": 1800, "join_window_s": 60, "load_timeout_s": 60,
            "countdown_s": 5, "reconnect_grace_s": 120, "adjutant_policy": "economy", "bot_tier": "normal"}
    base.update(over)
    return base


class MatchConfigSchema(unittest.TestCase):
    def setUp(self):
        self.store = SchemaStore(REPO / "tools/schemas")
        self.schema = self.store.load("match_config.schema.json")

    def errors(self, data):
        return Validator(self.store).validate(data, self.schema, "match_config.schema.json")

    def test_schema_is_well_formed_and_accepts_a_full_config(self):
        self.assertEqual(check_schema(self.store, "match_config.schema.json"), [])
        self.assertEqual(self.errors(config(players=[{"slot": 0, "team": 0, "doctrine": 255, "user_id": USER}])), [])
        self.assertEqual(self.errors(config(core_exposure_s=None, hard_end_s=None)), [])

    def test_the_shared_cases_are_accepted_and_refused_like_by_the_parser(self):
        cases = json.loads((REPO / "godot/test/net/server/fixtures/match_config_cases.json").read_text(encoding="utf-8"))
        for row in cases["good"]:
            self.assertEqual(self.errors({**cases["base"], **row["set"]}), [], row["name"])
        for row in cases["bad"]:
            self.assertTrue(self.errors({**cases["base"], **row["set"]}), row["name"])

    def test_bot_tier_enum_is_the_bot_profiles_tier_ids(self):
        rows = json.loads((REPO / "godot/content/defs/bot_profiles.json").read_text(encoding="utf-8"))
        ids = [r["id"] for r in rows["bot_profiles"] if not r["id"].startswith("adjutant_")]
        self.assertEqual(sorted(self.schema["properties"]["bot_tier"]["enum"]), sorted(ids))
        self.assertTrue(self.errors(config(bot_tier="insane")))
        self.assertTrue(self.errors(config(bot_tier="adjutant_economy")))


if __name__ == "__main__":
    unittest.main()
