#!/usr/bin/env python3
"""Validate content JSON against tools/schemas/ (03 s9, ADR-09). Stdlib only (see schemalite.py).

CONTRACT-0 scope: meta-check every schema; validate godot/content/defs/*.json and
godot/content/maps/*/recipe.json against their schemas; validate every docs/examples/**/*.json
through tools/doc_example_schemas.json; a few cross-file rules the schemas cannot express
(unique ids, a_thrust >= 2 g, weapon range_min_m < range_m, bot profile cadence == its promise or the
normal cadence for Adjutant profiles, unique recipe feature ids). R0 B.8 (amendments 01) names the rules.
TA-08 adds dangling-reference checks between def files and the content hash (tools/content_hash.py, 03 s9.2).
R0 B.9 (amendments 02) adds: modes `pause_scope` / `caps_web_mobile` consistency with `hosting`, promise
locale keys `promise.<id>.audience` / `.human_target`, a `launch_pad` structure has no service pads.

Usage:
    python tools/validate_content.py [--root DIR] [--print-hash]

--print-hash prints only the content hash of godot/content/defs (rules: tools/content_hash.py).

Exit codes: 0 ok, 1 violations, 2 I/O or usage error. Output: one "<path>:<pointer>: <message>"
line per violation, then a summary line.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

from content_hash import HashError, content_hash  # noqa: E402
from schemalite import SchemaStore, Validator, check_schema  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
# Entity defs share one id namespace (ContentDB.def_index, 03 s9.2). Weapons and projectiles are
# per-file namespaces resolved by weapon_index / projectile_index (R0 B.8 A-1: the weapon and the
# projectile are both `bomb`).
ENTITY_FILES = ("ships", "ground_units", "structures", "towers")
SINGLETONS = ("rules", "economy", "match_rules")
# Tier profiles name their promise; Adjutant profiles have none and run at Normal cadence (R0 B.8 A-6, 05 s8).
TIER_PROFILES = ("easy", "normal", "hard", "brutal")
ADJUTANT_PREFIX = "adjutant_"
ID_RE = re.compile(r"^[a-z][a-z0-9_]*$")


class Report:
    def __init__(self) -> None:
        self.errors: list[str] = []
        self.counts = {"schemas": 0, "defs": 0, "maps": 0, "examples": 0, "parse_only": 0, "scenarios": 0}

    def add(self, where: str, msg: str) -> None:
        self.errors.append(f"{where}: {msg}")


def no_duplicate_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    """object_pairs_hook (TA-75, ADR-09): json.loads keeps the last of two equal keys silently; a content file must not."""
    out: dict[str, Any] = {}
    for key, value in pairs:
        if key in out:
            raise ValueError(f"duplicate object key '{key}'")
        out[key] = value
    return out


def parse_json(text: str) -> Any:
    return json.loads(text, object_pairs_hook=no_duplicate_keys)


def load_json(path: Path, rep: Report, rel: str) -> Any:
    try:
        return parse_json(path.read_text(encoding="utf-8"))
    except ValueError as exc:
        rep.add(rel, f"invalid JSON: {exc}")
    return None


def gravity_of(root: Path) -> Any:
    """rules.gravity from godot/content/defs/rules.json, or None when that file is absent or unreadable
    (run_defs reports unreadable JSON; the hover floor then cannot be checked, as in check_cross)."""
    path = root / "godot/content/defs/rules.json"
    if not path.is_file():
        return None
    try:
        rules = parse_json(path.read_text(encoding="utf-8"))
    except ValueError:
        return None
    return rules.get("gravity") if isinstance(rules, dict) else None


def schema_for(store: SchemaStore, stem: str, pointer: str = "") -> tuple[dict, str]:
    name = f"{stem}.schema.json"
    if not pointer or pointer == "#":
        return store.load(name), name
    return store.resolve(pointer, name)


def validate(val: Validator, rep: Report, rel: str, data: Any, stem: str, pointer: str = "") -> None:
    sch, doc = schema_for(val.store, stem, pointer)
    for path, msg in val.validate(data, sch, doc):
        rep.add(f"{rel}:{path or '/'}", msg)


def collection(data: Any, stem: str) -> list[dict]:
    if isinstance(data, dict) and isinstance(data.get(stem), list):
        return [e for e in data[stem] if isinstance(e, dict)]
    return []


def check_unique_ids(rep: Report, defs: dict[str, Any]) -> None:
    seen: dict[str, str] = {}
    for stem, data in sorted(defs.items()):
        if stem in SINGLETONS:
            continue
        local: set[str] = set()
        for n, e in enumerate(collection(data, stem)):
            ident = e.get("id")
            where = f"godot/content/defs/{stem}.json:/{stem}/{n}/id"
            if ident in local:
                rep.add(where, f"duplicate id '{ident}'")
            local.add(ident)
            if stem in ENTITY_FILES:
                if ident in seen and seen[ident] != stem:
                    rep.add(where, f"id '{ident}' already defined in {seen[ident]}.json (entity def ids share one namespace, 03 s9.2)")
                seen.setdefault(ident, stem)


def check_hover_floor(rep: Report, where: str, ship: dict, gravity: Any) -> None:
    """O-2 (R0 B.1): every ship hovers at 2.0 * rules.gravity. The schema carries only the gravity-anchor
    bound (ships.schema.json), so this is the one place the floor is enforced: def files (check_cross)
    and docs/examples ships (run_examples, when rules.json exists)."""
    a = ship.get("a_thrust")
    if isinstance(a, (int, float)) and isinstance(gravity, (int, float)) and a < 2.0 * gravity:
        rep.add(f"{where}/a_thrust", f"{a} < 2.0 * rules.gravity ({2.0 * gravity}) (R0 B.1, O-2 hover margin)")


def check_cross(rep: Report, defs: dict[str, Any]) -> None:
    rules = defs.get("rules") if isinstance(defs.get("rules"), dict) else {}
    for n, ship in enumerate(collection(defs.get("ships"), "ships")):
        check_hover_floor(rep, f"godot/content/defs/ships.json:/ships/{n}", ship, rules.get("gravity"))
    for n, weapon in enumerate(collection(defs.get("weapons"), "weapons")):
        lo, hi = weapon.get("range_min_m"), weapon.get("range_m")
        if isinstance(lo, (int, float)) and isinstance(hi, (int, float)) and lo >= hi:
            rep.add(f"godot/content/defs/weapons.json:/weapons/{n}/range_min_m",
                    f"range_min_m {lo} must be < range_m {hi} (R0 B.8 A-2)")
    for n, proj in enumerate(collection(defs.get("projectiles"), "projectiles")):
        lo, hi = proj.get("lock_break_flip_min_m"), proj.get("lock_break_flip_max_m")
        if isinstance(lo, (int, float)) and isinstance(hi, (int, float)) and lo > hi:
            rep.add(f"godot/content/defs/projectiles.json:/projectiles/{n}/lock_break_flip_min_m",
                    f"lock_break_flip_min_m {lo} must be <= lock_break_flip_max_m {hi} (R0 B.25 A-130)")
    if "bot_promises" in defs:
        check_profiles(rep, rules.get("tick_hz", 30), defs)
    check_amendments_02(rep, defs)
    check_barrel(rep, defs)
    check_siege(rep, defs)
    check_landing_grade(rep, defs)
    check_quality_tiers(rep, defs)



QUALITY_TIERS = ("LOW", "MEDIUM", "HIGH")


def check_quality_tiers(rep: Report, defs: dict[str, Any]) -> None:
    """03 s13 / R0 C2-29: exactly one entry per tier name LOW, MEDIUM, HIGH; the id is the lowercased tier name."""
    if "quality_tiers" not in defs:
        return
    tiers = collection(defs.get("quality_tiers"), "quality_tiers")
    where = "godot/content/defs/quality_tiers.json:/quality_tiers"
    names = [t.get("tier") for t in tiers]
    if sorted(str(n) for n in names) != sorted(QUALITY_TIERS):
        rep.add(where, f"must hold exactly one entry each for {', '.join(QUALITY_TIERS)} (R0 C2-29), got {names}")
    for n, t in enumerate(tiers):
        if isinstance(t.get("tier"), str) and t.get("id") != t["tier"].lower():
            rep.add(f"{where}/{n}/id", f"id '{t.get('id')}' must be '{t['tier'].lower()}' for tier {t['tier']}")


def check_amendments_02(rep: Report, defs: dict[str, Any]) -> None:
    """R0 B.9 (docs/reviews/R0-amendments-02.md) cross-field rules the schemas cannot express."""
    for n, mode in enumerate(collection(defs.get("modes"), "modes")):
        where = f"godot/content/defs/modes.json:/modes/{n}"
        hosting = mode.get("hosting") if isinstance(mode.get("hosting"), list) else []
        scope = mode.get("pause_scope")
        if scope is not None and mode.get("pause_save") is not True:
            rep.add(f"{where}/pause_scope", "pause_scope needs pause_save true (R0 B.9 A-16)")
        if scope == "listen_host" and "listen" not in hosting:
            rep.add(f"{where}/pause_scope", "pause_scope 'listen_host' needs 'listen' in hosting (R0 B.9 A-16)")
        if scope in (None, "in_process") and mode.get("pause_save") is True and "in_process" not in hosting:
            rep.add(f"{where}/pause_save", "pause_save true with in_process scope needs 'in_process' in hosting (R0 B.9 A-16)")
        if "caps_web_mobile" in mode and "in_process" not in hosting:
            rep.add(f"{where}/caps_web_mobile", "caps_web_mobile applies to in_process hosting only (R0 B.9 A-17)")
    for n, prom in enumerate(collection(defs.get("bot_promises"), "bot_promises")):
        ident = prom.get("id")
        for field, suffix in (("audience_key", "audience"), ("human_target_key", "human_target")):
            want = f"promise.{ident}.{suffix}"
            if isinstance(prom.get(field), str) and prom.get(field) != want:
                rep.add(f"godot/content/defs/bot_promises.json:/bot_promises/{n}/{field}",
                        f"'{prom.get(field)}' must be '{want}' (R0 B.9 A-18)")
    for stem in ("structures", "towers"):
        for n, s in enumerate(collection(defs.get(stem), stem)):
            if s.get("launch_pad") is True and s.get("pads", 0) != 0:
                rep.add(f"godot/content/defs/{stem}.json:/{stem}/{n}/pads",
                        f"a launch_pad structure has no service pads; pads {s.get('pads')} must be 0 (R0 B.9 A-19)")
            has_cap = "capture_s" in s or "contest_radius_m" in s
            if has_cap and not ("capture_s" in s and "contest_radius_m" in s):
                rep.add(f"godot/content/defs/{stem}.json:/{stem}/{n}",
                        "capture_s and contest_radius_m are required as a pair (R0 B.30 A-148)")
            elif has_cap and not (s.get("pads", 0) >= 1 and s.get("pad_radius_m", 0) > 0):
                rep.add(f"godot/content/defs/{stem}.json:/{stem}/{n}/pads",
                        "a capturable structure needs pads >= 1 and pad_radius_m > 0 (R0 B.30 A-148)")


BARREL_KEYS = ("barrel_slew_dps", "barrel_min_deg", "barrel_max_deg")


def check_barrel(rep: Report, defs: dict[str, Any]) -> None:
    """CONTENT-5 (R0 B.31 A-151, GD-50): the barrel keys come only on a ground unit whose weapon is not null,
    and barrel_min_deg <= barrel_max_deg."""
    for n, unit in enumerate(collection(defs.get("ground_units"), "ground_units")):
        where = f"godot/content/defs/ground_units.json:/ground_units/{n}"
        present = [k for k in BARREL_KEYS if k in unit]
        if present and unit.get("weapon") is None:
            rep.add(where, f"barrel key(s) {', '.join(present)} need a weapon; this entry's weapon is null (R0 B.31 A-151)")
        lo, hi = unit.get("barrel_min_deg"), unit.get("barrel_max_deg")
        if isinstance(lo, (int, float)) and isinstance(hi, (int, float)) and lo > hi:
            rep.add(f"{where}/barrel_min_deg", f"barrel_min_deg {lo} must be <= barrel_max_deg {hi} (R0 B.31 A-151)")


def check_siege(rep: Report, defs: dict[str, Any]) -> None:
    """AI-49 (R0 B.33 A-161): the ap_crawler siege block's cross-field rules (the schema holds the per-key ranges):
    spot_min_m < spot_max_m, solve_tol_m <= loft_tol_m, and [spot_min_m, spot_max_m] inside the Crawler weapon's
    [range_min_m, range_m]."""
    weapons = {w.get("id"): w for w in collection(defs.get("weapons"), "weapons")}
    for n, ap in enumerate(collection(defs.get("autopilots"), "autopilots")):
        sg = ap.get("siege")
        if ap.get("id") != "ap_crawler" or not isinstance(sg, dict):
            continue
        where = f"godot/content/defs/autopilots.json:/autopilots/{n}/siege"
        lo, hi, st, lt = (sg.get(k) for k in ("spot_min_m", "spot_max_m", "solve_tol_m", "loft_tol_m"))
        if not all(isinstance(x, (int, float)) for x in (lo, hi, st, lt)):
            continue
        if lo >= hi:
            rep.add(f"{where}/spot_min_m", f"spot_min_m {lo} must be < spot_max_m {hi} (R0 B.33 A-161)")
        if st > lt:
            rep.add(f"{where}/solve_tol_m", f"solve_tol_m {st} must be <= loft_tol_m {lt} (R0 B.33 A-161)")
        for u in collection(defs.get("ground_units"), "ground_units"):
            w = weapons.get(u.get("weapon")) if u.get("autopilot") == "ap_crawler" else None
            if w is not None and (lo < w.get("range_min_m", 0) or hi > w.get("range_m", 0)):
                rep.add(f"{where}/spot_max_m", f"[{lo}, {hi}] must lie inside the weapon's [range_min_m {w.get('range_min_m', 0)}, "
                        f"range_m {w.get('range_m', 0)}] (R0 B.33 A-161)")


def check_landing_grade(rep: Report, defs: dict[str, Any]) -> None:
    """FEAT-01 (08 SL-1): scoring.json landing_grade mirrors the 02 landing block (one set of numbers, two
    names), its q weights sum to 1.0, and its grade thresholds and points match the 02 values."""
    scoring = defs.get("scoring")
    if not isinstance(scoring, dict) or not isinstance(scoring.get("landing_grade"), dict):
        return
    where = "godot/content/defs/scoring.json:/landing_grade"
    grade, landing = scoring["landing_grade"], scoring.get("landing") or {}
    weights = grade.get("weights") or {}
    if all(isinstance(v, (int, float)) for v in weights.values()) and weights:
        total = sum(weights.values())
        if abs(total - 1.0) > 1e-9:
            rep.add(f"{where}/weights", f"weights sum to {total}, must be 1.0 (08 SL-1 rule 2)")
    pairs = (
        ("weights", grade.get("weights"), landing.get("q_weights")),
        ("thresholds", grade.get("thresholds"), landing.get("q_thresholds")),
        ("points", grade.get("points"), landing.get("points")),
    )
    for key, mine, theirs in pairs:
        if mine != theirs:
            rep.add(f"{where}/{key}", f"{mine} differs from the 02 landing block ({theirs}) (08 SL-1 vs 02 s17.1)")
    scalars = (
        ("hot_multiplier", "hot_mult"), ("hot_radius_m", "hot_enemy_range_m"),
        ("hot_window_s", "hot_hit_window_s"), ("dead_stick_fuel01", "dead_stick_fuel01"),
        ("dead_stick_points", "dead_stick_bonus"),
    )
    for mine_key, theirs_key in scalars:
        if grade.get(mine_key) != landing.get(theirs_key):
            rep.add(f"{where}/{mine_key}", f"{grade.get(mine_key)} differs from the 02 landing {theirs_key} "
                                           f"({landing.get(theirs_key)})")


def cadence_pairs(prom: dict, hz: float, with_rate: bool) -> tuple[tuple[str, Any], ...]:
    pairs: tuple[tuple[str, Any], ...] = (("think_period_ticks", round(prom.get("think_s", 0) * hz)),
                                          ("reaction_delay_s", prom.get("reaction_s")))
    return pairs + (("max_commands_per_min", prom.get("command_rate_cap")),) if with_rate else pairs


def check_books(rep: Report, defs: dict[str, Any]) -> None:
    """05 s7.3 / R0 C2-14 / AI-24: opening books name real defs (no storage_silo, O-4) and a real doctrine, and every
    `build outpost` step is preceded by an `order move` to the same site and carries `presence` in its `when`."""
    known = {e.get("id") for stem in ENTITY_FILES for e in collection(defs.get(stem), stem)}
    units = {e.get("id") for stem in ("ships", "ground_units") for e in collection(defs.get(stem), stem)}
    doctrines = {e.get("id") for e in collection(defs.get("doctrines"), "doctrines")}
    for n, book in enumerate(collection(defs.get("build_orders"), "build_orders")):
        where = f"godot/content/defs/build_orders.json:/build_orders/{n}"
        doc = book.get("doctrine")
        if doc is not None and doctrines and doc not in doctrines:
            rep.add(f"{where}/doctrine", f"unknown doctrine '{doc}'")
        steps = [s for s in book.get("steps", []) if isinstance(s, dict)]
        check_script_keys(rep, where, book, steps, units)
        for i, st in enumerate(steps):
            ref = st.get("def")
            if ref == "storage_silo":
                rep.add(f"{where}/steps/{i}/def", "storage_silo does not exist (O-4)")
            elif ref is not None and ref not in known:
                rep.add(f"{where}/steps/{i}/def", f"unknown def '{ref}'")
            if st.get("do") != "build" or ref != "outpost":
                continue
            when = str(st.get("when", "")).replace(" ", "")
            if "|" in when:   # `t>=60|presence` would place without presence: presence must be a conjunct
                rep.add(f"{where}/steps/{i}/when", "build outpost when must not use | (presence is required, 05 s7.3)")
            elif "presence" not in when.split("&"):
                rep.add(f"{where}/steps/{i}/when", "build outpost needs when: presence (05 s7.3)")
            prev = steps[i - 1] if i > 0 else {}
            if prev.get("do") != "order" or prev.get("kind") != "move" or prev.get("to") != st.get("near"):
                rep.add(f"{where}/steps/{i}", "build outpost needs an order move to the same site just before it (05 s7.3)")


SCRIPT_DOS = ("wave", "ping")
SCRIPT_STEP_KEYS = ("defs", "route", "ping", "focus", "escort_mode", "escort_slot")
PINGS_NAMES_FILE = "godot/content/ui/pings.json"


def script_tags(steps: list) -> set[str]:
    """Mission tags (`tag:<name>`) a script's steps name in `to` / `target` / `focus` / `route`."""
    places = [p for st in steps for p in [st.get("to"), st.get("target"), st.get("focus"), *(st.get("route") or [])]]
    return {p[4:] for p in places if isinstance(p, str) and p.startswith("tag:")}


