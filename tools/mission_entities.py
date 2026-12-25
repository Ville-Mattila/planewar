"""Cross-file rules of a campaign mission's `entities` (02 s16.3, R0 B.41 A-195 (5); GD-64), run by tools/validate_content.py.

The schema checks shapes; `MissionEntities` (godot/src/content/mission_entities.gd) repeats at load what a mission file can
show alone. Here: def ids and kinds, slots, map features, `dock`, `after`, one Core per slot, tags against map feature ids.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

DEFS = "godot/content/defs"
MAPS = "godot/content/maps"
KIT_DOCKS = ("core", "shipyard")
FILES = {"ships": "ship", "ground_units": "ground", "structures": "structure", "towers": "structure"}


def _load(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None   # its own schema run or the duplicate-key sweep reports a broken file


def _dicts(node: Any) -> list[dict]:
    return [e for e in node if isinstance(e, dict)] if isinstance(node, list) else []


def def_kinds(root: Path) -> tuple[dict[str, str], set[str]]:
    """({entity def id: ship | ground | structure}, ids of the structures a ship can stand on)."""
    kinds: dict[str, str] = {}
    pads: set[str] = set()
    for stem, kind in FILES.items():
        data = _load(root / DEFS / f"{stem}.json")
        for d in _dicts(data.get(stem) if isinstance(data, dict) else data):
            kinds[d.get("id", "")] = kind
            if d.get("pads") or d.get("launch_pad"):
                pads.add(d.get("id", ""))
    return kinds, pads


def map_ids(root: Path, map_id: Any) -> tuple[set[str], set[int]] | None:
    """(ids of nodes[] and named_features[], start slots) of the baked map, None when it is not baked in this tree."""
    data = _load(root / MAPS / str(map_id) / "features.json")
    if not isinstance(data, dict):
        return None
    ids = {e.get("id") for key in ("nodes", "named_features") for e in _dicts(data.get(key))}
    return ids, {e.get("slot") for e in _dicts(data.get("start_slots"))}


def declared_tags(mission: Any) -> set[str]:
    """Every `tag` of the mission's `entities`."""
    return {e["tag"] for e in _dicts(mission.get("entities")) if isinstance(e.get("tag"), str)} if isinstance(mission, dict) else set()


def _team_of(mission: dict, slot: Any) -> int:
    for n, team in enumerate(mission.get("teams") or []):
        if isinstance(team, list) and slot in team:
            return n
    return -1


def _timed(e: dict) -> bool:
    return "at_s" in e or "after" in e


def check(rep: Any, root: Path, rel: str, mission: Any) -> None:
    """Adds one finding per broken rule to `rep`; a tree without def files or baked maps skips what needs them."""
    if not isinstance(mission, dict):
        return
    slots = [s for team in mission.get("teams") or [] if isinstance(team, list) for s in team]
    rules = mission.get("rules")
    kit = rules.get("start_kit") if isinstance(rules, dict) else None
    kit_slots = kit if isinstance(kit, list) else slots
    for s in kit_slots:
        if s not in slots:
            rep.add(f"{rel}:/rules/start_kit", f"slot {s} is on no team")
    kinds, pads = def_kinds(root)
    ids = map_ids(root, mission.get("map"))
    if ids is None and list((root / MAPS).glob("*/features.json")):
        rep.add(f"{rel}:/map", f"map '{mission.get('map')}' has no features.json")
    objectives = {o.get("id") for o in _dicts(mission.get("objectives"))}
    cores = list(kit_slots)
    seen: dict[str, dict] = {}
    for n, e in enumerate(mission.get("entities") or []):
        if not isinstance(e, dict):
            continue
        where = f"{rel}:/entities/{n}"
        place = e.get("place") if isinstance(e.get("place"), dict) else {}
        _check_entry(rep, where, mission, e, place, slots, kinds, objectives)
        _check_anchor(rep, where, place, ids)
        if "dock" in place and "def" in e:
            _check_dock(rep, where, mission, e, str(place["dock"]), seen, kit_slots, kinds, pads)
        if e.get("def") == "core":
            cores.append(e.get("slot"))
            if _timed(e):
                rep.add(where, "a Core is placed before the first tick (no at_s, no after)")
        tag = e.get("tag")
        if tag is not None:
            if tag in seen:
                rep.add(f"{where}/tag", f"duplicate tag '{tag}'")
            if ids is not None and tag in ids[0]:
                rep.add(f"{where}/tag", f"tag '{tag}' is a feature id of map '{mission.get('map')}'")
            seen[tag] = e
    for s in slots:
        if cores.count(s) != 1:
            rep.add(f"{rel}:/teams", f"slot {s} has {cores.count(s)} Cores, not 1 (rules.start_kit and entities)")


def _check_entry(rep: Any, where: str, mission: dict, e: dict, place: dict, slots: list, kinds: dict[str, str], objectives: set) -> None:
    if "at_s" in e and "after" in e:
        rep.add(where, "at_s and after exclude each other")
    if "delay_s" in e and "after" not in e:
        rep.add(f"{where}/delay_s", "delay_s needs after")
    if "after" in e and e["after"] not in objectives:
        rep.add(f"{where}/after", f"unknown objective '{e['after']}'")
    if ("bearing_deg" in place) != ("distance_m" in place):
        rep.add(f"{where}/place", "bearing_deg and distance_m go together")
    if "def" not in e:
        if "dock" in place:
            rep.add(f"{where}/place/dock", "a place-only entry has no dock")
        return
    if e.get("slot") not in slots:
        rep.add(f"{where}/slot", f"slot {e.get('slot')} is on no team")
    if not kinds:
        return
    kind = kinds.get(e["def"])
    if kind is None:
        rep.add(f"{where}/def", f"unknown entity def '{e['def']}'")
    elif kind == "ship":
        if ((place.get("alt_m") or 0) > 0) == ("dock" in place):
            rep.add(f"{where}/place", "a ship has either alt_m > 0 or dock")
    elif "alt_m" in place or "dock" in place:
        rep.add(f"{where}/place", f"'{e['def']}' is not a ship: no alt_m, no dock")


def _check_anchor(rep: Any, where: str, place: dict, ids: tuple[set[str], set[int]] | None) -> None:
    if ids is None:
        return
    if "feature" in place and place["feature"] not in ids[0]:
        rep.add(f"{where}/place/feature", f"unknown map feature '{place['feature']}'")
    if "slot" in place and place["slot"] not in ids[1]:
        rep.add(f"{where}/place/slot", f"the map has no start slot {place['slot']}")


def _check_dock(rep: Any, where: str, mission: dict, e: dict, dock: str, seen: dict[str, dict], kit_slots: list,
                kinds: dict[str, str], pads: set[str]) -> None:
    where = f"{where}/place/dock"
    if not dock.startswith("tag:"):
        if dock not in KIT_DOCKS or e.get("slot") not in kit_slots:
            rep.add(where, f"'{dock}' is neither tag:<tag> nor core / shipyard of a slot in start_kit")
        return
    pad = seen.get(dock[4:])
    if pad is None:
        rep.add(where, f"'{dock}' names no earlier entry")
        return
    if "def" not in pad or (kinds and pad["def"] not in pads):
        rep.add(where, f"'{dock}' is not a structure with a pad")
    if _team_of(mission, pad.get("slot")) != _team_of(mission, e.get("slot")):
        rep.add(where, f"'{dock}' belongs to another team")
    if _timed(pad) and not _timed(e):
        rep.add(where, f"'{dock}' is placed later than the ship")
