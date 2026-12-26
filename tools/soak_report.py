#!/usr/bin/env python3
"""TA-34 / GD-24: check the nightly soak logs of godot/test/soak/soak_match.tscn and collect their rows into results.jsonl.

A log fails when it has no `SOAK_END ... ok=1`, has a `SOAK_FAIL`, a `SOAK_CONFIG_ERROR`, a `[ERROR]` log line, an
engine `ERROR:` line or a GDScript script / parse error (Godot carries on after those and still exits 0), has no `run`
row, lacks a `SOAK_MINUTE` line, or covers fewer than --min-minutes sim-minutes (a `stop: match_end` run needs an ended
match instead). A balance run (`matches_planned` > 0, GD-24) needs that many `match` rows, each ended or cut at the
config's match length. A `match` row written after a bad line is stored with `ok` false (and so is its run row).
Every `match` row needs `bal` with exactly BAL-01..BAL-34 and a `bal_null` reason for each null.
`SOAK_FAIL` / `SOAK_CONFIG_ERROR` are reported first; repeated errors are cut to SHOWN with a count. Wall-clock figures
are reported, never gated (R0 B.17 A-97: hosted runners). --out also gets one perf row per passing run in the 03 s12.1
shape {ts, sha, runner, scenario, row, p50, p95, p99} (milliseconds) for tools/perf_report.py.

usage: soak_report.py LOG [LOG ...] [--out results.jsonl] [--summary summary.md] [--min-minutes 30]
"""
import argparse
import json
import re
import sys

TICKS_PER_MINUTE = 1800
HEADLINE = re.compile(r"^SOAK_FAIL|^SOAK_CONFIG_ERROR")
BAD_LINE = re.compile(r"SCRIPT ERROR|Parse Error|^\[ERROR\]|^\s*(USER )?ERROR:")
BAL_IDS = tuple(f"BAL-{n:02d}" for n in range(1, 35))
SHOWN = 5
END = re.compile(r"^SOAK_END ticks=(\d+) ok=(\d)")


def check_log(path: str, min_minutes: int) -> tuple[list[dict], list[str]]:
    """The rows of `path` and its failures as `file:line: message`, the harness's own verdict first."""
    rows: list[dict] = []
    bal_errors: list[str] = []
    headline: list[str] = []
    errors: list[str] = []
    noisy: list[str] = []
    minutes = 0
    end = None
    dirty = False   # a bad line since the last match row
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
    for n, line in enumerate(lines, 1):
        if HEADLINE.search(line):
            headline.append(f"{path}:{n}: {line.strip()}")
        elif BAD_LINE.search(line):
            dirty = True
            noisy.append(f"{path}:{n}: {line.strip()}")
        elif line.startswith("SOAK_MINUTE "):
            minutes += 1
        elif line.startswith("SOAK_ROW "):
            try:
                rows.append(json.loads(line[len("SOAK_ROW "):]))
            except json.JSONDecodeError as exc:
                errors.append(f"{path}:{n}: SOAK_ROW is not JSON ({exc.msg})")
            else:
                if rows[-1].get("type") == "match" and dirty:
                    rows[-1]["ok"] = False
                    dirty = False
                elif rows[-1].get("type") == "run" and noisy:
                    rows[-1]["ok"] = False
                bal_errors += [f"{path}:{n}: {e}" for e in check_bal(rows[-1])]
        elif END.match(line):
            end = (n, END.match(line))
    if len(noisy) > SHOWN:
        noisy = noisy[:SHOWN] + [f"{path}:{len(lines)}: {len(noisy) - SHOWN} more error lines not shown"]
    errors += bal_errors
    errors += _check_run(path, lines, rows, end, minutes, min_minutes)
    return rows, headline + errors + noisy


