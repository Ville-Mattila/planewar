"""AI-28 (R0 C2-13, A-182, A-184): `check_profiles` holds the bot_profiles tier rows to bot_promises.json and the session
blocks (`perception.<tier>`, `opening_book`, `military`) to the tier rows; one failing fixture per mirrored key. Rosters are
not compared across tiers (R0 B.8 A-5: one roster per tier)."""
from __future__ import annotations

import copy
import json
import unittest
from typing import Any

from helpers import TOOLS

import validate_content

DEFS = TOOLS.parent / "godot" / "content" / "defs"
TIERS = ("easy", "normal", "hard", "brutal")


def real() -> dict[str, Any]:
    return {"bot_profiles": json.loads((DEFS / "bot_profiles.json").read_text(encoding="utf-8")),
            "bot_promises": json.loads((DEFS / "bot_promises.json").read_text(encoding="utf-8"))}


def findings(defs: dict[str, Any]) -> list[str]:
    rep = validate_content.Report()
    validate_content.check_profiles(rep, 30, defs)
    return rep.errors


class ProfileMirrors(unittest.TestCase):
    def setUp(self) -> None:
        self.defs = real()
        self.top = self.defs["bot_profiles"]

    def row(self, tier: str) -> dict[str, Any]:
        return next(p for p in self.top["bot_profiles"] if p["id"] == tier)

    def assert_one(self, mirror: str, authority: str) -> None:
        errs = findings(self.defs)
        self.assertEqual(len(errs), 1, errs)
        self.assertIn(mirror, errs[0])
        self.assertIn(authority, errs[0])

    def test_the_shipped_file_is_clean_and_has_the_four_tier_rows(self) -> None:
        self.assertEqual(findings(self.defs), [])
        self.assertEqual([p["id"] for p in self.top["bot_profiles"][:4]], list(TIERS))

    def test_cadence_and_rate_must_equal_the_promise(self) -> None:
        for field in ("think_period_ticks", "reaction_delay_s", "max_commands_per_min"):
            with self.subTest(field):
                d = copy.deepcopy(self.defs)
                next(p for p in d["bot_profiles"]["bot_profiles"] if p["id"] == "hard")[field] += 1
                errs = findings(d)   # reaction_delay_s also breaks the A-182 perception mirror: the promise finding comes first
                self.assertEqual(len(errs), 2 if field == "reaction_delay_s" else 1, errs)
                self.assertIn(f"/{field}", errs[0])
                self.assertIn("promise 'hard'", errs[0])

    def test_perception_tier_row_must_equal_the_profile_row(self) -> None:
        for tier in TIERS:
            n = [p["id"] for p in self.top["bot_profiles"]].index(tier)
            for key, other in (("vision", "own" if self.row(tier)["vision"] == "team" else "team"), ("ghost_memory_s", 999), ("reaction_delay_s", 99)):
                with self.subTest(tier=tier, key=key):
                    saved = self.top["perception"][tier][key]
                    self.top["perception"][tier][key] = other
                    self.assert_one(f"/perception/{tier}/{key}", f"/bot_profiles/{n}/{key}")
                    self.top["perception"][tier][key] = saved

    def test_perception_team_row_is_not_checked(self) -> None:
        self.top["perception"]["team"]["ghost_memory_s"] = 1
        self.assertEqual(findings(self.defs), [])

    def test_opening_book_cmds_per_think_must_equal_the_row_of_its_tier(self) -> None:
        for i, tier in enumerate(TIERS):
            with self.subTest(tier):
                saved = self.top["opening_book"]["cmds_per_think"][i]
                self.top["opening_book"]["cmds_per_think"][i] = saved + 1
                n = [p["id"] for p in self.top["bot_profiles"]].index(tier)
                self.assert_one(f"/opening_book/cmds_per_think/{i}", f"/bot_profiles/{n}/max_commands_per_think")
                self.top["opening_book"]["cmds_per_think"][i] = saved

    def test_opening_book_lock_s_must_equal_every_tier_row(self) -> None:
        for tier in TIERS:
            with self.subTest(tier):
                row = self.row(tier)
                row["human_order_lock_s"] += 5
                n = [p["id"] for p in self.top["bot_profiles"]].index(tier)
                self.assert_one("/opening_book/lock_s", f"/bot_profiles/{n}/human_order_lock_s")
                row["human_order_lock_s"] -= 5

    def test_military_arrays_must_equal_the_row_of_their_tier(self) -> None:
        for key in ("raid_period_s", "siege_period_s", "concurrent_squads"):
            for i, tier in enumerate(TIERS):
                with self.subTest(key=key, tier=tier):
                    saved = self.top["military"][key][i]
                    self.top["military"][key][i] = saved + 1
                    n = [p["id"] for p in self.top["bot_profiles"]].index(tier)
                    self.assert_one(f"/military/{key}/{i}", f"/bot_profiles/{n}/{key}")
                    self.top["military"][key][i] = saved

    def test_rosters_may_differ_between_tiers(self) -> None:
        self.assertNotEqual(self.row("easy")["rosters"], self.row("brutal")["rosters"])
        self.assertEqual(findings(self.defs), [])


if __name__ == "__main__":
    unittest.main()
