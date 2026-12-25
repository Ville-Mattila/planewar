#!/usr/bin/env python3
"""TA-34: check the nightly soak logs of godot/test/soak/soak_match.tscn and collect their rows into results.jsonl.

A log fails when it has no `SOAK_END ... ok=1`, has a `SOAK_FAIL`, a `SOAK_CONFIG_ERROR` or a GDScript script / parse
error (Godot carries on after one and still exits 0), has no `run` row, covers fewer than --min-minutes sim-minutes or
lacks a `SOAK_MINUTE` line. Wall-clock figures are reported, never gated (R0 B.17 A-97: hosted runners).

usage: soak_report.py LOG [LOG ...] [--out results.jsonl] [--summary summary.md] [--min-minutes 30]
"""
import argparse
import json
import re
import sys

TICKS_PER_MINUTE = 1800
BAD_LINE = re.compile(r"SCRIPT ERROR|Parse Error|SOAK_FAIL|SOAK_CONFIG_ERROR")
END = re.compile(r"^SOAK_END ticks=(\d+) ok=(\d)")


def check_log(path: str, min_minutes: int) -> tuple[list[dict], list[str]]:
    """The rows of `path` and its failures as `file:line: message`."""
    rows: list[dict] = []
    errors: list[str] = []
    minutes = 0
    end = None
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
    for n, line in enumerate(lines, 1):
        if BAD_LINE.search(line):
            errors.append(f"{path}:{n}: {line.strip()}")
        elif line.startswith("SOAK_MINUTE "):
            minutes += 1
        elif line.startswith("SOAK_ROW "):
            try:
                rows.append(json.loads(line[len("SOAK_ROW "):]))
            except json.JSONDecodeError as exc:
                errors.append(f"{path}:{n}: SOAK_ROW is not JSON ({exc.msg})")
        elif END.match(line):
            end = (n, END.match(line))
    last = max(len(lines), 1)
    if end is None:
        errors.append(f"{path}:{last}: no SOAK_END line (crash, hang or timeout)")
        return rows, errors
    n, m = end
    ticks = int(m.group(1))
    if m.group(2) != "1":
        errors.append(f"{path}:{n}: the run ended with ok={m.group(2)}")
    if ticks < min_minutes * TICKS_PER_MINUTE:
        errors.append(f"{path}:{n}: {ticks} ticks, need {min_minutes} sim-minutes")
    if minutes < ticks // TICKS_PER_MINUTE:
        errors.append(f"{path}:{n}: {minutes} SOAK_MINUTE lines for {ticks} ticks")
    if not any(r.get("type") == "run" for r in rows):
        errors.append(f"{path}:{n}: no run row")
    return rows, errors


def summary_table(rows: list[dict]) -> str:
    """Markdown table of the run rows (times are the whole tick, sim + AI + feed)."""
    out = ["| config | caps | sim min | matches | tick p50 us | p95 us | p99 us | max us | wall s | peak ships / ground / structures |",
           "|---|---|---|---|---|---|---|---|---|---|"]
    for r in (r for r in rows if r.get("type") == "run"):
        t, p = r["tick_us"], r["peak"]
        out.append(f"| {r['config']} | {r['caps_profile']} | {r['sim_ticks'] // TICKS_PER_MINUTE} | {r['matches']} | "
                   f"{t['p50']} | {t['p95']} | {t['p99']} | {t['max']} | {r['wall_s']} | "
                   f"{p['ships']} / {p['ground']} / {p['structures']} |")
    return "\n".join(out) + "\n"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("logs", nargs="+")
    ap.add_argument("--out", help="append every row to this .jsonl file")
    ap.add_argument("--summary", help="append the markdown table to this file")
    ap.add_argument("--min-minutes", type=int, default=30)
    a = ap.parse_args(argv)
    rows: list[dict] = []
    errors: list[str] = []
    for path in a.logs:
        try:
            got, bad = check_log(path, a.min_minutes)
        except OSError as exc:
            got, bad = [], [f"{path}:1: cannot read ({exc.strerror})"]
        rows += got
        errors += bad
    if a.out:
        with open(a.out, "a", encoding="utf-8", newline="\n") as fh:
            fh.writelines(json.dumps(r, sort_keys=True) + "\n" for r in rows)
    table = summary_table(rows)
    print(table, end="")
    if a.summary:
        with open(a.summary, "a", encoding="utf-8", newline="\n") as fh:
            fh.write(table)
    for e in errors:
        print(f"::error::{e}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
