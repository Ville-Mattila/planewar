"""TA-32 perf_report: an injected +25 % regression fails on a pinned runner, a hosted runner is only skipped,
a thin baseline is a notice, the same-job A/B fails above 25 %, and malformed input exits 2."""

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

_P = pathlib.Path(__file__).resolve().parents[1] / "perf_report.py"
_S = importlib.util.spec_from_file_location("perf_report", _P)
pr = importlib.util.module_from_spec(_S)
_S.loader.exec_module(pr)

T0 = datetime(2026, 12, 1, 3, 0, tzinfo=timezone.utc)
PINNED = "prod-sku-01"


def _row(runner: str, sha: str, day: int, p95: float, scenario: str = "perf_tick", row: str = "sim_total") -> dict:
    return {"sha": sha, "runner": runner, "scenario": scenario, "row": row, "p50": p95 / 2, "p95": p95,
            "p99": p95 * 1.1, "ts": (T0 + timedelta(days=day)).isoformat()}


def _write(lines: list[dict]) -> pathlib.Path:
    d = pathlib.Path(tempfile.mkdtemp(prefix="perf_report_"))
    p = d / "history.jsonl"
    p.write_text("".join(json.dumps(x) + "\n" for x in lines), encoding="utf-8")
    return p


def _history(runner: str, head_p95: float) -> list[dict]:
    rows = [_row(runner, f"base{d}", d, 10.0) for d in range(-7, 0)]
    rows.append(_row(runner, "head", 0, head_p95))
    return rows


def _run(argv: list[str]) -> tuple[int, str]:
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
        code = pr.main(argv)
    return code, out.getvalue()


class PerfReportCheckTest(unittest.TestCase):
    def test_injected_plus_25_percent_on_pinned_runner_fails(self) -> None:
        path = _write(_history(PINNED, 12.5))
        code, out = _run(["check", str(path), "--head-sha", "head", "--pinned", PINNED])
        self.assertEqual(code, 1)
        self.assertIn("FAIL", out)

    def test_plus_5_percent_on_pinned_runner_passes(self) -> None:
        path = _write(_history(PINNED, 10.5))
        code, out = _run(["check", str(path), "--head-sha", "head", "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertIn("PASS", out)
        self.assertNotIn("FAIL", out)

    def test_non_pinned_runner_is_skipped_never_failed(self) -> None:
        path = _write(_history("ubuntu-hosted", 12.5))
        code, out = _run(["check", str(path), "--head-sha", "head", "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertIn("SKIP ubuntu-hosted", out)
        self.assertNotIn("FAIL", out)

    def test_env_pinned_list_is_used_when_no_flag(self) -> None:
        path = _write(_history(PINNED, 12.5))
        old = os.environ.get(pr.PINNED_ENV)
        os.environ[pr.PINNED_ENV] = f"other,{PINNED}"
        try:
            code, _ = _run(["check", str(path), "--head-sha", "head"])
        finally:
            if old is None:
                os.environ.pop(pr.PINNED_ENV, None)
            else:
                os.environ[pr.PINNED_ENV] = old
        self.assertEqual(code, 1)

    def test_thin_baseline_is_a_notice_not_a_failure(self) -> None:
        rows = [_row(PINNED, "base-1", -1, 10.0), _row(PINNED, "head", 0, 40.0)]
        code, out = _run(["check", str(_write(rows)), "--head-sha", "head", "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertIn("NOTICE", out)

    def test_baseline_outside_seven_days_is_ignored(self) -> None:
        rows = [_row(PINNED, f"old{d}", d, 10.0) for d in range(-30, -20)]
        rows += [_row(PINNED, "head", 0, 40.0)]
        code, out = _run(["check", str(_write(rows)), "--head-sha", "head", "--pinned", PINNED])
        self.assertEqual(code, 0)
        self.assertIn("NOTICE", out)

    def test_malformed_line_exits_two(self) -> None:
        p = pathlib.Path(tempfile.mkdtemp(prefix="perf_report_")) / "bad.jsonl"
        p.write_text("{not json\n", encoding="utf-8")
        code, _ = _run(["check", str(p), "--pinned", PINNED])
        self.assertEqual(code, 2)

    def test_missing_file_exits_two(self) -> None:
        code, _ = _run(["check", str(pathlib.Path("does-not-exist.jsonl"))])
        self.assertEqual(code, 2)


class PerfReportAbTest(unittest.TestCase):
    def test_same_job_plus_25_percent_fails(self) -> None:
        base = _write([_row("ubuntu-hosted", "base", 0, 10.0)])
        head = _write([_row("ubuntu-hosted", "head", 0, 12.5)])
        code, out = _run(["ab", str(base), str(head)])
        self.assertEqual(code, 1)
        self.assertIn("FAIL", out)

    def test_same_job_within_25_percent_passes(self) -> None:
        base = _write([_row("ubuntu-hosted", "base", 0, 10.0)])
        head = _write([_row("ubuntu-hosted", "head", 0, 12.4)])
        code, _ = _run(["ab", str(base), str(head)])
        self.assertEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
