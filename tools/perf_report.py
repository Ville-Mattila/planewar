#!/usr/bin/env python3
"""perf_report.py: gate on perf/history.jsonl rows (03 s12.1, 03 s4.4, ADR-11; R0 C1-11; TA-32). Stdlib only.

Rows are read as they really exist. A row this tool does not understand (not JSON, no `scenario`/`row`/`runner`/`p95`,
a bad `ts`, or no `ts`) is skipped and counted in ONE NOTICE line; the report never exits 2 for a row. Examples that
exist today: nightly.yml perf-pinned appends {sha, runner, line} (no p95): skipped. bench_snapshot --history rows
carry `ts` (UTC, ISO 8601) from TA-32 on; rows from writers that do not write `ts` are skipped until they do.

Two gates:
  check  Absolute nightly gate, pinned runners only. The head row of each (runner, scenario, row) is the latest dated
         row (or the latest with --head-sha). Its p95 is compared with the median p95 of the same key on the same runner
         over the 7 days before it. Only the head row itself is excluded from the baseline: an earlier night on the same
         sha is baseline, so an unchanged main is still gated. A head above median x (1 + threshold) fails
         (`>`, default 20 %). Keys on runners not in --pinned (or PERF_PINNED_RUNNERS) are SKIPPED, never failed.
         Fewer than --min-baseline (3) baseline rows is a NOTICE, not a failure.
  ab     Same-job base-vs-head A/B (hosted runners): for each key in both files, the head p95 must not exceed base
         x (1 + threshold) (`>`, default 25 %). Valid on any runner.

Usage:  python tools/perf_report.py check HISTORY [--head-sha SHA] [--pinned RUNNER ...] [--threshold 0.20]
        python tools/perf_report.py ab BASE.jsonl HEAD.jsonl [--threshold 0.25]
Exit:   0 ok (SKIP / NOTICE lines allowed), 1 regression ("FAIL ..." lines), 2 usage error (missing file, bad args).
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import NamedTuple

DEFAULT_CHECK_THRESHOLD = 0.20
DEFAULT_AB_THRESHOLD = 0.25
WINDOW = timedelta(days=7)
MIN_BASELINE = 3
METRIC = "p95"
PINNED_ENV = "PERF_PINNED_RUNNERS"
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)


class UsageError(Exception):
    """Missing file or bad arguments: exit 2."""


class Row(NamedTuple):
    sha: str
    runner: str
    key: tuple[str, str]  # (scenario, row)
    ts: datetime | None
    value: float
    line_no: int


class Loaded(NamedTuple):
    rows: list[Row]
    skipped: int
    first_skip: str


def parse_ts(text: object) -> datetime | None:
    """ISO 8601 with a UTC offset (a trailing Z is accepted), else None."""
    if not isinstance(text, str):
        return None
    try:
        ts = datetime.fromisoformat(text)
    except ValueError:
        return None
    return ts if ts.tzinfo is not None else None


def parse_row(obj: object, line_no: int) -> tuple[Row | None, str]:
    """(row, "") when understood, else (None, reason)."""
    if not isinstance(obj, dict):
        return None, f"line {line_no}: not a JSON object"
    try:
        key = (str(obj["scenario"]), str(obj["row"]))
        runner = str(obj["runner"])
        value = float(obj[METRIC])
    except (KeyError, TypeError, ValueError):
        return None, f"line {line_no}: no usable scenario/row/runner/{METRIC}"
    ts = parse_ts(obj.get("ts"))
    if ts is None and "ts" in obj:
        return None, f"line {line_no}: bad ts"
    return Row(str(obj.get("sha", "")), runner, key, ts, value, line_no), ""


def load_rows(path: Path) -> Loaded:
    if not path.is_file():
        raise UsageError(f"{path}: no such file")
    rows: list[Row] = []
    skipped = 0
    first = ""
    for n, text in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if not text.strip():
            continue
        try:
            obj: object = json.loads(text)
        except json.JSONDecodeError:
            obj = None
            reason = f"line {n}: not JSON"
        else:
            row, reason = parse_row(obj, n)
            if row is not None:
                if row.ts is None:
                    skipped += 1
                    first = first or f"line {n}: no ts"
                    continue
                rows.append(row)
                continue
        skipped += 1
        first = first or reason
    return Loaded(rows, skipped, first)


def skip_notice(loaded: Loaded, path: Path) -> str | None:
    if loaded.skipped == 0:
        return None
    return (f"NOTICE {path.name}: skipped {loaded.skipped} row(s) not understood or undated "
            f"(first: {loaded.first_skip})")


def pinned_runners(cli: list[str] | None) -> set[str]:
    if cli:
        return set(cli)
    env = os.environ.get(PINNED_ENV, "")
    return {r.strip() for r in env.split(",") if r.strip()}


def _latest(rows: list[Row]) -> Row:
    return max(rows, key=lambda r: r.ts or EPOCH)


def check(rows: list[Row], head_sha: str | None, pinned: set[str], threshold: float,
          min_baseline: int) -> tuple[int, list[str]]:
    """Absolute 7-day-median gate on pinned runners. Returns (exit code, report lines)."""
    lines: list[str] = []
    failed = False
    gated = 0
    if not pinned:
        lines.append(f"NOTICE no pinned runner given (--pinned or {PINNED_ENV}): absolute gate idle, 0 keys gated")
    groups: dict[tuple[str, str, str], list[Row]] = {}
    for r in rows:
        groups.setdefault((r.runner, r.key[0], r.key[1]), []).append(r)
    for (runner, scenario, row_name), group in sorted(groups.items()):
        name = f"{runner} {scenario}/{row_name}"
        if runner not in pinned:
            lines.append(f"SKIP {name}: runner not pinned, absolute gate not applied")
            continue
        if head_sha is not None:
            cands = [r for r in group if r.sha == head_sha]
            if not cands:
                lines.append(f"SKIP {name}: no row for sha {head_sha}")
                continue
            head = _latest(cands)
        else:
            head = _latest(group)
        head_index = head.line_no
        assert head.ts is not None  # loaded rows are dated
        base = [r.value for r in group
                if r.line_no != head_index and r.ts is not None and head.ts - WINDOW <= r.ts < head.ts]
        if len(base) < min_baseline:
            lines.append(f"NOTICE {name}: baseline {len(base)} row(s), need {min_baseline}; not gated")
            continue
        gated += 1
        median = statistics.median(base)
        limit = median * (1.0 + threshold)
        if head.value > limit:
            failed = True
            lines.append(f"FAIL {name}: {METRIC} {head.value:.3f} > {limit:.3f} "
                         f"(7-day median {median:.3f} +{threshold:.0%})")
        else:
            lines.append(f"PASS {name}: {METRIC} {head.value:.3f} vs 7-day median {median:.3f}")
    verdict = "FAIL" if failed else "no regression" if gated else "nothing judged"
    lines.append(f"SUMMARY check: {gated} key(s) gated, {verdict}")
    return (1 if failed else 0), lines


def ab(base: list[Row], head: list[Row], threshold: float) -> tuple[int, list[str]]:
    """Same-job base-vs-head gate on the latest row of each key. Returns (exit code, report lines)."""
    lines: list[str] = []
    failed = False
    base_by: dict[tuple[str, str, str], list[Row]] = {}
    head_by: dict[tuple[str, str, str], list[Row]] = {}
    for r in base:
        base_by.setdefault((r.runner, *r.key), []).append(r)
    for r in head:
        head_by.setdefault((r.runner, *r.key), []).append(r)
    common = sorted(set(base_by) & set(head_by))
    for k in common:
        b = _latest(base_by[k]).value
        h = _latest(head_by[k]).value
        name = f"{k[0]} {k[1]}/{k[2]}"
        limit = b * (1.0 + threshold)
        if h > limit:
            failed = True
            lines.append(f"FAIL {name}: head {METRIC} {h:.3f} > base {b:.3f} +{threshold:.0%} ({limit:.3f})")
        else:
            lines.append(f"PASS {name}: head {METRIC} {h:.3f} vs base {b:.3f}")
    if not common:
        lines.append("NOTICE no common keys between base and head: 0 keys gated")
    verdict = "FAIL" if failed else "no regression" if common else "nothing judged"
    lines.append(f"SUMMARY ab: {len(common)} key(s) compared, {verdict}")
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
        notices: list[str] = []
        if args.cmd == "check":
            loaded = load_rows(args.history)
            notices += [n for n in [skip_notice(loaded, args.history)] if n]
            code, lines = check(loaded.rows, args.head_sha, pinned_runners(args.pinned),
                                args.threshold, args.min_baseline)
        else:
            lb = load_rows(args.base)
            lh = load_rows(args.head)
            notices += [n for n in [skip_notice(lb, args.base), skip_notice(lh, args.head)] if n]
            code, lines = ab(lb.rows, lh.rows, args.threshold)
    except UsageError as exc:
        print(f"perf_report: {exc}", file=sys.stderr)
        return 2
    for line in notices + lines:
        print(line)
    return code


if __name__ == "__main__":
    sys.exit(main())
