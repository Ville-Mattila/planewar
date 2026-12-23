# sim_ai/adjutant - MODULE.md

Contract for `godot/src/sim_ai/adjutant/**`: the Adjutant profiles and the disconnect caretaker (05 s8, s9; R0 O-6, C3-07,
C3-10); AI-29. Sub-module of `sim_ai` (R0 B.9 A-21 split pattern): `sim_ai/MODULE.md` keeps `AiDriver`'s
`set_adjutant_runner`, `adjutant` and `set_adjutant`. A change to "Public API" or "Invariants" is a contract change:
contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Run a human slot's economy and replenishment under its `SET_ADJUTANT` profile, and the caretaker after a disconnect; feed alerts. Not: the protocol check of `SET_ADJUTANT` (`server`, V-ADJ), mission objective tags and medal caps (`campaign`). |
| Lane owner tier | Opus (sim_ai lane) |
| May depend on | `core`, `content`, `sim`, `sim_ai` (commander, perception) |
| Must never touch | Nodes, `net`, `presentation`, `ui`; no `await`, signals, `Thread`, autoloads; never an entity the team does not see |
| Autoloads used | None |
| Status | implemented (AI-29). Rows `adjutant_assist`, `adjutant_caretaker`, `adjutant_economy` of `bot_profiles.json`; the caretaker's delay is `match_rules.json` `reconnect_grace_s`. |

## Public API

```gdscript
class_name AdjutantParams extends RefCounted     # the three rows, indexed by SET_ADJUTANT.profile
const NONE: int; const ASSIST: int; const CARETAKER: int; const ECONOMY: int; const PROFILE_IDS: PackedStringArray
const TOGGLE_ECONOMY: int; const TOGGLE_REPLENISH: int; const TOGGLE_DEFENCE: int; const TOGGLE_EXPAND: int; const TOGGLES_ALL: int   # TOGGLES_ALL with ASSIST = the campaign assist mode
const DO_HARVEST: int; const DO_REQUEUE: int; const DO_MILITARY: int
var governor: GovernorParams; var period_ticks: PackedInt32Array; var ore_reserve: PackedInt32Array; var ice_reserve: PackedInt32Array; var grace_ticks: int
static func from_content(c: ContentSet, book: BookParams) -> AdjutantParams   # null without the three rows
func rules_of(p: int, toggles: int) -> int      # EconomyManager.RULE_* mask
func jobs_of(p: int, toggles: int) -> int       # DO_* mask

class_name Adjutant extends RefCounted           # one per session; AiDriver calls step each tick
const FORMAT: int; const STAGGER: int; const WORKERS: int; const FIELDS: int
const SEEN: int; const SEEN_TOG: int; const BASE: int; const BASE_TOG: int; const DOWN: int; const ACTIVE: int; const HIGH: int; const QUEUED_AT: int; const TEAM: int   # per-slot S4 int indices
var prm: AdjutantParams; var economy: EconomyManager; var military: MilitaryManager; var governor: CommandGovernor; var host: CommanderHost; var st_thinks: int
func _init(params: AdjutantParams, content: ContentSet, sites: MapSites, book: BookParams, eco: EconomyParams, mil: MilitaryParams, bot_economy: EconomyManager) -> void   # `eco` is owned (its expand_units are replaced)
func bind_intel(intel: TeamIntel) -> void
func set_profile(slot: int, profile: int, toggles: int) -> void   # the system path (AiDriver.set_adjutant); -1 off
func profile_of(slot: int) -> int;  func caretaker(slot: int) -> bool   # as of the last step
func step(tick: int, view: SimView, sink: CommandSink) -> void
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool   # S4; empty while unused
```

## Invariants

- AD1: the profile in force is the player's `SimView.player_state` `adjutant_profile` / `adjutant_toggles`, or the last
  `set_profile`; a change of the player's replaces it. Only a human slot still in the match has one.
- AD2: a slot disconnected for `grace_ticks` runs `CARETAKER` from that tick (`disconnect_tick + grace_ticks`) until the
  first tick it is connected again; nothing is handed back (its effects are ordinary orders and queue entries).
- AD3: it only appends. No CANCEL, no TOGGLE_AUTO_REPLENISH (a unit with a player target is left to the sim), no spend
  below the row's `ore_reserve` / `ice_reserve`, at most the row's commands per minute (`CommandGovernor`).
- AD4: PRODUCE is Harvesters and Haulers only: the Harvester count (economy toggle) and lost ones (replenish toggle: up
  to the most seen), one at a time.
- AD5: ORDERs: the caretaker's GUARD on a threatened own structure, only for fighters with no order or with the
  caretaker's own earlier GUARD; with the expand toggle, a MOVE of an idle Harvester or Hauler to the Outpost site. No
  other ORDER to a combat unit. The economy profile builds no tower, Outpost or Ice Extractor.
- AD6: every accepted BUILD / PRODUCE / GUARD / MOVE raises `CommandSinkBase.adjutant_alert` (subject = the def queued,
  placed or guarded; an Expansion MOVE names the Outpost).
- AD7: toggles the row forbids are ignored; the caretaker ignores toggles. It reads the team's Perception and ThreatMap
  only (and starts that team's intel if no bot tracks it).
- AD8: per tick one slot's `player_state` is read (round robin) plus every disconnected slot's.

## Test entry points

`godot/test/unit/sim_ai/adjutant/` (`test_adjutant_params.gd`, `test_adjutant.gd`); scenarios `godot/test/sim/ai/`:
`test_sc45_adjutant_never_orders_combat.gd` (SC-45), `test_sc46_caretaker_after_disconnect.gd` (SC-46),
`test_ai29_adjutant_perf.gd`; SC-49 is `godot/test/net/server/test_protocol_validator.gd`. Fixture `ai29_kit.gd`.
