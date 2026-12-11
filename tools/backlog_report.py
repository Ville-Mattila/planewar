#!/usr/bin/env python3
"""Report on docs/backlog/backlog.json (stdlib only).

Default output: per milestone, the task count by status and by tier, plus totals.
--ready:        tasks whose status is "todo" and whose depends_on are all "done".
                Tier "Owner" tasks are left out unless --owner is also given.

--doc-table:    rewrite the 09 s2.3 table (heading to the next heading) from backlog.json.
                With --check, rewrite nothing: exit 1 with a diff summary when it differs.

Usage:
    python tools/backlog_report.py --doc-table
    python tools/backlog_report.py --doc-table --check
    python tools/backlog_report.py
    python tools/backlog_report.py --ready
    python tools/backlog_report.py --ready --owner
    python tools/backlog_report.py --file path/to/backlog.json

Exit codes: 0 ok, 1 --check found a stale table, 2 unreadable or malformed backlog file.
"""

from __future__ import annotations

import argparse
import difflib
import json
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_BACKLOG = ROOT / "docs" / "backlog" / "backlog.json"
DEFAULT_DOC = ROOT / "docs" / "09-roadmap-and-backlog.md"
SECTION_PREFIX = "### 2.3 "
NL = chr(10)
ACCEPT_MAX = 200
REQUIRED = ("id", "milestone", "tier", "status", "depends_on")


def load(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise SystemExit(f"backlog_report: cannot read {path}: {exc}") from exc
    if not isinstance(data, list):
        raise SystemExit(f"backlog_report: {path} must hold a JSON list of tasks")
    for i, task in enumerate(data):
        missing = [k for k in REQUIRED if k not in task]
        if missing:
            raise SystemExit(f"backlog_report: task #{i} lacks {', '.join(missing)}")
    return data


def milestone_key(name: str) -> tuple[int, str]:
    # Sort "M0".."M8" numerically; anything else last, alphabetically.
    if name.startswith("M") and name[1:].isdigit():
        return (int(name[1:]), "")
    return (10**6, name)


def print_counts(tasks: list[dict]) -> None:
    by_ms: dict[str, list[dict]] = defaultdict(list)
    for t in tasks:
        by_ms[t["milestone"]].append(t)

    statuses = sorted({t["status"] for t in tasks})
    tiers = sorted({t["tier"] for t in tasks})

    print("Counts by milestone and status")
    print(_table(["milestone", *statuses, "total"],
                 [[ms, *[sum(1 for t in group if t["status"] == s) for s in statuses], len(group)]
                  for ms, group in _sorted_groups(by_ms)],
                 totals=True))
    print()
    print("Counts by milestone and tier")
    print(_table(["milestone", *tiers, "total"],
                 [[ms, *[sum(1 for t in group if t["tier"] == r) for r in tiers], len(group)]
                  for ms, group in _sorted_groups(by_ms)],
                 totals=True))
    print()
    print(f"{len(tasks)} tasks in {len(by_ms)} milestones")


def _sorted_groups(by_ms: dict[str, list[dict]]):
    return sorted(by_ms.items(), key=lambda kv: milestone_key(kv[0]))


def _table(header: list[str], rows: list[list], totals: bool) -> str:
    if totals and rows:
        width = len(header)
        total_row = ["TOTAL"] + [sum(r[i] for r in rows) for i in range(1, width)]
        rows = rows + [total_row]
    cells = [[str(c) for c in header]] + [[str(c) for c in r] for r in rows]
    widths = [max(len(r[i]) for r in cells) for i in range(len(header))]
    lines = []
    for n, r in enumerate(cells):
        lines.append("  ".join(c.ljust(widths[i]) for i, c in enumerate(r)).rstrip())
        if n == 0:
            lines.append("  ".join("-" * w for w in widths))
    return "\n".join(lines)


def ready_tasks(tasks: list[dict], include_owner: bool) -> list[dict]:
    done = {t["id"] for t in tasks if t["status"] == "done"}
    out = []
    for t in tasks:
        if t["status"] != "todo":
            continue
        if t["tier"] == "Owner" and not include_owner:
            continue
        if all(dep in done for dep in t["depends_on"]):
            out.append(t)
    return sorted(out, key=lambda t: (milestone_key(t["milestone"]), t["id"]))


def print_ready(tasks: list[dict], include_owner: bool) -> None:
    ready = ready_tasks(tasks, include_owner)
    scope = "including Owner tasks" if include_owner else "excluding Owner tasks"
    print(f"Ready tasks ({scope}): {len(ready)}")
    if not ready:
        return
    print(_table(["id", "milestone", "tier", "lane", "size_days", "title"],
                 [[t["id"], t["milestone"], t["tier"], t.get("lane", ""), t.get("size_days", ""),
                   t.get("title", "")] for t in ready],
                 totals=False))


def _cell(text: object) -> str:
    return " ".join(str(text).split()).replace("|", "\\|")


def short_acceptance(text: str, limit: int = ACCEPT_MAX) -> str:
    """Cut at a word boundary so the result, including '...', is <= limit characters."""
    text = " ".join(str(text).split())
    if len(text) <= limit:
        return text
    cut = text[: limit - 3]
    if text[limit - 3] != " ":
        sp = cut.rfind(" ")
        if sp > 0:
            cut = cut[:sp]
    return cut.rstrip() + "..."


def _size(v: object) -> str:
    return f"{v:g}" if isinstance(v, (int, float)) else str(v)


def doc_table_lines(tasks: list[dict]) -> list[str]:
    rows = sorted(tasks, key=lambda t: (milestone_key(t["milestone"]), t["id"]))
    out = [
        f"{SECTION_PREFIX}The backlog ({len(tasks)} tasks of `docs/backlog/backlog.json`)",
        "",
        'Sorted by milestone, then id. "Depends on" lists task ids only. Generated from '
        "`docs/backlog/backlog.json` by `python tools/backlog_report.py --doc-table`; do not "
        "edit by hand.",
        "",
        "| ID | Title | Lane | Tier | Size (agent-days) | Depends on | Milestone | Acceptance (short) |",
        "|---|---|---|---|---|---|---|---|",
    ]
    for t in rows:
        deps = ", ".join(t["depends_on"]) or "-"
        out.append("| " + " | ".join([
            _cell(t["id"]), _cell(t.get("title", "")), _cell(t.get("lane", "")), _cell(t["tier"]),
            _cell(_size(t.get("size_days", ""))), _cell(deps), _cell(t["milestone"]),
            _cell(short_acceptance(t.get("acceptance", ""))),
        ]) + " |")
    return out


def replace_section(doc: str, tasks: list[dict]) -> str:
    lines = doc.split(NL)
    start = next((i for i, ln in enumerate(lines) if ln.startswith(SECTION_PREFIX)), None)
    if start is None:
        raise SystemExit(f"backlog_report: no '{SECTION_PREFIX}' heading in the document")
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("#")), len(lines))
    return NL.join(lines[:start] + doc_table_lines(tasks) + [""] + lines[end:])


