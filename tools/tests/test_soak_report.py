"""TA-34: tools/soak_report.py (the nightly soak log check)."""
import contextlib
import io
import json
import re
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import perf_report  # noqa: E402
import soak_report  # noqa: E402

CONFIGS = Path(__file__).resolve().parents[2] / "godot" / "test" / "soak" / "configs"
RUN_ROW = {"type": "run", "ts": "2026-12-25T02:17:00+00:00", "sha": "abc", "runner": "r1", "seed": 3401, "ok": True,
           "stop": "minutes", "config": "standard", "caps_profile": "standard", "sim_ticks": 3600, "matches": 1,
           "wall_s": 40, "tick_us": {"p50": 1000, "p95": 2000, "p99": 3000, "max": 4000, "mean": 1000},
           "peak": {"player_units": 5, "player_structures": 7}, "cap": {"units": 80, "structures": 60}}
BAL = {f"BAL-{n:02d}": 1 for n in range(1, 35)}
END_ROW = {"type": "match", "match": 1, "ended": True, "ticks": 3600, "bal": BAL, "bal_null": {}}
BAD_LOGS = [
    (lambda ls: ls[:-1], "no SOAK_END"),
    (lambda ls: ls[:-1] + ["SOAK_END ticks=3600 ok=0"], "ok=0"),
    (lambda ls: ls + ["SOAK_FAIL non-finite entity slot 3"], "non-finite"),
    (lambda ls: ls + ["SCRIPT ERROR: Invalid access"], "SCRIPT ERROR"),
    (lambda ls: ls + ["[ERROR] server: add_bot: bad slot 0"], "add_bot"),
    (lambda ls: ls + ["SOAK_CONFIG_ERROR no such config"], "no such config"),
    (lambda ls: ls + ["ERROR: Condition \"p_index < 0\" is true."], "p_index"),
    (lambda ls: ls + ["USER ERROR: push_error text"], "push_error text"),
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

    def test_the_rows_of_a_match_with_errors_are_not_ok(self) -> None:
        match = "SOAK_ROW " + json.dumps(dict(END_ROW, ok=True))
        lines = good_log()
        lines[3:3] = [match, "SCRIPT ERROR: in match 2", match.replace('"match": 1', '"match": 2'), match.replace(
            '"match": 1', '"match": 3')]
        code, _, out = self.run_report(lines)
        self.assertEqual(code, 1)
        rows = [json.loads(x) for x in out]
        self.assertEqual([r["ok"] for r in rows if r["type"] == "match"], [True, False, True])
        self.assertEqual([r["ok"] for r in rows if r["type"] == "run"], [False])
        self.assertEqual([r for r in rows if r["type"] == "perf"], [])

    def test_a_perf_row_names_its_seed_and_match(self) -> None:
        lines = [x.replace('"seed": 3401', '"seed": 3406, "match": 3') for x in good_log()]
        _, _, out = self.run_report(lines)
        perf = [json.loads(x) for x in out if '"type": "perf"' in x]
        self.assertEqual([(r["seed"], r["match"]) for r in perf], [(3406, 3)])

    def test_a_match_end_run_needs_an_ended_match_not_the_minutes(self) -> None:
        run = "SOAK_ROW " + json.dumps(dict(RUN_ROW, stop="match_end"))
        lines = [run if x.startswith("SOAK_ROW") else x for x in good_log()]
        code, printed, _ = self.run_report(lines, minutes=30)
        self.assertEqual(code, 1)
        self.assertIn("no match ended", printed)
        code, printed, _ = self.run_report(lines + ["SOAK_ROW " + json.dumps(END_ROW)], minutes=30)
        self.assertEqual(code, 0, printed)

    def test_a_match_row_needs_every_bal_field_and_a_reason_per_null(self) -> None:
        cases = [
            ({"bal": {k: v for k, v in BAL.items() if k != "BAL-17"}}, "bal is missing BAL-17"),
            ({"bal": dict(BAL, **{"BAL-35": 1})}, "unknown ids BAL-35"),
            ({"bal": dict(BAL, **{"BAL-04": None})}, "null without a reason: BAL-04"),
            ({"bal_null": {"BAL-05": "why"}}, "a reason on a measured field: BAL-05"),
            ({"bal": None}, "without bal / bal_null"),
        ]
        for change, message in cases:
            with self.subTest(message):
                code, printed, _ = self.run_report(good_log() + ["SOAK_ROW " + json.dumps(dict(END_ROW, **change))])
                self.assertEqual(code, 1)
                self.assertIn(message, printed)
                self.assertIn("soak.log:6:", printed)
        nulled = dict(END_ROW, bal=dict(BAL, **{"BAL-04": None}), bal_null={"BAL-04": "no contact"})
        code, printed, _ = self.run_report(good_log() + ["SOAK_ROW " + json.dumps(nulled)])
        self.assertEqual(code, 0, printed)

    def test_a_balance_run_needs_its_planned_matches(self) -> None:
        def log(matches: list[dict], **run) -> list[str]:
            row = "SOAK_ROW " + json.dumps(dict(RUN_ROW, matches_planned=2, match_limit_ticks=1800, **run))
            lines = [row if x.startswith("SOAK_ROW") else x for x in good_log()]
            return lines + ["SOAK_ROW " + json.dumps(m) for m in matches]

        cut = dict(END_ROW, ended=False, ticks=1800)
        code, printed, _ = self.run_report(log([END_ROW, cut]), minutes=30)
        self.assertEqual(code, 0, printed)
        code, printed, _ = self.run_report(log([END_ROW]), minutes=30)
        self.assertIn("1 match rows, 2 planned", printed)
        code, printed, _ = self.run_report(log([END_ROW, dict(cut, ticks=900)]), minutes=30)
        self.assertIn("neither ended nor ran its length", printed)
        code, printed, _ = self.run_report(log([END_ROW, cut], stop="match_end"), minutes=30)
        self.assertEqual(code, 1)
        self.assertIn("neither ended nor ran its length", printed)

    def test_every_02_balance_config_exists(self) -> None:
        nightly = {"soak_a": 6, "soak_b": 6, "soak_c": 9, "soak_d": 3, "soak_e": 3, "soak_f": 2,
                   "soak_f_commander_only": 2}
        for name, matches in nightly.items():
            cfg = json.loads((CONFIGS / f"{name}.json").read_text(encoding="utf-8"))
            self.assertEqual((cfg["name"], cfg["matches"]), (name, matches))
        workflow = (CONFIGS.parents[3] / ".github" / "workflows" / "nightly.yml").read_text(encoding="utf-8")
        shards = re.findall(r"config: (\w+), first: (\d+), count: (\d+)", workflow)
        for name, matches in nightly.items():
            got = sorted(i for c, f, n in shards if c == name for i in range(int(f), int(f) + int(n)))
            self.assertEqual(got, [] if name == "soak_c" else list(range(matches)), name)

    def test_perf_report_reads_the_perf_row(self) -> None:
        # tools/perf_report.py (TA-32) is the reader of 03 s12.1 rows; match and run rows are not its rows.
        self.run_report(good_log())
        loaded = perf_report.load_rows(self.dir / "results.jsonl")
        self.assertEqual(loaded.skipped, 1, loaded.first_skip)
        self.assertEqual(len(loaded.rows), 1)
        row = loaded.rows[0]
        self.assertEqual((row.key, row.runner, row.sha, row.value), (("standard", "total"), "r1", "abc", 2.0))
        self.assertIsNotNone(row.ts)

    def test_the_three_caps_profiles_have_a_thirty_minute_config(self) -> None:
        for profile in ("standard", "reduced", "lite"):
            cfg = json.loads((CONFIGS / f"{profile}.json").read_text(encoding="utf-8"))
            self.assertEqual((cfg["name"], cfg["caps_profile"], cfg["minutes"]), (profile, profile, 30))


if __name__ == "__main__":
    unittest.main()
