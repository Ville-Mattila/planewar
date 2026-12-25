"""TA-34: tools/soak_report.py (the nightly soak log check)."""
import contextlib
import io
import json
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import soak_report  # noqa: E402

CONFIGS = Path(__file__).resolve().parents[2] / "godot" / "test" / "soak" / "configs"
RUN_ROW = {"type": "run", "ts": "2026-12-25T02:17:00+00:00", "sha": "abc", "runner": "r1", "seed": 3401, "ok": True,
           "stop": "minutes", "config": "standard", "caps_profile": "standard", "sim_ticks": 3600, "matches": 1,
           "wall_s": 40, "tick_us": {"p50": 1000, "p95": 2000, "p99": 3000, "max": 4000, "mean": 1000},
           "peak": {"player_units": 5, "player_structures": 7}, "cap": {"units": 80, "structures": 60}}
END_ROW = {"type": "match", "ended": True}
BAD_LOGS = [
    (lambda ls: ls[:-1], "no SOAK_END"),
    (lambda ls: ls[:-1] + ["SOAK_END ticks=3600 ok=0"], "ok=0"),
    (lambda ls: ls + ["SOAK_FAIL non-finite entity slot 3"], "non-finite"),
    (lambda ls: ls + ["SCRIPT ERROR: Invalid access"], "SCRIPT ERROR"),
    (lambda ls: ls + ["[ERROR] server: add_bot: bad slot 0"], "add_bot"),
    (lambda ls: ls + ["SOAK_CONFIG_ERROR no such config"], "no such config"),
    (lambda ls: [x for x in ls if not x.startswith("SOAK_MINUTE 2")], "SOAK_MINUTE lines"),
    (lambda ls: [x for x in ls if not x.startswith("SOAK_ROW")], "no run row"),
    (lambda ls: ls + ["SOAK_ROW {nope"], "not JSON"),
]


def good_log() -> list[str]:
    return ["SOAK_START config=standard",
            "SOAK_MINUTE 1 tick_p95_us=2 tick_max_us=3", "SOAK_MINUTE 2 tick_p95_us=2 tick_max_us=3",
            "SOAK_ROW " + json.dumps(RUN_ROW), "SOAK_END ticks=3600 ok=1"]


class SoakReport(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)

    def run_report(self, lines: list[str], minutes: int = 2) -> tuple[int, str, list[str]]:
        log = self.dir / "soak.log"
        log.write_text("\n".join(lines) + "\n", encoding="utf-8")
        out = self.dir / "results.jsonl"
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            code = soak_report.main([str(log), "--out", str(out), "--summary", str(self.dir / "s.md"),
                                     "--min-minutes", str(minutes)])
        return code, printed.getvalue(), out.read_text(encoding="utf-8").splitlines()

    def test_a_passing_log_appends_its_rows(self) -> None:
        code, printed, rows = self.run_report(good_log())
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(rows[0])["config"], "standard")
        self.assertIn("| standard | standard | 2 | 1 |", printed)
        code, _, rows = self.run_report(good_log())
        self.assertEqual((code, len(rows)), (0, 4), "run + perf row per call, appended, not overwritten")

    def test_a_bad_log_fails_with_file_and_line(self) -> None:
        for change, message in BAD_LOGS:
            with self.subTest(message):
                code, printed, _ = self.run_report(change(good_log()))
                self.assertEqual(code, 1)
                self.assertIn(message, printed)
                self.assertIn("soak.log:", printed)

    def test_a_short_run_fails(self) -> None:
        code, printed, _ = self.run_report(good_log(), minutes=30)
        self.assertEqual(code, 1)
        self.assertIn("need 30 sim-minutes", printed)

    def test_the_verdict_comes_first_and_repeated_errors_are_counted(self) -> None:
        noise = ["SCRIPT ERROR: again"] * 40
        code, printed, _ = self.run_report(noise + good_log() + ["SOAK_FAIL config=standard match=1 seed=3401: x"])
        errors = [x for x in printed.splitlines() if x.startswith("::error::")]
        self.assertEqual(code, 1)
        self.assertIn("SOAK_FAIL config=standard", errors[0])
        self.assertEqual(len(errors), 1 + soak_report.SHOWN + 1)
        self.assertIn("35 more error lines", errors[-1])

    def test_a_match_end_run_needs_an_ended_match_not_the_minutes(self) -> None:
        run = "SOAK_ROW " + json.dumps(dict(RUN_ROW, stop="match_end"))
        lines = [run if x.startswith("SOAK_ROW") else x for x in good_log()]
        code, printed, _ = self.run_report(lines, minutes=30)
        self.assertEqual(code, 1)
        self.assertIn("no match ended", printed)
        code, printed, _ = self.run_report(lines + ["SOAK_ROW " + json.dumps(END_ROW)], minutes=30)
        self.assertEqual(code, 0, printed)

    def test_the_perf_row_has_the_shape_perf_report_reads(self) -> None:
        # The reader is tools/perf_report.py of #344 (TA-32); until it is on main this copies its parse_row rules.
        _, _, rows = self.run_report(good_log())
        row = [json.loads(x) for x in rows if json.loads(x)["type"] == "perf"][0]
        self.assertEqual((row["scenario"], row["row"], row["runner"], row["sha"]), ("standard", "total", "r1", "abc"))
        self.assertEqual((row["p50"], row["p95"], row["p99"]), (1.0, 2.0, 3.0))
        self.assertIsNotNone(datetime.fromisoformat(row["ts"]).tzinfo)

    def test_the_three_caps_profiles_have_a_thirty_minute_config(self) -> None:
        for profile in ("standard", "reduced", "lite"):
            cfg = json.loads((CONFIGS / f"{profile}.json").read_text(encoding="utf-8"))
            self.assertEqual((cfg["name"], cfg["caps_profile"], cfg["minutes"]), (profile, profile, 30))


if __name__ == "__main__":
    unittest.main()