def check_script_keys(rep: Report, where: str, book: dict, steps: list, units: set) -> None:
    """05 s7.10 (AI-34): an entry with `mode` is a campaign script (no doctrine, `reactive` set); only scripts use the
    script step grammar; a wave names real unit classes."""
    if "mode" not in book:
        for i, st in enumerate(steps):
            places = [st.get("to"), st.get("target")]
            if st.get("do") in SCRIPT_DOS or any(k in st for k in SCRIPT_STEP_KEYS) or script_tags([st]) or "enemy_start" in places:
                rep.add(f"{where}/steps/{i}", "only a campaign script (an entry with mode) may use script steps (05 s7.10)")
        return
    if book.get("doctrine") is not None:
        rep.add(f"{where}/doctrine", "a campaign script has no doctrine (05 s7.10)")
    if not isinstance(book.get("reactive"), bool):
        rep.add(f"{where}/reactive", "a campaign script sets reactive true or false (05 s7.10)")
    for i, st in enumerate(steps):
        if st.get("do") == "wave":
            for name in st.get("defs") or {}:
                if units and name not in units:
                    rep.add(f"{where}/steps/{i}/defs", f"unknown unit def '{name}'")
            if not st.get("defs") or "target" not in st:
                rep.add(f"{where}/steps/{i}", "a wave needs defs and target")


