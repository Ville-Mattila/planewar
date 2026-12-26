# campaign - MODULE.md

Contract for `godot/src/campaign/**` (02 s16.3; GD-29). A change to "Public API" or "Invariants" is a contract change: update
the contract tests first, in the same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines. GD-29 lands the
runtime; GD-30 / GD-31 add the mission JSON files, UX-36 the tutorial beats, AI-34 the bot scripts.

| Field | Value |
|---|---|
| Responsibility | Runs one campaign mission: objective states, fail conditions, dialogue triggers and the assist options. Reads `SimView` and the tick's `SimEvent`s; acts only through `Command`s on a `CommandSinkBase`. Does not own the mission files' schema class (`MissionDef`, content), bot scripts (`sim_ai` `ScriptedDirector`), strings (`ui/i18n`), medals' scoring or the mission-select screen. |
| Lane owner tier | Sonnet (runtime) / Haiku (mission JSON) |
| May depend on | `core`, `content`, `ui`; sim types `Command`, `CommandResult`, `SimEvent`, `SimView`, `CommandSinkBase` (`tools/deps.json`) |
| Must never touch | `sim` internals, `sim_ai`, `net`; no Nodes, no signals, no `await` |
| Autoloads used | `ContentDB` (def name -> id, `rules.tick_hz`; both overridable for tests) |
| Status | GD-29 implemented: 22 objective kinds, 6 fail kinds, DIALOGUE triggers, Commander-assist (Adjutant) command, Pilot-assist credit rule. GD-64: `serialize` / `deserialize`, `MissionPlaces` |

## Public API

Anything not listed is private (prefix `_`). The kinds, params and names are 02 s16.3; `MissionDef` (content/MODULE.md) validates them.