def run_doc_table(tasks: list[dict], doc_path: Path, check: bool) -> int:
    try:
        old = doc_path.read_text(encoding="utf-8")
    except OSError as exc:
        raise SystemExit(f"backlog_report: cannot read {doc_path}: {exc}") from exc
    new = replace_section(old, tasks)
    if check:
        if new == old:
            print(f"{doc_path.name}: s2.3 table matches backlog.json ({len(tasks)} tasks)")
            return 0
        diff = list(difflib.unified_diff(old.split(NL), new.split(NL), "current", "generated",
                                         lineterm="", n=0))
        added = sum(1 for d in diff if d.startswith("+") and not d.startswith("+++"))
        removed = sum(1 for d in diff if d.startswith("-") and not d.startswith("---"))
        line = next((i for i, ln in enumerate(old.split(NL), 1) if ln.startswith(SECTION_PREFIX)), 1)
        print(f"{doc_path}:{line}: s2.3 table is stale: {added} lines would be added, "
              f"{removed} removed")
        for d in diff[:20]:
            print(d[:160])
        print("run: python tools/backlog_report.py --doc-table")
        return 1
    doc_path.write_text(new, encoding="utf-8", newline=NL)
    print(f"{doc_path.name}: s2.3 table rewritten ({len(tasks)} tasks)")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--file", type=Path, default=DEFAULT_BACKLOG, help="backlog.json path")
    ap.add_argument("--ready", action="store_true", help="list tasks ready to start")
    ap.add_argument("--owner", action="store_true", help="with --ready, include tier Owner tasks")
    ap.add_argument("--doc-table", action="store_true", help="regenerate the 09 s2.3 table")
    ap.add_argument("--check", action="store_true", help="with --doc-table, only compare")
    ap.add_argument("--doc", type=Path, default=DEFAULT_DOC, help="09 document path")
    args = ap.parse_args(argv)
    if args.check and not args.doc_table:
        ap.error("--check only applies with --doc-table")
    if args.owner and not args.ready:
        ap.error("--owner only applies with --ready")

    tasks = load(args.file)
    if args.doc_table:
        return run_doc_table(tasks, args.doc, args.check)
    if args.ready:
        print_ready(tasks, args.owner)
    else:
        print_counts(tasks)
    return 0


if __name__ == "__main__":
    sys.exit(main())