def check_bal(row: dict) -> list[str]:
    """The GD-24 fields of one `match` row: every BAL id and no other, a reason for exactly the null ones."""
    if row.get("type") != "match":
        return []
    bal, why = row.get("bal"), row.get("bal_null")
    if not isinstance(bal, dict) or not isinstance(why, dict):
        return ["match row without bal / bal_null"]
    errors = []
    missing = [k for k in BAL_IDS if k not in bal]
    if missing:
        errors.append(f"bal is missing {', '.join(missing)}")
    unknown = sorted(set(bal) - set(BAL_IDS))
    if unknown:
        errors.append(f"bal has unknown ids {', '.join(unknown)}")
    unexplained = sorted(k for k, v in bal.items() if v is None and not why.get(k))
    if unexplained:
        errors.append(f"null without a reason: {', '.join(unexplained)}")
    stale = sorted(k for k in why if bal.get(k) is not None)
    if stale:
        errors.append(f"a reason on a measured field: {', '.join(stale)}")
    return errors


def _check_matches(path: str, n: int, rows: list[dict], run: dict) -> list[str]:
    matches = [r for r in rows if r.get("type") == "match"]
    errors = []
    if len(matches) != run["matches_planned"]:
        errors.append(f"{path}:{n}: {len(matches)} match rows, {run['matches_planned']} planned")
    for r in matches:
        if not r.get("ended") and (run.get("stop") == "match_end" or r.get("ticks", 0) < run["match_limit_ticks"]):
            errors.append(f"{path}:{n}: match {r.get('match')} neither ended nor ran its length ({r.get('ticks')} ticks)")
    return errors


def _check_run(path: str, lines: list[str], rows: list[dict], end, minutes: int, min_minutes: int) -> list[str]:
    errors: list[str] = []
    if end is None:
        return [f"{path}:{max(len(lines), 1)}: no SOAK_END line (crash, hang or timeout)"]
    n, m = end
    ticks = int(m.group(1))
    if m.group(2) != "1":
        errors.append(f"{path}:{n}: the run ended with ok={m.group(2)}")
    run = next((r for r in rows if r.get("type") == "run"), None)
    if run is None:
        errors.append(f"{path}:{n}: no run row")
    if run is not None and run.get("matches_planned"):
        errors += _check_matches(path, n, rows, run)
    elif run is not None and run.get("stop") == "match_end":
        if not any(r.get("type") == "match" and r.get("ended") for r in rows):
            errors.append(f"{path}:{n}: no match ended")
    elif ticks < min_minutes * TICKS_PER_MINUTE:
        errors.append(f"{path}:{n}: {ticks} ticks, need {min_minutes} sim-minutes")
    if minutes < ticks // TICKS_PER_MINUTE:
        errors.append(f"{path}:{n}: {minutes} SOAK_MINUTE lines for {ticks} ticks")
    return errors


def perf_rows(rows: list[dict]) -> list[dict]:
    """The 03 s12.1 tick row (`total`, whole tick in ms) of every passing run, `scenario` = the config."""
    out = []
    for r in rows:
        if r.get("type") != "run" or not r.get("ok"):
            continue
        t = r["tick_us"]
        out.append({"type": "perf", "ts": r["ts"], "sha": r["sha"], "runner": r["runner"], "seed": r["seed"],
                    "match": r.get("match"), "scenario": r["config"], "row": "total",
                    "p50": t["p50"] / 1000.0, "p95": t["p95"] / 1000.0, "p99": t["p99"] / 1000.0})
    return out


def summary_table(rows: list[dict]) -> str:
    """Markdown table of the run rows (times are the whole tick, sim + AI + feed). Caps are per player."""
    out = ["| config | caps | sim min | matches | tick p50 us | p95 us | p99 us | max us | wall s | "
           "units per player / cap | structures per player / cap | probe mean / p95 us |",
           "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in (r for r in rows if r.get("type") == "run"):
        t, p, c = r["tick_us"], r["peak"], r.get("cap", {})
        probe = r.get("probe_us", {})
        out.append(f"| {r['config']} | {r['caps_profile']} | {r['sim_ticks'] // TICKS_PER_MINUTE} | {r['matches']} | "
                   f"{t['p50']} | {t['p95']} | {t['p99']} | {t['max']} | {r['wall_s']} | "
                   f"{p['player_units']} / {c.get('units', '?')} | {p['player_structures']} / {c.get('structures', '?')} | "
                   f"{probe.get('mean', '?')} / {probe.get('p95', '?')} |")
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
            fh.writelines(json.dumps(r, sort_keys=True) + "\n" for r in rows + perf_rows(rows))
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