```gdscript
class_name MissionRuntime extends RefCounted                                 # 02 s16.3 (R0 C2-04)
enum Result { RUNNING, WON, LOST }
func _init(mission: MissionDef, sink: CommandSinkBase) -> void               # a def with errors never runs: result() LOST, load_error() set
func on_tick(view: SimView, events: Array[SimEvent]) -> void                 # once per tick, after the sim step, with that tick's events
func objective_states() -> Array[ObjectiveState]
func result() -> MissionRuntime.Result
func set_assists(enabled: PackedStringArray) -> void                         # "economy", "pilot": only options the mission offers count; before the first tick
func set_features(features: Dictionary) -> void                              # StringName -> Vector3 world position of a map feature
func set_def_resolver(resolver: Callable) -> void                            # StringName -> int; default ContentDB.def_index
func set_assist_window_s(seconds: float) -> void                              # A-221; default scoring.json assist.window_s
func on_camera_tier(tier: StringName) -> void                                # ui reports "chase" / "tactical" / "commander" (CAMERA_TIER)
func load_error() -> String
func lost_by() -> StringName                                                 # fail kind or required objective id that lost the mission
func assist_used() -> bool                                                   # an offered assist option is on: medal caps at silver (C3-10)
func elapsed_s() -> float
func take_dialogue() -> PackedStringArray                                    # keys of DIALOGUE triggers fired since the last call
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool   # GD-64 (C11): the state between two ticks; false and no change for other bytes; features and resolver are the host's to set again
class_name MissionStateIo extends RefCounted                                   # GD-64: the bytes behind them (FORMAT u8, SHA-256, body)
const FORMAT: int
static func write(rt: MissionRuntime) -> PackedByteArray;  static func read(rt: MissionRuntime, bytes: PackedByteArray) -> bool
class_name MissionPlaces extends RefCounted                                  # GD-64 (R0 A-195 (2)): `entities[].place` -> directions; the map's parsed features.json and EconomyDef.start_adjacent_dist_m in
var errors: PackedStringArray                                                # unresolved features / start slots
func _init(mission: MissionDef, map_features: Dictionary, kit_adjacent_m: float) -> void
func size() -> int;  func tag(i: int) -> StringName;  func dir(i: int) -> Vector3;  func facing(i: int) -> Vector3;  func alt_m(i: int) -> float   # per entry; dir ZERO = unresolved
func positions(height_at: Callable) -> Dictionary                            # for set_features: map features and tags, StringName -> world position
static func offset(from: Vector3, bearing_deg: float, metres: float) -> Vector3;  static func tangent(at: Vector3, bearing_deg: float) -> Vector3
class_name ObjectiveState extends RefCounted                                 # what the "Mission objectives" widget reads
enum Status { PENDING, DONE, FAILED }
var id: StringName; var kind: StringName; var optional: bool; var assist: StringName; var constraint: bool
var status: Status; var progress: float; var done_at_s: float; var params: Dictionary
var count: int; var index: int; var acc_s: float; var phase: int; var seen: Dictionary   # evaluator scratch
func is_pending() -> bool;  func complete(t_s: float) -> void;  func fail() -> void
func set_ratio(have: float, need: float) -> void
class_name MissionContext extends RefCounted                                 # one tick's inputs for the evaluators
var view: SimView; var events: Array[SimEvent]; var t_s: float; var dt_s: float; var tick_hz: int; var slot: int; var team: int
var teams: PackedInt32Array; var features: Dictionary; var def_resolver: Callable; var camera_tier: StringName
var tiers_seen: Dictionary; var pilot_assist: bool; var window_ticks: int; var marks: Dictionary; var snap: MissionSnapshot; var stock: Vector3; var prev_stock: Vector3; var has_prev: bool
func def_id_of(name: Variant) -> int;  func def_param(p: Dictionary, key: String) -> int;  func feature(name: Variant) -> Vector3
func near(p: Dictionary, at: Vector3) -> bool;  func num(p: Dictionary, key: String, fallback: float) -> float
func count_param(p: Dictionary) -> int;  func altitude(at: Vector3) -> float
func owner_of(id: int) -> int;  func def_of_id(id: int) -> int;  func possessed_ships() -> PackedInt32Array
class_name PilotMarks extends RefCounted                                      # A-221: the player's recent hits (victim id -> tick)
static func read(states: Array[ObjectiveState], ctx: MissionContext) -> void;  static func covers(ctx: MissionContext, death: SimEvent) -> bool
static func drop(states: Array[ObjectiveState], ctx: MissionContext) -> void
class_name MissionSnapshot extends RefCounted                                # def / owner / team of live entities as of the previous tick, and `gone` for the dead
var info: Dictionary; var poss: Dictionary; var cargo: Dictionary; var prev_cargo: Dictionary; var ids: PackedInt32Array; var gone: Dictionary
func refresh(view: SimView, teams: PackedInt32Array) -> void
func has(id: int) -> bool;  func def_of(id: int) -> int;  func owner_of(id: int) -> int;  func team_of(id: int) -> int
func possessor_of(id: int) -> int;  func count(def_id: int, team: int, owner: int) -> int
class_name ObjectiveEvents extends RefCounted                                # TAKE_OFF LAND DESTROY BUILD PRODUCE CAPTURE POSSESS RELEASE DOCK_IN TOW_SALVAGE NO_EVENT CAMERA_TIER
static func step(st: ObjectiveState, ctx: MissionContext) -> void
class_name ObjectiveStates extends RefCounted                                # REACH_GATES CLIMB_TO PROTECT HAVE_UNITS INCOME_RATE STOCKPILE POWER_RATIO HOLD ORDER SURVIVE_UNTIL
static func step(st: ObjectiveState, ctx: MissionContext) -> void
class_name MissionFails extends RefCounted                                   # CORE_LOST ALLY_CORE_LOST ENTITY_LOST ENEMY_DELIVERS POWER_BELOW TIME_UP
static func step_events(st: ObjectiveState, ctx: MissionContext) -> void
static func step_state(st: ObjectiveState, ctx: MissionContext) -> void
```

```gdscript
class_name OnboardingBridge extends RefCounted                               # UX-36: objective states and result -> ui/tutorial prompter
static func sync(prompter: OnboardingPrompter, states: Array[ObjectiveState], result: MissionRuntime.Result) -> void
```

## Tutorial acceptance table (GD-30 + UX-36, 02 s16.2)

The machine-readable rows are `missions[].objectives` in `godot/content/ui/onboarding.json`. A mission file must carry the
same ids, kinds, listed params and `optional` flags (GD-30 adds gate positions, radius, filters, fail, triggers, medals);
`test_onboarding_beats.gd` checks every mission file that exists.