def book_file(root: Path) -> Any:
    """build_orders.json as parsed, None without one (its own schema run reports parse errors)."""
    path = root / "godot/content/defs/build_orders.json"
    return load_json(path, Report(), "build_orders.json") if path.is_file() else None


def check_ping_names(rep: Report, root: Path) -> None:
    """A script `ping` step names a QuickPing.Kind of content/ui/pings.json."""
    pings = load_json(root / PINGS_NAMES_FILE, Report(), PINGS_NAMES_FILE) if (root / PINGS_NAMES_FILE).is_file() else None
    books = book_file(root)
    if not isinstance(books, dict) or not isinstance(pings, dict):
        return
    names = {p.get("name") for key, seq in pings.items() if isinstance(seq, list) for p in seq if isinstance(p, dict)}
    for n, book in enumerate(books.get("build_orders", [])):
        for i, st in enumerate(book.get("steps", [])):
            if st.get("do") == "ping" and st.get("ping") not in names:
                rep.add(f"godot/content/defs/build_orders.json:/build_orders/{n}/steps/{i}/ping", f"unknown ping '{st.get('ping')}'")


def declared_tags(node: Any) -> set[str]:
    """Every `tag` value under a mission's `rules.start_kit`: the entities the mission places and names."""
    if isinstance(node, dict):
        own = {node["tag"]} if isinstance(node.get("tag"), str) else set()
        return own.union(*(declared_tags(v) for v in node.values())) if node else own
    if isinstance(node, list):
        return set().union(*(declared_tags(v) for v in node))
    return set()


