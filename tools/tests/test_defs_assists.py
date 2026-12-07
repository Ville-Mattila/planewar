"""UX-08 spot values: godot/content/defs/assists.json against 06 s3.6 and the UX-07 consts (Architect ruling PR #249).

Schema conformance is validate_content.py's job; these tests pin the values a balance change would move and the
content-hash scope (R0 C2-34: assists.json inside, content/ui outside).
"""

from __future__ import annotations

import json
import unittest

from helpers import TOOLS

import content_hash as ch  # noqa: E402  (helpers puts tools/ on sys.path)

ASSISTS = TOOLS.parent / "godot" / "content" / "defs" / "assists.json"


class AssistSpotValues(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.data = json.loads(ASSISTS.read_text(encoding="utf-8"))

    def test_aim_assist_deg_per_tier(self) -> None:
        self.assertEqual(self.data["aim_assist_deg"], {"RAW": 0, "STANDARD": 3, "FULL": 6})

    def test_aim_assist_k_per_tier(self) -> None:
        self.assertEqual(self.data["aim_assist_k"], {"RAW": 0, "STANDARD": 0.25, "FULL": 0.4})

    def test_aim_scalars(self) -> None:
        self.assertEqual(self.data["aim_range_m"], 800)
        self.assertEqual(self.data["aim_hold_s"], 0.5)
        self.assertEqual(self.data["aim_oppose"], 0.5)

    def test_auto_level_and_trim(self) -> None:
        self.assertEqual(self.data["level_delay_s"], 0.25)
        self.assertEqual(self.data["theta_trim_deg"], 4)
        self.assertEqual(self.data["theta_trim_overrides_deg"], {})

    def test_auto_throttle_gains(self) -> None:
        self.assertEqual(self.data["throttle_gain_mps"], 15)
        self.assertEqual(self.data["throttle_brake_mps"], 25)

    def test_bomb_release_is_full_tier_radius_15(self) -> None:
        self.assertEqual(self.data["bomb_release_assist"], {"radius_m": 15, "tier": "FULL"})

    def test_cruise_gains(self) -> None:
        self.assertEqual(
            self.data["cruise"],
            {
                "heading_gain": 1.0,
                "max_bank_deg": 30,
                "alt_gain_deg_per_m": 0.1,
                "max_climb_deg": 15,
                "yaw_span_deg": 10,
                "yaw_coord": 0.3,
            },
        )


class AssistsHashScope(unittest.TestCase):
    def test_assists_json_is_inside_the_content_hash(self) -> None:
        self.assertIn("assists.json", ch.included_names(["assists.json"]))

    def test_hash_changes_when_an_assist_number_changes(self) -> None:
        text = ASSISTS.read_text(encoding="utf-8")
        changed = text.replace('"aim_range_m": 800', '"aim_range_m": 801')
        self.assertNotEqual(text, changed)
        self.assertNotEqual(ch.hash_texts({"assists.json": text}), ch.hash_texts({"assists.json": changed}))


if __name__ == "__main__":
    unittest.main()
