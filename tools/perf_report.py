#!/usr/bin/env python3
"""perf_report.py: gate on perf/history.jsonl rows (03 s12.1, 03 s4.4, ADR-11; R0 C1-11; TA-32). Stdlib only.

Row shape (03 s14): {sha, runner, scenario, row, p50, p95, p99} plus `ts` (ISO-8601 with offset, required for the
baseline window; a row without `ts` is never a baseline row) and any extra fields (ignored).

Two gates:
  check  Absolute nightly gate, pinned runners only. For each (runner, scenario, row) on a pinned runner the head row
         p95 is compared with the median p95 of the same key on the same runner over the 7 days before it. A rise of
         --threshold or more (default 20 %) fails. Rows from any runner not in --pinned (or PERF_PINNED_RUNNERS) are
         SKIPPED, never failed: hosted runners do not gate absolute times. A baseline with fewer than --min-baseline
         rows is a NOTICE, not a failure.
  ab     Same-job base-vs-head A/B (hosted runners, correctness-grade): for each key present in both files the last
         row's p95 of head must stay below base + --threshold (default 25 %); a rise of 25 % fails. Valid on any runner.

Usage:  python tools/perf_report.py check HISTORY [--head-sha SHA] [--pinned RUNNER ...] [--threshold 0.20]
        python tools/perf_report.py ab BASE.jsonl HEAD.jsonl [--threshold 0.25]
Exit:   0 ok (SKIP/NOTICE lines allowed), 1 regression ("FAIL ..." lines), 2 usage or malformed input.
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
from typing import NamedTuple
from datetime import datetime, timedelta
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DEFAULT_CHECK_THRESHOLD = 0.20
DEFAULT_AB_THRESHOLD = 0.25
WINDOW = timedelta(days=7)
MIN_BASELINE = 3
METRIC = "p95"
PINNED_ENV = "PERF_PINNED_RUNNERS"


class UsageError(Exception):
    """Malformed input or bad arguments: exit 2."""


class Row(NamedTuple):
    sha: str
    runner: str
    key: tuple[str, str]  # (scenario, row)
    ts: datetime | None
    value: float


def _parse_ts(text: str, where: str) -> datetime:
    try:
        ts = datetime.fromisoformat(text)
    except ValueError as exc:
        raise UsageError(f"{where}: bad ts {text!r}") from exc
    if ts.tzinfo is None:
        raise UsageError(f"{where}: ts needs a UTC offset")
    return ts


def load_rows(path: Path) -> list[Row]:
    if not path.is_file():
        raise UsageError(f"{path}: no such file")
    rows: list[Row] = []
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        where = f"{path}:{n}"
        try:
            obj = json.loads(line)
        except json.JSONDecodeError as exc:
            raise UsageError(f"{where}: invalid JSON ({exc.msg})") from exc
        if not isinstance(obj, dict):
            raise UsageError(f"{where}: row is not an object")
        try:
            value = float(obj[METRIC])
            key = (str(obj["scenario"]), str(obj["row"]))
            sha = str(obj["sha"])
            runner = str(obj["runner"])
        except (KeyError, TypeError, ValueError) as exc:
            raise UsageError(f"{where}: missing or bad field {exc}") from exc
        ts_text = obj.get("ts")
        ts = _parse_ts(str(ts_text), where) if ts_text else None
        rows.append(Row(sha, runner, key, ts, value))
    return rows


def _ts_of(r: Row) -> datetime:
    if r.ts is None:
        raise UsageError(f"{r.sha}: row without ts")
    return r.ts


def pinned_runners(cli: list[str] | None) -> set[str]:
    if cli:
        return set(cli)
    env = os.environ.get(PINNED_ENV, "")
    return {r.strip() for r in env.split(",") if r.strip()}


def check(rows: list[Row], head_sha: str | None, pinned: set[str], threshold: float,
          min_baseline: int) -> tuple[int, list[str]]:
    """Absolute 7-day-median gate. Returns (exit code, report lines)."""
    lines: list[str] = []
    failed = False
    groups: dict[tuple[str, str, str], list[Row]] = {}
    for r in rows:
        groups.setdefault((r.runner, *r.key), []).append(r)
    for (runner, scenario, row_name), group in sorted(groups.items()):
        name = f"{runner} {scenario}/{row_name}"
        if runner not in pinned:
            lines.append(f"SKIP {name}: runner not pinned, absolute gate not applied")
            continue
        dated = sorted((r for r in group if r.ts is not None), key=_ts_of)
        if head_sha is not None:
            heads = [r for r in dated if r.sha == head_sha]
            if not heads:
                lines.append(f"SKIP {name}: no dated row for sha {head_sha}")
                continue
            head = heads[-1]
        else:
            if not dated:
                lines.append(f"NOTICE {name}: no dated rows")
                continue
            head = dated[-1]
        base = [r.value for r in dated if r.sha != head.sha and head.ts - WINDOW <= r.ts < head.ts]
        if len(base) < min_baseline:
            lines.append(f"NOTICE {name}: baseline {len(base)} rows, need {min_baseline}; not gated")
            continue
        median = statistics.median(base)
        limit = median * (1.0 + threshold)
        if head.value >= limit:
            failed = True
            lines.append(f"FAIL {name}: {METRIC} {head.value:.3f} > {limit:.3f} "
                         f"(7-day median {median:.3f} +{threshold:.0%})")
        else:
            lines.append(f"PASS {name}: {METRIC} {head.value:.3f} vs 7-day median {median:.3f}")
    return (1 if failed else 0), lines


def ab(base: list[Row], head: list[Row], threshold: float) -> tuple[int, list[str]]:
    """Same-job base-vs-head gate on the last row of each key. Returns (exit code, report lines)."""
    lines: list[str] = []
    failed = False
    base_last = {(r.runner, *r.key): r for r in base}
    head_last = {(r.runner, *r.key): r for r in head}
    for k in sorted(set(base_last) & set(head_last)):
        b = base_last[k].value
        h = head_last[k].value
        name = f"{k[0]} {k[1]}/{k[2]}"
        limit = b * (1.0 + threshold)
        if h >= limit:
            failed = True
            lines.append(f"FAIL {name}: head {METRIC} {h:.3f} > base {b:.3f} +{threshold:.0%}")
        else:
            lines.append(f"PASS {name}: head {METRIC} {h:.3f} vs base {b:.3f}")
    if not lines:
        lines.append("NOTICE no common keys between base and head")
    return (1 if failed else 0), lines


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check", help="absolute 7-day-median gate on pinned runners")
    c.add_argument("history", type=Path)
    c.add_argument("--head-sha", default=None)
    c.add_argument("--pinned", action="append", default=None, metavar="RUNNER")
    c.add_argument("--threshold", type=float, default=DEFAULT_CHECK_THRESHOLD)
    c.add_argument("--min-baseline", type=int, default=MIN_BASELINE)
    a = sub.add_parser("ab", help="same-job base vs head A/B")
    a.add_argument("base", type=Path)
    a.add_argument("head", type=Path)
    a.add_argument("--threshold", type=float, default=DEFAULT_AB_THRESHOLD)
    args = ap.parse_args(argv)
    try:
        if args.cmd == "check":
            code, lines = check(load_rows(args.history), args.head_sha, pinned_runners(args.pinned),
                                args.threshold, args.min_baseline)
        else:
            code, lines = ab(load_rows(args.base), load_rows(args.head), args.threshold)
    except UsageError as exc:
        print(f"perf_report: {exc}", file=sys.stderr)
        return 2
    for line in lines:
        print(line)
    return code


if __name__ == "__main__":
    sys.exit(main())