def check_mission_scripts(rep: Report, root: Path, rel: str, mission: Any) -> None:
    """05 s7.10 (AI-34): every `bots[].script` of a mission is a campaign script, and each tag it names is placed."""
    if not isinstance(mission, dict):
        return
    books = book_file(root)
    if not isinstance(books, dict):
        return   # a tree without build_orders.json (partial test roots) has nothing to resolve against
    scripts = {b.get("id"): b for b in books.get("build_orders", []) if isinstance(b, dict) and "mode" in b}
    rules = mission.get("rules")
    tags = declared_tags(rules.get("start_kit")) if isinstance(rules, dict) else set()
    for n, bot in enumerate(mission.get("bots") or []):
        sid = bot.get("script") if isinstance(bot, dict) else None
        if sid is None:
            continue
        where = f"{rel}:/bots/{n}/script"
        if sid not in scripts:
            rep.add(where, f"unknown script '{sid}' (no build_orders.json entry with mode)")
            continue
        for tag in sorted(script_tags(scripts[sid].get("steps", [])) - tags):
            rep.add(where, f"script '{sid}' names tag '{tag}', which the mission's start_kit does not place")


def check_profiles(rep: Report, hz: float, defs: dict[str, Any]) -> None:
    """R0 C2-13 and B.8 A-6: tier profiles mirror their promise's cadence and rate; Adjutant profiles
    have no promise and run at the `normal` cadence (05 s8), with their own command rate."""
    promises = {p.get("id"): p for p in collection(defs.get("bot_promises"), "bot_promises")}
    for n, prof in enumerate(collection(defs.get("bot_profiles"), "bot_profiles")):
        where = f"godot/content/defs/bot_profiles.json:/bot_profiles/{n}"
        ident, pid = prof.get("id"), prof.get("promise")
        if pid is None:
            if ident in TIER_PROFILES:
                rep.add(f"{where}/promise", f"tier profile '{ident}' must name its promise (R0 C2-13)")
                continue
            prom, label, with_rate = promises.get("normal"), "the normal cadence (05 s8)", False
        else:
            if ident is not None and ident.startswith(ADJUTANT_PREFIX):
                rep.add(f"{where}/promise", f"Adjutant profile '{ident}' has no promise; expected null (R0 B.8 A-6)")
            prom, label, with_rate = promises.get(pid), f"promise '{pid}'", True
        if prom is None:
            rep.add(f"{where}/promise", f"unknown promise '{pid}'" if pid is not None else "no 'normal' promise to mirror")
            continue
        for field, want in cadence_pairs(prom, hz, with_rate):
            if prof.get(field) != want:
                rep.add(f"{where}/{field}", f"{prof.get(field)} differs from {label} ({want}) (R0 C2-13)")
    check_profile_mirrors(rep, defs)


BP_FILE = "godot/content/defs/bot_profiles.json"
# R0 A-182 / A-184: (block, key) -> the tier row's field it mirrors. `perception.<tier>` is an object per tier id; the others are
# arrays in tier order (easy, normal, hard, brutal), `lock_s` is one value for every tier row.
PERCEPTION_MIRRORS = ("vision", "ghost_memory_s", "reaction_delay_s")
ARRAY_MIRRORS = (("opening_book", "cmds_per_think", "max_commands_per_think"), ("military", "raid_period_s", "raid_period_s"),
                 ("military", "siege_period_s", "siege_period_s"), ("military", "concurrent_squads", "concurrent_squads"))


