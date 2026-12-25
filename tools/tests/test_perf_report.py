"""TA-32 perf_report: one test per rule (each removable rule must fail a test), the real writer rows, and the
nightly perf-pinned row shape. Fixtures under tools/tests/fixtures/perf/ are real output, not hand-made numbers."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import tempfile
import unittest
from datetime import datetime, timedelta, timezone

ROOT = pathlib.Path(__file__).resolve().parents[1]
FIX = ROOT / "tests" / "fixtures" / "perf"
_P = ROOT / "perf_report.py"
_S = importlib.util.spec_from_file_location("perf_report", _P)
pr = importlib.util.module_from_spec(_S)
_S.loader.exec_module(pr)

T0 = datetime(2026, 12, 1, 3, 0, tzinfo=timezone.utc)
PINNED = "prod-sku-01"


def _row(runner: str, sha: str, day: float, p95: float, scenario: str = "perf_tick", row: str = "sim_total") -> dict:
    return {"sha": sha, "runner": runner, "scenario": scenario, "row": row, "p50": p95 / 2, "p95": p95,
            "p99": p95 * 1.1, "ts": (T0 + timedelta(days=day)).isoformat()}


def _write(lines: list[dict | str]) -> pathlib.Path:
    d = pathlib.Path(tempfile.mkdtemp(prefix="perf_report_"))
    p = d / "history.jsonl"
    p.write_text("".join((x if isinstance(x, str) else json.dumps(x)) + "\n" for x in lines), encoding="utf-8")
    return p


def _baseline(runner: str, value: float, days: list[float]) -> list[dict]:
    return [_row(runner, f"night{i}", d, value) for i, d in enumerate(days)]


def _run(argv: list[str]) -> tuple[int, str]:
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
        code = pr.main(argv)
    return code, out.getvalue()


def _check(rows: list[dict], *extra: str) -> tuple[int, str]:
    return _run(["check", str(_write(rows)), "--pinned", PINNED, *extra])


SEVEN = [-1, -2, -3, -4, -5, -6, -6.5]


class ThresholdAndMedianTest(unittest.TestCase):
    def test_twenty_percent_threshold_fails_above_and_passes_below(self) -> None:
        code, out = _check(_baseline(PINNED, 10.0, SEVEN) + [_row(PINNED, "head", 0, 12.1)], "--head-sha", "head")
        self.assertEqual(code, 1, out)                       # +21 %
        code, out = _check(_baseline(PINNED, 10.0, SEVEN) + [_row(PINNED, "head", 0, 11.9)], "--head-sha", "head")
        self.assertEqual(code, 0, out)                       # +19 %

    def test_exactly_twenty_percent_is_not_above(self) -> None:
        code, out = _check(_baseline(PINNED, 10.0, SEVEN) + [_row(PINNED, "head", 0, 12.0)], "--head-sha", "head")
        self.assertEqual(code, 0, out)

    def test_median_not_mean(self) -> None:
        # median 10 (limit 12.0): 12.5 fails. A mean (about 25.7) would pass it.
        base = _baseline(PINNED, 10.0, SEVEN[:6]) + [_row(PINNED, "outlier", -0.5, 100.0)]
        code, out = _check(base + [_row(PINNED, "head", 0, 12.5)], "--head-sha", "head")
        self.assertEqual(code, 1, out)

    def test_zero_median_zero_head_passes(self) -> None:
        code, out = _check(_baseline(PINNED, 0.0, SEVEN) + [_row(PINNED, "head", 0, 0.0)], "--head-sha", "head")
        self.assertEqual(code, 0, out)


class WindowAndBaselineTest(unittest.TestCase):
    def test_baseline_older_than_seven_days_is_excluded(self) -> None:
        # three 10 ms rows inside the window, four 100 ms rows at -8 days: only the window counts
        rows = _baseline(PINNED, 10.0, [-1, -2, -3]) + _baseline(PINNED, 100.0, [-8, -8.5, -9, -10])
        code, out = _check(rows + [_row(PINNED, "head", 0, 12.5)], "--head-sha", "head")
        self.assertEqual(code, 1, out)

    def test_baseline_inside_seven_days_is_counted(self) -> None:
        # four 100 ms rows at -5 days must count: median 100, so 12.5 passes
        rows = _baseline(PINNED, 10.0, [-1, -2, -3]) + _baseline(PINNED, 100.0, [-5, -5.5, -6, -6.5])
        code, out = _check(rows + [_row(PINNED, "head", 0, 12.5)], "--head-sha", "head")
        self.assertEqual(code, 0, out)

    def test_minimum_baseline_of_three(self) -> None:
        rows = _baseline(PINNED, 10.0, [-1, -2]) + [_row(PINNED, "head", 0, 40.0)]
        code, out = _check(rows, "--head-sha", "head")
        self.assertEqual(code, 0, out)
        self.assertIn("NOTICE", out)
        self.assertNotIn("FAIL", out)


class TsOrderAndExclusionTest(unittest.TestCase):
    def test_head_is_latest_ts_not_last_line(self) -> None:
        head = _row(PINNED, "newest", 0, 12.5)
        old = _row(PINNED, "oldest", -6, 10.0)
        rows = [head] + _baseline(PINNED, 10.0, [-1, -2, -3]) + [old]     # newest written first
        code, out = _check(rows)
        self.assertEqual(code, 1, out)

    def test_unchanged_sha_is_still_gated(self) -> None:
        # nightlies on one sha: the earlier nights are baseline; only the judged (latest) row is excluded
        rows = [_row(PINNED, "same", d, 10.0) for d in (-3, -2, -1)] + [_row(PINNED, "same", 0, 12.5)]
        code, out = _check(rows)
        self.assertEqual(code, 1, out)
        self.assertNotIn("NOTICE", out)


class AbThresholdTest(unittest.TestCase):
    def _ab(self, base_v: float, head_v: float) -> tuple[int, str]:
        b = _write([_row("ubuntu-hosted", "base", 0, base_v)])
        h = _write([_row("ubuntu-hosted", "head", 0, head_v)])
        return _run(["ab", str(b), str(h)])

    def test_twenty_five_percent_fails_above(self) -> None:
        code, out = self._ab(10.0, 12.6)
        self.assertEqual(code, 1, out)

    def test_just_under_twenty_five_percent_passes(self) -> None:
        code, out = self._ab(10.0, 12.45)
        self.assertEqual(code, 0, out)

    def test_exactly_twenty_five_percent_is_not_above(self) -> None:
        code, out = self._ab(10.0, 12.5)
        self.assertEqual(code, 0, out)


class RunsAndSkipsTest(unittest.TestCase):
    def test_non_pinned_runner_is_skipped_never_failed(self) -> None:
        rows = _baseline("ubuntu-hosted", 10.0, SEVEN) + [_row("ubuntu-hosted", "head", 0, 12.5)]
        code, out = _check(rows, "--head-sha", "head")
        self.assertEqual(code, 0, out)
        self.assertIn("SKIP ubuntu-hosted", out)

    def test_empty_pinned_list_says_nothing_was_gated(self) -> None:
        old = os.environ.pop(pr.PINNED_ENV, None)
        try:
            rows = _baseline(PINNED, 10.0, SEVEN) + [_row(PINNED, "head", 0, 12.5)]
            code, out = _run(["check", str(_write(rows))])
        finally:
            if old is not None:
                os.environ[pr.PINNED_ENV] = old
        self.assertEqual(code, 0)
        self.assertIn("0 keys gated", out)
        self.assertIn("SUMMARY check: 0 key(s) gated, nothing judged", out)
        self.assertNotIn("no regression", out)

    def test_env_pinned_list_is_used_when_no_flag(self) -> None:
        old = os.environ.get(pr.PINNED_ENV)
        os.environ[pr.PINNED_ENV] = f"other,{PINNED}"
        try:
            rows = _baseline(PINNED, 10.0, SEVEN) + [_row(PINNED, "head", 0, 12.5)]
            code, _ = _run(["check", str(_write(rows))])
        finally:
            if old is None:
                os.environ.pop(pr.PINNED_ENV, None)
            else:
                os.environ[pr.PINNED_ENV] = old
        self.assertEqual(code, 1)


class ReadingRealRowsTest(unittest.TestCase):
    def test_nightly_perf_pinned_row_is_skipped_with_one_notice(self) -> None:
        code, out = _run(["check", str(FIX / "nightly_perf_pinned_row.jsonl"), "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertEqual(out.count("NOTICE"), 1, out)           # exactly one counted notice
        self.assertIn("skipped 1 row(s)", out)

    def test_real_bench_snapshot_rows_parse_and_are_dated(self) -> None:
        loaded = pr.load_rows(FIX / "bench_snapshot_real_rows.jsonl")
        self.assertEqual(loaded.skipped, 0, loaded.first_skip)
        self.assertEqual(len(loaded.rows), 2)
        self.assertEqual({r.key[0] for r in loaded.rows},
                         {"bench_snapshot_canonical_8c", "bench_snapshot_interest_8c"})
        self.assertTrue(all(r.ts is not None for r in loaded.rows))

    def test_real_rows_run_through_check_with_a_real_baseline(self) -> None:
        # the real writer row is the head; seven dated earlier rows at its p95 form the baseline
        real = (FIX / "bench_snapshot_real_rows.jsonl").read_text(encoding="utf-8").splitlines()
        head = json.loads(real[0])
        head["runner"] = "local"
        base = [dict(head, ts=(datetime.fromisoformat(head["ts"].replace("Z", "+00:00"))
                               - timedelta(days=d)).isoformat(), sha=f"night{d}", p95=head["p95"]) for d in range(1, 8)]
        code, out = _run(["check", str(_write(base + [head])), "--pinned", "local"])
        self.assertEqual(code, 0, out)
        self.assertIn("PASS local bench_snapshot_canonical_8c", out)
        self.assertIn("SUMMARY check: 1 key(s) gated, no regression", out)

    def test_undated_and_garbage_rows_never_exit_two(self) -> None:
        rows: list[dict | str] = ["{not json", '["list"]', {"sha": "x", "runner": PINNED, "scenario": "s", "row": "r",
                                                             "p95": 1.0}]
        code, out = _run(["check", str(_write(rows)), "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertEqual(out.count("skipped 3 row(s)"), 1, out)

    def test_missing_file_exits_two(self) -> None:
        code, _ = _run(["check", str(pathlib.Path("does-not-exist.jsonl"))])
        self.assertEqual(code, 2)


class AbWiringTest(unittest.TestCase):
    def test_same_job_regression_fails_and_summary_counts(self) -> None:
        b = _write([_row("ubuntu-hosted", "base", 0, 10.0)])
        h = _write([_row("ubuntu-hosted", "head", 0, 12.6)])
        code, out = _run(["ab", str(b), str(h)])
        self.assertEqual(code, 1)
        self.assertIn("SUMMARY ab: 1 key(s) compared", out)

    def test_no_common_keys_says_nothing_judged(self) -> None:
        b = _write([_row("ubuntu-hosted", "base", 0, 10.0)])
        h = _write([_row("ubuntu-hosted", "head", 0, 12.6, row="other")])
        code, out = _run(["ab", str(b), str(h)])
        self.assertEqual(code, 0)
        self.assertIn("SUMMARY ab: 0 key(s) compared, nothing judged", out)
        self.assertNotIn("no regression", out)


if __name__ == "__main__":
    unittest.main()