| Mission | Required (in beat order) | Optional / constraint | Pass (02 s16.2) |
|---|---|---|---|
| `m01_landfall` | `o_take_off`, `o_rings` (3 gates), `o_uplink` (1500 then below 1200), `o_dock` (LAND any), `o_release` (2 releases), `o_camera` (commander) | `opt_manual_land`, `opt_ace_land`; par 480 s | scripted player <= 10 min; novice median <= 12 min; >= 80 % dock within 3 tries |
| `m02_two_kill_speeds` | `o_drones` 4, `o_beacons` 3, `o_rearm`, `o_intercept` 2 | `o_harvester` PROTECT | scripted player; gun kill, bomb kill and flip each by >= 90 % of novices |
| `m03_hands_off` | `o_release`, `o_solar`, `o_turret`, `o_queue`, `o_raiders` 3, `o_bomber_1`, `o_escort`, `o_bomber_2` (cumulative 2) | `o_convoy` PROTECT 2 | scripted player; fail conditions in negative runs; median first session <= 25 min |

No objective kind covers the M1 alert jump or the M2 flip lock-break: the prompts wait for `client:alert_jump` and
`event:lock_broken`, which do not decide the mission.

Notes for mission files. `o_rings` must list exactly 3 gates, and `assist` must match the row. Objectives are evaluated concurrently:
`o_intercept` (DESTROY 2 Darts) would complete on the first two `o_drones` kills, so give it an `owner` filter. `o_release`
counts 2 (06 s12: release, then the emergency release; 02 s16.2 names one). `LOCK_BROKEN` (the M2 flip prompt) comes only
from the pre-launch seeker while the shooter holds its trigger, so script the training shooter to do that (not possible yet, see Open items).

Shipped tutorial files (GD-30). The host contract they rely on: the entry tagged `trainer` is the player's ship, possessed
before the first step and after each respawn (between `place_due` and `step`); `bots[].script` is set before `add_bot` and
`register_kit_units`. Repeated steps in a script (`build_orders.json`, mode `replace`) are how a unit placed again after a
death, or back from rearming, gets its order; ask for one unit per step, or a lone replacement is never taken. A `wave`
step's `route` is the warning a player gets: M2's armed Darts (after `o_beacons`) fly three legs in view, about 100 s to the
first bomb; M3's Bombers fly a loop east of the base, and the harvesters they aim at mine apart. M3's wing Darts come after
`o_raiders`, so the autopilot wing does not thin the raid before the player is in the turret. M3's Flak Battery is an entity
`after: o_escort`. No target stays gone before its objective is done (`respawn_s`).

## Invariants

- C1: the runtime reads only `SimView` and `SimEvent`s and writes only `Command`s through its sink; it holds no sim reference.
- C2: `DONE` and `FAILED` latch; a result other than `RUNNING` latches and `on_tick` then does nothing.
- C3: a tripped fail entry or a failed required objective loses; a fail wins over a win in the same tick; the mission is won when
  every required non-constraint objective is `DONE` (constraints PROTECT / NO_EVENT then settle `DONE`). Optional objectives never lose.
- C4: any objective with `before_s` that is still pending after that second is `FAILED`.
- C5 (C3-10): `assist: "economy"` objectives are completed by the same state tests; the option only turns the Adjutant on (one
  `SET_ADJUTANT` Command, profile assist, economy + replenish + expand). A `pilot`-tagged DESTROY credits a kill by a unit the
  player possessed, and (R0 A-221) a kill by any unit of the player's team on a victim that a unit possessed by the player hit
  (a `HIT` with damage > 0) within the last `scoring.json` `assist.window_s`; one kill counts once; no other killer is credited.
  With the Pilot-assist option on, any kill by the player's team counts. `assist_used()` is the medal-cap input; a shared kill is not one.
- C6 (R0 A-185): `rules.sun_axis` is "x" or absent; any other value is the `sun_axis_unsupported` error in `MissionDef.errors`, and
  `MissionRuntime` then reports `LOST` with `load_error()` set. `sun_phase_deg`, `cold_trap_sunlit_mult` (and `sun_period_s`,
  `core_exposure_s`, `hard_end_s`) are `MissionDef` fields named as the `MatchRules` fields of GD-33; the host copies them.
- C7: DEATH events are judged against the previous tick's `MissionSnapshot` (the view no longer knows a dead id). The snapshot is the
  union of every mission team's `visible_ids` plus `ships()` and `structures()`, so a victim or hauler an enemy team cannot be seen
  by is still known through its own team's list. A `HIT`'s attacker is judged the same way (its possessor on the tick before), and
  the tick's HITs are read before its DEATHs. The marks of A-221 (victim id -> tick of the player's last hit; kept only while a
  `pilot` DESTROY is pending without the option; dropped at the victim's death or after the window) are saved state (C11).