def check_profile_mirrors(rep: Report, defs: dict[str, Any]) -> None:
    """R0 A-182 / A-184 (AI-28): the `bot_profiles` tier row is authoritative; the session blocks that repeat a per-tier value
    (`perception.<tier>`, `opening_book.cmds_per_think` / `lock_s`, `military.raid_period_s` / `siege_period_s` /
    `concurrent_squads`) must equal it. Each difference names both paths. `perception.team` and `adjutant_*` rows are not checked."""
    top = defs.get("bot_profiles")
    if not isinstance(top, dict):
        return
    rows = {p.get("id"): (n, p) for n, p in enumerate(collection(top, "bot_profiles")) if p.get("id") in TIER_PROFILES}
    for tier, (n, row) in rows.items():
        block = top.get("perception")
        if isinstance(block, dict) and isinstance(block.get(tier), dict):
            for key in PERCEPTION_MIRRORS:
                mirror_differs(rep, f"{BP_FILE}:/perception/{tier}/{key}", block[tier].get(key), f"{BP_FILE}:/bot_profiles/{n}/{key}", row.get(key))
        book = top.get("opening_book")
        if isinstance(book, dict) and "lock_s" in book:
            mirror_differs(rep, f"{BP_FILE}:/opening_book/lock_s", book["lock_s"], f"{BP_FILE}:/bot_profiles/{n}/human_order_lock_s", row.get("human_order_lock_s"))
    for blk, key, field in ARRAY_MIRRORS:
        block = top.get(blk)
        arr = block.get(key) if isinstance(block, dict) else None
        if not isinstance(arr, list):
            continue
        for i, tier in enumerate(TIER_PROFILES):
            if tier in rows and i < len(arr):
                n, row = rows[tier]
                mirror_differs(rep, f"{BP_FILE}:/{blk}/{key}/{i}", arr[i], f"{BP_FILE}:/bot_profiles/{n}/{field}", row.get(field))


def mirror_differs(rep: Report, mirror: str, got: Any, authority: str, want: Any) -> None:
    if got != want or type(got) is bool or type(want) is bool:
        rep.add(mirror, f"{got!r} differs from {authority} ({want!r}); the tier row is authoritative (R0 A-182, A-184)")


def walk_refs(node: Any, key: str, path: str = ""):
    """Yield (pointer, value) for every string-valued `key` anywhere under node."""
    if isinstance(node, dict):
        for k, v in node.items():
            if k == key and isinstance(v, str):
                yield f"{path}/{k}", v
            else:
                yield from walk_refs(v, key, f"{path}/{k}")
    elif isinstance(node, list):
        for n, v in enumerate(node):
            yield from walk_refs(v, key, f"{path}/{n}")


def ids_of(defs: dict[str, Any], stem: str) -> set[str]:
    return {e.get("id") for e in collection(defs.get(stem), stem)}


def check_dangling(rep: Report, defs: dict[str, Any]) -> None:
    """Def-to-def references (03 s9.2): every `weapon` in ships, ground_units, structures and towers names a
    weapons.json id; every weapons `projectile` names a projectiles.json id. A check runs only when its target
    file is present (defs are authored in parallel); a present file with a missing id is a violation."""
    for stem in (*ENTITY_FILES, "weapons"):
        key, target = ("projectile", "projectiles") if stem == "weapons" else ("weapon", "weapons")
        if stem not in defs or target not in defs:
            continue
        known = ids_of(defs, target)
        for n, e in enumerate(collection(defs[stem], stem)):
            for ptr, ref in walk_refs(e, key, f"/{stem}/{n}"):
                if ref not in known and ID_RE.match(ref):  # malformed ids are the schema's finding
                    rep.add(f"godot/content/defs/{stem}.json:{ptr}", f"dangling {key} '{ref}': no such id in {target}.json")


def check_recipe_ranges(rep: Report, rel: str, recipe: dict) -> None:
    """Rules the recipe schema cannot express (TA-07): craters.scatter diam_m is [min, max] in order."""
    craters = recipe.get("craters")
    scatter = craters.get("scatter") if isinstance(craters, dict) else None
    diam = scatter.get("diam_m") if isinstance(scatter, dict) else None
    if isinstance(diam, list) and len(diam) == 2 and all(isinstance(x, (int, float)) for x in diam) and diam[0] > diam[1]:
        rep.add(f"{rel}:/craters/scatter/diam_m", f"diam_m {diam} must be ascending [min, max] (R0 B.2)")


def check_recipe_ids(rep: Report, rel: str, recipe: Any) -> None:
    if isinstance(recipe, dict):
        check_recipe_ranges(rep, rel, recipe)
    res = recipe.get("resources") if isinstance(recipe, dict) else None
    if not isinstance(res, dict):
        return
    seen: set[str] = set()
    for block in ("slot_features", "ring_features", "pole_features"):
        for n, feat in enumerate(res.get(block) or []):
            ident = feat.get("id") if isinstance(feat, dict) else None
            if ident in seen:
                rep.add(f"{rel}:/resources/{block}/{n}/id", f"duplicate feature id '{ident}'")
            seen.add(ident)


def run_schemas(store: SchemaStore, rep: Report, schema_dir: Path) -> set[str]:
    stems = set()
    for path in sorted(schema_dir.glob("*.schema.json")):
        rep.counts["schemas"] += 1
        stems.add(path.name[: -len(".schema.json")])
        rep.errors.extend(f"tools/schemas/{problem}" for problem in check_schema(store, path.name))
    return stems


def run_defs(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    defs: dict[str, Any] = {}
    for path in sorted((root / "godot/content/defs").glob("*.json")):
        rel = path.relative_to(root).as_posix()
        rep.counts["defs"] += 1
        data = load_json(path, rep, rel)
        if data is None:
            continue
        if path.stem not in stems:
            rep.add(rel, f"no schema tools/schemas/{path.stem}.schema.json (03 s9.4: every def file has one)")
            continue
        validate(val, rep, rel, data, path.stem)
        defs[path.stem] = data
    check_unique_ids(rep, defs)
    check_cross(rep, defs)
    check_books(rep, defs)
    check_dangling(rep, defs)
    for path in sorted((root / "godot/content/maps").glob("*/recipe.json")):
        rel = path.relative_to(root).as_posix()
        rep.counts["maps"] += 1
        data = load_json(path, rep, rel)
        if data is None:
            continue
        validate(val, rep, rel, data, "map_recipe")
        if isinstance(data, dict) and data.get("id") != path.parent.name:
            rep.add(f"{rel}:/id", f"id '{data.get('id')}' must equal the directory name '{path.parent.name}'")
        check_recipe_ids(rep, rel, data)
    ramps = root / "godot/content/biome_ramps.json"
    if ramps.is_file():   # ART-14: source of moon_ramp.png, 8 biomes with unique ids 0-7
        data = load_json(ramps, rep, "godot/content/biome_ramps.json")
        if data is not None:
            validate(val, rep, "godot/content/biome_ramps.json", data, "biome_ramps")
            ids = [b.get("id") for b in data.get("biomes", []) if isinstance(b, dict)]
            if sorted(ids) != list(range(8)):
                rep.add("godot/content/biome_ramps.json:/biomes", "ids must be exactly 0-7, once each")


AI_TAGS_JSON = "godot/content/ui/ai_tags.json"
AI_TAG_MODULE = "godot/src/sim_ai/MODULE.md"


def module_ai_tags(text: str) -> dict[int, str]:
    """The AiTag bullet of the sim_ai/MODULE.md "Enumerations" block: ``- `AiTag.Tag` (...): 0 NONE, 1 LAUNCH, ...``
    (R0 B.17 A-94, UX-43). Returns ordinal -> name; a malformed item raises ValueError."""
    body = ""
    in_block = False
    for line in text.splitlines():
        if line.startswith("## "):
            in_block = line.startswith("## Enumerations")
        elif in_block and line.startswith("- `AiTag.Tag`"):
            body = line.split("): ", 1)[1].split(" (", 1)[0]
            break
    out: dict[int, str] = {}
    for item in filter(None, (part.strip() for part in body.split(","))):
        ordinal, _, name = item.partition(" ")
        if not ordinal.isdigit() or not name.isidentifier():
            raise ValueError(f"AiTag item '{item}' is not '<ordinal> <NAME>'")
        if int(ordinal) in out:
            raise ValueError(f"AiTag ordinal {ordinal} listed twice")
        out[int(ordinal)] = name
    return out


def check_ai_tags(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """UX-43: godot/content/ui/ai_tags.json (schema ai_tags) has exactly one entry per ordinal of the sim_ai/MODULE.md
    AiTag bullet, with the same name, no extra ordinal and no repeated id."""
    path = root / AI_TAGS_JSON
    if not path.is_file():
        return
    data = load_json(path, rep, AI_TAGS_JSON)
    if data is None:
        return
    if "ai_tags" in stems:
        validate(val, rep, AI_TAGS_JSON, data, "ai_tags")
    module = root / AI_TAG_MODULE
    if not module.is_file():
        rep.add(AI_TAGS_JSON, f"{AI_TAG_MODULE} missing: cannot check the AiTag ordinals against it")
        return
    try:
        enum = module_ai_tags(module.read_text(encoding="utf-8"))
    except ValueError as exc:
        rep.add(AI_TAG_MODULE, str(exc))
        return
    if not enum:
        rep.add(AI_TAG_MODULE, "no AiTag.Tag bullet in the 'Enumerations' block")
        return
    entries = data.get("tags", []) if isinstance(data, dict) else []
    seen: dict[Any, dict] = {}
    ids: set[str] = set()
    for i, entry in enumerate(entries):
        if not isinstance(entry, dict):
            continue
        where = f"{AI_TAGS_JSON}:/tags/{i}"
        ordinal = entry.get("ordinal")
        if ordinal in seen:
            rep.add(where, f"ordinal {ordinal} listed twice")
        seen[ordinal] = entry
        if ordinal not in enum:
            rep.add(where, f"ordinal {ordinal} has no AiTag.Tag member in {AI_TAG_MODULE} (extra entry)")
        elif entry.get("name") != enum[ordinal]:
            rep.add(where, f"ordinal {ordinal} is named '{entry.get('name')}', the enum says '{enum[ordinal]}'")
        if entry.get("id") in ids:
            rep.add(f"{where}/id", f"id '{entry.get('id')}' is used twice")
        ids.add(entry.get("id"))
    for ordinal in sorted(set(enum) - set(seen)):
        rep.add(AI_TAGS_JSON, f"ordinal {ordinal} ({enum[ordinal]}) of {AI_TAG_MODULE} has no entry")


def run_examples(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    ex_dir = root / "docs/examples"
    files = {p.relative_to(ex_dir).as_posix() for p in ex_dir.rglob("*.json")} if ex_dir.is_dir() else set()
    manifest_path = root / "tools/doc_example_schemas.json"
    manifest = load_json(manifest_path, rep, "tools/doc_example_schemas.json") if manifest_path.is_file() else {}
    entries: dict[str, dict] = (manifest or {}).get("examples", {})
    for name in sorted(files - set(entries)):
        rep.add(f"docs/examples/{name}", "not mapped in tools/doc_example_schemas.json")
    for name, spec in sorted(entries.items()):
        rel = f"docs/examples/{name}"
        if name not in files:
            rep.add("tools/doc_example_schemas.json", f"maps '{name}', which does not exist under docs/examples/")
            continue
        rep.counts["examples"] += 1
        text = (ex_dir / name).read_text(encoding="utf-8")
        member = spec.get("fragment_member")
        try:
            data = parse_json("{" + text + "}")[member] if member else parse_json(text)
        except (ValueError, KeyError) as exc:
            rep.add(rel, f"invalid JSON: {exc}")
            continue
        stem = spec.get("schema")
        if stem is None:
            rep.counts["parse_only"] += 1
            if not spec.get("reason"):
                rep.add("tools/doc_example_schemas.json", f"'{name}' has no schema and no reason")
            continue
        if stem not in stems:
            rep.add("tools/doc_example_schemas.json", f"'{name}' names unknown schema '{stem}'")
            continue
        envelope = spec.get("keyed_envelope")
        if envelope is not None:
            for key, body in sorted(data.items()):
                validate(val, rep, f"{rel}:/{key}", {**envelope, "id": key, **body}, stem, spec.get("pointer", ""))
        else:
            validate(val, rep, rel, data, stem, spec.get("pointer", ""))
        if stem == "mission":
            check_mission_scripts(rep, root, rel, data)
        if stem == "map_recipe" and not spec.get("pointer"):
            check_recipe_ids(rep, rel, data)
        if stem == "ships" and isinstance(data, dict):
            check_hover_floor(rep, f"{rel}:", data, gravity_of(root))


def run_scenarios(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """TA-33: godot/test/sim/scenarios/*.json against sim_scenario.schema.json; id = file stem, planned needs a
    reason, active needs ticks and something that can fail, and no tick past the end of the run."""
    if "sim_scenario" not in stems:
        return
    for path in sorted((root / "godot/test/sim/scenarios").glob("*.json")):
        rel = path.relative_to(root).as_posix()
        rep.counts["scenarios"] += 1
        data = load_json(path, rep, rel)
        if data is None:
            continue
        validate(val, rep, rel, data, "sim_scenario")
        if not isinstance(data, dict):
            continue
        if data.get("id") != path.stem:
            rep.add(f"{rel}:/id", f"id '{data.get('id')}' must equal the file stem '{path.stem}'")
        if data.get("status") == "planned":
            if not data.get("planned_reason"):
                rep.add(f"{rel}:/planned_reason", "a planned scenario must say which feature is missing")
            continue
        ticks = data.get("ticks")
        if not isinstance(ticks, int):
            rep.add(f"{rel}:/ticks", "an active scenario needs ticks")
            continue
        if not data.get("events") and not data.get("checks"):
            rep.add(rel, "an active scenario needs events or checks (otherwise nothing can fail)")
        for key in ("script", "events", "checks"):
            for i, item in enumerate(data.get(key, [])):
                at = item.get("at", item.get("tick")) if isinstance(item, dict) else None
                if isinstance(at, int) and at > ticks:
                    rep.add(f"{rel}:/{key}/{i}", f"tick {at} is after the end of the run ({ticks})")


SCREENS_JSON = "godot/content/ui/screens.json"


def check_screens(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """TA-75: godot/content/ui/screens.json against screens.schema.json; the three loading weights are each >= 0 with a total > 0 (loading_model.gd progress01 divides by the total)."""
    path = root / SCREENS_JSON
    if not path.is_file():
        return
    data = load_json(path, rep, SCREENS_JSON)
    if data is None:
        return
    if "screens" in stems:
        validate(val, rep, SCREENS_JSON, data, "screens")
    if isinstance(data, dict):
        weights = [data.get(k) for k in ("loading_map_weight", "loading_prewarm_weight", "loading_ready_weight")]
        if all(isinstance(w, (int, float)) and not isinstance(w, bool) for w in weights) and sum(weights) <= 0.0:
            rep.add(f"{SCREENS_JSON}:/loading_map_weight", f"the three loading_*_weight values need a total > 0 and each >= 0 (progress01 divides by the total)")


ALERTS_JSON = "godot/content/ui/alerts.json"
PINGS_JSON = "godot/content/ui/pings.json"
GLYPHS_JSON = "godot/content/ui/glyphs.json"
CAMERA_JSON = "godot/content/ui/camera.json"
VFX_PREWARM_JSON = "godot/content/vfx_prewarm.json"
ONBOARDING_JSON = "godot/content/ui/onboarding.json"
ICONS_JSON = "godot/content/ui/icons.json"
ICON_ATLAS_JSON = "godot/assets/ui/icons_atlas.json"
ALERT_KIND_GD = "godot/src/sim/alert_kind.gd"
# R0 B.3 / C2-39: QuickPing.Kind, frozen ordinals (06 s9.5 wheel entries).
PING_KIND_NAMES = ["ATTACK_HERE", "DEFEND_HERE", "NEED_ESCORT", "ENEMY_BOMBERS", "ON_MY_WAY", "NEED_ICE", "THANKS",
                   "RETREAT", "WING_FORM", "WING_ATTACK", "WING_RELEASE", "NEED_SUPPLY"]


def gd_enum_names(text: str, enum_name: str) -> list[str]:
    """Member names of `enum <enum_name> { ... }` in a GDScript file, declaration order (index = ordinal)."""
    code = "\n".join(line.split("#", 1)[0] for line in text.splitlines())
    match = re.search(r"enum\s+" + re.escape(enum_name) + r"\s*\{([^}]*)\}", code)
    if match is None:
        raise ValueError(f"no `enum {enum_name} {{ ... }}`")
    names = [part.split("=", 1)[0].strip() for part in match.group(1).split(",")]
    return [n for n in names if n]


def check_alerts(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """UX-08 / 06 s7.4 (A11Y-11): alerts.json (schema alerts) maps every AlertKind ordinal of sim/alert_kind.gd exactly
    once; the name at each ordinal matches the enum and the id is `alert.<name lower>`."""
    path = root / ALERTS_JSON
    if not path.is_file():
        return
    data = load_json(path, rep, ALERTS_JSON)
    if data is None:
        return
    if "alerts" in stems:
        validate(val, rep, ALERTS_JSON, data, "alerts")
    gd = root / ALERT_KIND_GD
    if not gd.is_file():
        rep.add(ALERT_KIND_GD, "AlertKind enum holder is missing (R0 B.3)")
        return
    try:
        names = gd_enum_names(gd.read_text(encoding="utf-8"), "Kind")
    except ValueError as exc:
        rep.add(ALERT_KIND_GD, str(exc))
        return
    entries = data.get("alerts") if isinstance(data, dict) else None
    if not isinstance(entries, list):
        return
    kinds = [e.get("kind") for e in entries if isinstance(e, dict)]
    for ordinal, name in enumerate(names):
        count = sum(1 for k in kinds if k == ordinal and not isinstance(k, bool))
        if count != 1:
            rep.add(f"{ALERTS_JSON}:/alerts", f"AlertKind {ordinal} {name} must be mapped exactly once (06 s7.4, A11Y-11), got {count}")
    for i, e in enumerate(entries):
        if not isinstance(e, dict) or not isinstance(e.get("kind"), int) or isinstance(e.get("kind"), bool):
            continue
        k = e["kind"]
        if not 0 <= k < len(names):
            rep.add(f"{ALERTS_JSON}:/alerts/{i}/kind", f"kind {k} is not an AlertKind ordinal (0-{len(names) - 1})")
        elif e.get("name") != names[k] or e.get("id") != f"alert.{names[k].lower()}":
            rep.add(f"{ALERTS_JSON}:/alerts/{i}", f"kind {k} must carry name {names[k]} and id alert.{names[k].lower()}")


def check_pings(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """UX-08 / 06 s9.5 / R0 B.3 C2-39: pings.json (schema pings) lists the twelve QuickPing.Kind entries in frozen
    ordinal order with names equal to PING_KIND_NAMES and ids `ping.<name lower>` (i18n keys, no literal text)."""
    path = root / PINGS_JSON
    if not path.is_file():
        return
    data = load_json(path, rep, PINGS_JSON)
    if data is None:
        return
    if "pings" in stems:
        validate(val, rep, PINGS_JSON, data, "pings")
    entries = data.get("pings") if isinstance(data, dict) else None
    if not isinstance(entries, list):
        return
    if len(entries) != len(PING_KIND_NAMES):
        rep.add(f"{PINGS_JSON}:/pings", f"must hold {len(PING_KIND_NAMES)} QuickPing.Kind entries, got {len(entries)}")
    for i, name in enumerate(PING_KIND_NAMES):
        if i >= len(entries) or not isinstance(entries[i], dict):
            continue
        e = entries[i]
        if e.get("ordinal") != i or e.get("name") != name or e.get("id") != f"ping.{name.lower()}":
            rep.add(f"{PINGS_JSON}:/pings/{i}", f"ordinal {i} must be name {name} with id ping.{name.lower()}")


def check_ui_schema(val: Validator, rep: Report, root: Path, stems: set[str], rel: str, stem: str) -> None:
    """UX-08: an existing content/ui file validated against its shape schema (tools/schemas/<stem>.schema.json)."""
    path = root / rel
    if not path.is_file():
        return
    data = load_json(path, rep, rel)
    if data is not None and stem in stems:
        validate(val, rep, rel, data, stem)


def icon_refs(data: Any) -> list[tuple[str, str]]:
    """(json pointer, icon id) for every id in an icons.json document."""
    out: list[tuple[str, str]] = []
    for group, body in (data.items() if isinstance(data, dict) else []):
        if group.startswith("_"):
            continue
        items = enumerate(body) if isinstance(body, list) else (body.items() if isinstance(body, dict) else [])
        out += [(f"/{group}/{k}", v) for k, v in items if isinstance(v, str)]
    return out


def check_icons(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """ART-20: content/ui/icons.json against icons.schema.json, and every id must be a cell of icons_atlas.json."""
    check_ui_schema(val, rep, root, stems, ICONS_JSON, "icons")
    path = root / ICONS_JSON
    if not path.is_file():
        return
    data = load_json(path, rep, ICONS_JSON)
    atlas = load_json(root / ICON_ATLAS_JSON, rep, ICON_ATLAS_JSON) if (root / ICON_ATLAS_JSON).is_file() else None
    if not isinstance(atlas, dict) or not isinstance(atlas.get("icons"), dict):
        rep.add(ICON_ATLAS_JSON, "missing or without an icons table (python tools/art/build_icon_atlas.py)")
        return
    for ptr, iid in icon_refs(data):
        if iid not in atlas["icons"]:
            rep.add(f"{ICONS_JSON}:{ptr}", f"dangling icon id '{iid}': not in {ICON_ATLAS_JSON}")


def run_dup_sweep(rep: Report, root: Path, skip: set[str]) -> None:
    """TA-75: every other JSON under godot/content/ (ui, locale, maps meta/features, missions, ...) parses without a
    duplicate object key; the files loaded above already did."""
    base = root / "godot/content"
    for path in sorted(base.rglob("*.json")) if base.is_dir() else []:
        rel = path.relative_to(root).as_posix()
        if rel not in skip and not rel.startswith("godot/content/defs/") and not (rel.startswith("godot/content/maps/") and rel.endswith("/recipe.json")):
            load_json(path, rep, rel)


def check_campaign(val: Validator, rep: Report, root: Path, stems: set[str]) -> None:
    """GD-29: godot/content/campaign/*.json (MissionDef, 02 s16.3) against mission.schema.json; no files is fine."""
    for path in sorted((root / "godot/content/campaign").glob("*.json")):
        rel = path.relative_to(root).as_posix()
        data = load_json(path, rep, rel)
        if data is not None and "mission" in stems:
            validate(val, rep, rel, data, "mission")
            check_mission_scripts(rep, root, rel, data)


def run(root: Path) -> Report:
    rep = Report()
    schema_dir = root / "tools/schemas"
    store = SchemaStore(schema_dir)
    val = Validator(store)
    stems = run_schemas(store, rep, schema_dir)
    run_defs(val, rep, root, stems)
    check_ai_tags(val, rep, root, stems)
    check_screens(val, rep, root, stems)
    check_alerts(val, rep, root, stems)
    check_pings(val, rep, root, stems)
    check_ui_schema(val, rep, root, stems, GLYPHS_JSON, "glyphs")
    check_ui_schema(val, rep, root, stems, CAMERA_JSON, "camera")
    check_ui_schema(val, rep, root, stems, VFX_PREWARM_JSON, "vfx_prewarm")
    check_icons(val, rep, root, stems)
    check_ui_schema(val, rep, root, stems, ONBOARDING_JSON, "onboarding")
    check_campaign(val, rep, root, stems)
    check_ping_names(rep, root)
    run_dup_sweep(rep, root, {AI_TAGS_JSON, SCREENS_JSON, ALERTS_JSON, PINGS_JSON, GLYPHS_JSON, CAMERA_JSON, VFX_PREWARM_JSON, ICONS_JSON, ICON_ATLAS_JSON, ONBOARDING_JSON,
                              "godot/content/biome_ramps.json"})
    run_examples(val, rep, root, stems)
    run_scenarios(val, rep, root, stems)
    return rep


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--print-hash", action="store_true", help="print the content hash and exit")
    ap.add_argument("--root", type=Path, default=ROOT, help="repository root (default: this checkout)")
    args = ap.parse_args(argv)
    try:
        if args.print_hash:
            print(content_hash(args.root.resolve() / "godot/content/defs"))
            return 0
        rep = run(args.root.resolve())
    except (OSError, KeyError, HashError, ValueError) as exc:
        print(f"validate_content: {exc}", file=sys.stderr)
        return 2
    for line in rep.errors:
        print(line)
    c = rep.counts
    digest = ""
    if not any("invalid JSON" in e for e in rep.errors):
        try:
            digest = content_hash(args.root.resolve() / "godot/content/defs")
        except (OSError, ValueError) as exc:
            print(f"godot/content/defs: content hash failed: {exc}")
            return 1
    status = "FAIL" if rep.errors else "ok"
    print(f"validate_content: {c['schemas']} schemas, {c['defs']} def files, {c['maps']} map recipes, "
          f"{c['examples']} doc examples ({c['examples'] - c['parse_only']} schema-validated, {c['parse_only']} parse-only), "
          f"{c['scenarios']} sim scenarios: "
          f"{status}" + (f", content_hash {digest}" if digest else "") + (f", {len(rep.errors)} violations" if rep.errors else ""))
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main())