- C8: INCOME_RATE is a lower bound (positive stock increments per window; same-tick spending nets against income).
- C9: ENEMY_DELIVERS needs `def` and never counts a structure (an Ice Extractor emptying its buffer is not a delivery).

- C10 (R0 A-196 (2)): PRODUCE counts a SPAWN of the tick's own step only. A placed, respawned or kit unit enters between two
  steps, so its SPAWN carries the tick before (sim S5).
- C11: `deserialize` on a runtime of the same mission, then the same views and events, gives the same states and the same bytes
  as the uninterrupted run. The host saves after `on_tick` and before it places anything.
- C12: RELEASE counts only the player's own release (`ReleaseReason` PLAYER), never one by death, ceiling or handover.
- C13: what was last known of a dead id stays in `MissionSnapshot.gone`, so a shot that outlives its shooter is still
  credited (owner, team and possessing slot as of the shooter's last live tick).

## Data owned

Objective and fail states, the fired-trigger set, the dialogue queue, the snapshot. Mission files: `godot/content/campaign/` (GD-30).

## Events emitted / consumed

Consumes `SimEvent` kinds LAUNCHED, LANDING (extra: grade, q, flags bit0 manual), DEATH, BUILD_DONE, SPAWN, ALERT, POSSESSED, RELEASED,
DOCKED, SALVAGE_DELIVERED, PLAYER_ELIMINATED, and any kind NO_EVENT names. Emits one `Command` (SET_ADJUTANT) with Commander-assist.

## Performance budget

Not on a hot path: one call per tick on the host; O(live entities) for the snapshot only when an objective or fail needs it.

## Test entry points

`godot/test/unit/campaign/test_mission_def.gd`, `godot/test/unit/campaign/test_objective_events.gd`,
`godot/test/unit/campaign/test_objective_states.gd`, `godot/test/unit/campaign/test_mission_fails.gd`
`godot/test/unit/campaign/test_onboarding_bridge.gd`
`godot/test/unit/campaign/test_mission_entities.gd`, `godot/test/unit/campaign/test_mission_places.gd`, `godot/test/unit/campaign/test_mission_state_io.gd` (GD-64; C10, C11)
`tools/tests/test_mission_schema.py` (the mission schema under tools/schemas, checked by validate_content on the campaign content dir)
(helpers: `scripted_sim_view.gd`, `mission_harness.gd`, `mission_sink_spy.gd`).
`godot/test/unit/campaign/test_pilot_credit.gd` (A-221, C5, C7)
`godot/test/unit/campaign/test_shipped_missions.gd` (every shipped file loads; bot scripts exist)
`godot/test/sim/campaign/test_mission_m3_raid.gd` (the raid taken late)
`godot/test/sim/campaign/test_missions.gd` (M1-M3 on the real sim with a scripted player, the fail conditions, flat ground
under placed structures; helpers `mission_run.gd` host loop, `mission_pilot.gd` input-only pilot, `mission_plays.gd` beats)
`godot/test/soak/campaign/test_mission_grid.gd` (nightly: each mission over 5 seeds x 3 start times, and a clumsy pilot).
A change to a mission file or its script is tuned against the grid, not one run.

## How to add X (recipes for the cheapest tier)

New objective kind: add the name to `MissionDef.OBJECTIVE_KINDS` (append), its required params to `REQUIRED`, a `match` arm in
`ObjectiveEvents.step` or `ObjectiveStates.step`, a scripted-view test, a line in 02 s16.3, and the schema step: the name in
`$defs.objective_kind` and one `oneOf` branch of `$defs.objective` in `tools/schemas/mission.schema.json` (same required
params and either-or keys; `tools/tests/test_mission_schema.py` compares the two).

## Open items

- Built by GD-66 (R0 B.45 A-222 to A-224): M1's fuel step and ring 2's minimum speed, M2's lock-only trainer. Not scriptable
  yet: M2's two optional objectives (no objective kind counts hits; the sim never emits `HARVESTER_ATTACKED`).
- GD-31 mission files; `ContentDB.missions` / `mission(id)` loader (content, N8) is not wired yet: `MissionDef.from_json` is the entry.
- UX-36 (`OnboardingBridge`) consumes `objective_states()`; `app` calls `on_camera_tier`; AI-34 `ScriptedDirector` runs the `bots[].script` ids.
- FEAT-37: SL-2 wingmen scoring `pilot` objectives (the credit rule here is the hook).
