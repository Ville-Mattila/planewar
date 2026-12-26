# sim_ai/commander - MODULE.md

Contract for `godot/src/sim_ai/commander/**`: the Commander bot's opening book (05 s7.3), site resolution
(`BuildPlanner.resolve_site`, ADR-05 radius, 02 AR-1 Outpost presence and spacing) and the bot think that runs them;
AI-23; the military manager (squads, raids, sieges, 05 s7.6) AI-27; the reactive economy and TowerPlacer (05 s7.5) AI-25. Sub-module of `sim_ai` (R0 B.9 A-21 split pattern):
`sim_ai/MODULE.md` keeps `AiBrain` / `AiDriver`. The production manager (05 s7.7) is AI-26; the
the `CommandGovernor` (05 s7.8) is AI-28; the Adjutant (AI-29) is `sim_ai/adjutant`. A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Compile a `build_orders.json` entry into an `OpeningBook`, run it step by step for one bot slot (`BookRun`), resolve its location tokens to placeable sites, and turn each action into `Command`s through the `CommandSink`. The military manager (AI-27): squads, the raid and siege planners, the defence response and a muster stand-in. The reactive economy (AI-25): Harvesters, Ice, Power, Storage, Expansion, Pads, Defence (TowerPlacer). Not here: the rosters (AI-26), the rate governor (AI-28), the Adjutant profiles (`sim_ai/adjutant`). |
| Lane owner tier | Opus (Commander); Sonnet for recipes against this file |
| May depend on | `core`, `content`, `sim`, `sim_ai` (Perception) (`tools/deps.json` row `sim_ai`) |
| Must never touch | Nodes, `net`, `presentation`, `ui`; no `await`, signals, `Thread`, autoloads; never an entity the team does not see |
| Autoloads used | None |
| Status | implemented (AI-23; AI-28: `CommandGovernor`, `GovernorParams`, `opening_book.dedupe_s`). Constants: `godot/content/defs/bot_profiles.json` block `opening_book` (AI-58; `AiSession.make` builds the Commander on it); books: `godot/content/defs/build_orders.json` (AI-24: 3 doctrines x 2 books, schema `tools/schemas/build_orders.schema.json`, cross-file rules in `tools/validate_content.py` `check_books`); `godot/test/sim/ai/ai23_books.json` stays the interpreter's unit fixture. AI-55: Outpost presence and its book move read the resolved site (OB6, BP1). AI-25: block `economy` (05 s7.5 / s7.5.1 numbers, `EconomyParams`; `AiSession.make` builds the `EconomyManager` on it). AI-27: block `military` (05 s7.6 numbers; R0 A-184: the per-tier cadence arrays mirror AI-28's tier rows (MM7), `muster` is a deprecated stand-in (Open items); schema `tools/schemas/bot_profiles.schema.json`). |

## Public API

```gdscript
class_name BookParams extends RefCounted             # the interpreter's and planner's constants (session configuration)
const KEYS: PackedStringArray
var book_end_s: float; var max_rejects: int; var stall_s: float; var leg_timeout_s: float; var leg_slack_s: float; var leg_factor: float; var presence_retry_s: float; var lock_s: float
var approach_m: float; var toward_first_m: float; var toward_step_m: float; var core_ring_m: float; var ring_step_m: float; var gap_m: float; var slot_phase_rad: float
var outpost_ring_m: float; var outpost_cover: float; var move_agl_m: float; var presence_slack_cells: float; var scan_cap: int; var cmds_per_think: PackedInt32Array; var dedupe_s: float   # AI-28: dedupe_s 10; cmds_per_think mirrors the tier rows (A-182), the stand-in cap of a brain without a governor
static func def_of(index: Dictionary, name: StringName) -> int                 # content entity_index lookup, -1 when absent
static func cell_m() -> float                                                  # one build cell's ground width (m)
func reach_m(presence_radius_m: float) -> float                                # presence radius less presence_slack_cells cells
func orbit_dist_m(hold_orbit_radius_m: float) -> float                         # 3-D site-to-hold-orbit distance of a book move
static func from_dict(d: Dictionary) -> BookParams                             # null on a missing key or a bad value

class_name BookContext extends RefCounted            # what a condition reads, filled once per think
var t_s: float; var ore: float; var ice: float; var power01: float; var enemy_seen: bool; var affordable: bool; var presence: bool
var have_done: PackedInt32Array; var have_all: PackedInt32Array                # by def id: finished / incl. sites
func size_defs(n: int) -> void

class_name BookCondition extends RefCounted          # 05 s7.3 grammar: t ore ice have: power01 enemy_seen affordable presence, & then |
enum Atom { T, ORE, ICE, HAVE, POWER01, ENEMY_SEEN, AFFORDABLE, PRESENCE }
enum Cmp { GE, GT, LE, LT, EQ }
var src: String; var uses_presence: bool; var uses_affordable: bool
static func compile(text: String, def_index: Dictionary, count_sites: bool = false) -> BookCondition   # null when not in the grammar
func eval(c: BookContext) -> bool;  func waits_on_clock(c: BookContext) -> bool

class_name SiteToken extends RefCounted              # core, approach:nearest_enemy, toward:<t>, cold_trap:home, ore_field:home_N, outpost_site:home_trap, contested_field, pole (AI-26), refinery, outpost
enum Kind { CORE, APPROACH, TOWARD, COLD_TRAP, ORE_FIELD, OUTPOST_SITE, CONTESTED, REFINERY, OUTPOST, POLE }
var src: String; var kind: Kind; var arg: String; var nth: int; var inner: SiteToken
static func parse(text: String) -> SiteToken                                   # null outside the grammar

class_name MapSites extends RefCounted               # features.json: start slots, Ore Fields, Cold Traps (public map data)
static func from_features(d: Dictionary) -> MapSites                           # null without start_slots
func slot_count() -> int;  func has_slot(slot: int) -> bool;  func slot_dir(slot: int) -> Vector3
func home_field(slot: int, nth: int) -> Vector3;  func home_trap(slot: int) -> Vector3;  func contested(from: Vector3) -> Vector3   # ZERO = none
func pole(from: Vector3) -> Vector3                                            # AI-26: the nearest `relay_station` node; ZERO = none
func field_count() -> int;  func field_dir(i: int) -> Vector3;  func field_slot(i: int) -> int;  func field_capacity(i: int) -> int   # AI-25: file order (= OreFields index)
func trap_count() -> int;  func trap_dir(i: int) -> Vector3;  func trap_slot(i: int) -> int;  func trap_rate(i: int) -> float;  func trap_radius(i: int) -> float

class_name BuildPlanner extends RefCounted           # token -> anchor -> k-th valid candidate (unit direction)
static func away_from(core: Vector3, foe: Vector3, metres: float) -> Vector3   # AI-26: `metres` from `core` away from `foe` (the Reactor anchor; moved out of EconomyManager)
enum Status { OK, UNRESOLVED, BLOCKED }
const R: float; const R2: float; const RING: int; const RING_SHIFT: int
var status: Status; var last_k: int; var enemy_hint: Vector3
var own_n: int; var own_def: PackedInt32Array; var own_dir: PackedVector3Array; var own_done: PackedByteArray
var foe_n: int; var foe_def: PackedInt32Array; var foe_dir: PackedVector3Array
func _init(content: ContentSet, params: BookParams, sites: MapSites) -> void;  func is_structure(def_id: int) -> bool;  func is_outpost_def(def_id: int) -> bool;  func clear_view() -> void
func add_own(def_id: int, dir: Vector3, done: bool) -> void;  func add_foe(def_id: int, dir: Vector3) -> void;  func load_view(perc: Perception, v: SimView) -> void
var sun_dir: Vector3; var solar_min: float                                     # AI-25 day-side rule (ZERO: off; CommanderBrain sets both)
func anchor(tok: SiteToken, slot: int, issued: int) -> Vector3;  func accepts(def_id: int, c: Vector3) -> bool   # accepts: the pre-check alone
func resolve_site(def_id: int, tok: SiteToken, slot: int, k: int, issued: int) -> Vector3;  func resolve_at(def_id: int, a: Vector3, k: int, min_core_m: float) -> Vector3   # AI-25: an open spiral around a caller anchor (+ Core exclusion)
func radius_gap_m(c: Vector3) -> float;  func supplied(c: Vector3) -> bool     # AI-25: metres beyond the nearest finished radius; inside a supply node's radius

class_name BookHost extends RefCounted               # what a book needs from its bot (abstract; Out answers)
var next_k: int
var site_def: int; var site_k: int; var site_issued: int                      # AI-55: the build `presence` / `order` aim at (OpeningBook sets them per call; not S4 bytes, CB3)
func presence(_tok: SiteToken, _def_id: int) -> bool;  func affordable(_kind: int, _def_id: int, _n: int) -> bool
func build(_def_id: int, _tok: SiteToken, _k: int, _issued: int) -> int;  func produce(_def_id: int, _count: int) -> int
func replenish(_def_id: int, _n: int) -> int;  func order(_kind: int, _classes: PackedInt32Array, _tok: SiteToken) -> int
func raid(_target: StringName, _with: StringName) -> int
func script_step(_step: ScriptStep) -> int;  func power_full(_def_id: int) -> bool   # AI-34: base FAIL; AI-25: a power build that would only add surplus (OB7); base false

class_name BookRun extends RefCounted                # one bot's progress; S4 bytes
const PENDING: int; const DONE: int; const SKIPPED_HAVE: int; const SKIPPED_REJECTS: int; const SKIPPED_STALL: int; const SKIPPED_FAIL: int; const FORMAT: int
var book: OpeningBook; var cursor: int; var done: bool; var outcome: PackedByteArray
var rejects: int; var cand_k: int; var issued: int; var due_tick: int; var wait_tick: int
func _init(b: OpeningBook) -> void
func finish(code: int) -> void
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool

class_name OpeningBook extends RefCounted            # a compiled build_orders.json entry and its interpreter
enum Do { BUILD, PRODUCE, SET_REPLENISH, ORDER, RAID, WAVE, TASK, PING }   # AI-34: the last three are script steps (scripted/MODULE.md)
enum Out { DONE, WAIT, REJECT, FAIL }
const MAX_UNITS_PER_STEP: int
var id: StringName; var doctrine: StringName; var mode: StringName; var reactive: bool; var weight: float; var scripted: bool; var n_steps: int
static func compile(e: Dictionary, content: ContentSet, errors: Array[String]) -> OpeningBook     # null + errors on a bad entry
func kind_of(i: int) -> int;  func def_of(i: int) -> int;  func count_of(i: int) -> int;  func token_of(i: int) -> SiteToken
func classes_of(i: int) -> PackedInt32Array;  func order_kind_of(i: int) -> int;  func when_of(i: int) -> BookCondition
func think(run: BookRun, ctx: BookContext, host: BookHost, tick: int, hz: int, p: BookParams, budget: int) -> int

class_name CommanderHost extends BookHost            # the bot's actions: Commands through the CommandSink, verdict -> Out
func ore_cost(def_id: int) -> int                                  # AI-26: the doctrine Ore cost of `def_id` for the bound slot (0 unknown)
const WAIT_REJECTS: PackedInt32Array
var director: ScriptedDirector;  func script_step(step: ScriptStep) -> int;  var planner: BuildPlanner; var cmds_left: int; var military: MilitaryManager; var governor: CommandGovernor; var tier: int; var st_gated: PackedInt32Array; var ore_floor: float; var ice_floor: float; var idle_only: bool; var announce: bool   # AI-28: every `submit` passes the governor; st_gated by Verdict; AI-29: floors are never spent, `idle_only` orders only units with no order head, `announce` raises adjutant_alert
func submit(cmd: Command) -> CommandResult                                     # AI-27: one command on this think's cap
var power_low: float; var power_stop: float                                    # AI-25: the economy's power band (0: off)
func build_dir(def_id: int, dir: Vector3) -> int;  func power_full(def_id: int) -> bool   # AI-25: a reactive BUILD at a resolved site; OB7
const WAIT_FUNDS: int; const WAIT_SITE: int; const WAIT_CMDS: int; const WAIT_PRESENCE: int
var st_by_code: PackedInt32Array; var st_waits: PackedInt32Array; var st_by_reject: PackedInt32Array; var st_cmds: int; var st_accepted: int; var st_placement_rejects: int; var st_repeat_rejects: int; var st_locked: int; var st_raids: int
func _init(content: ContentSet, params: BookParams, plan: BuildPlanner, tick_hz: int) -> void
func bind_doctrine(slot: int, doctrine: StringName) -> void
func bind_think(v: SimView, sink: CommandSink, perc: Perception, slot: int, tick: int, cap: int, have_done: PackedInt32Array) -> void

class_name CommanderBrain extends AiBrain            # AiDriver.set_brain(cls, brain, true) + schedule_bot(slot, tier)
const FORMAT_SCRIPT: int;  const FORMAT: int                                   # 5 only with a script bound (AI-34, scripted/MODULE.md SD6); 4 (AI-27: the military section; AI-25: the economy section; AI-28: the governor section last; 1-3 refused)
var st_thinks: int; var host: CommanderHost; var military: MilitaryManager; var economy: EconomyManager; var governor: CommandGovernor;  var director: ScriptedDirector
func set_bot_script(slot: int, script_id: StringName) -> bool;  func set_economy(e: EconomyManager) -> void;  func planner() -> BuildPlanner;  func set_governor(g: CommandGovernor) -> void   # AI-25; AI-28: null = the stand-in cap
func _init(content: ContentSet, params: BookParams, sites: MapSites, tick_hz: int) -> void
func set_military(m: MilitaryManager) -> void;  static func enemy_hint(plan: BuildPlanner, sites: MapSites, perc: Perception, view: SimView, slot: int, team: int) -> Vector3   # AI-27: also the host's `raid` receiver; AI-29: shared with the Adjutant (05 s7.3 approach:nearest_enemy)
func set_books(books: Array[OpeningBook]) -> void;  func pick_book(doctrine: StringName) -> OpeningBook
func bind_rng(rng: Rng) -> void;  func bind_intel(intel: TeamIntel) -> void;  func think_bot(slot: int, tier: int, tick: int, view: SimView, sink: CommandSink) -> void
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool
func run_of(slot: int) -> BookRun;  func book_of(slot: int) -> OpeningBook;  func debug_state(slot: int) -> Dictionary

class_name GovernorParams extends RefCounted         # AI-28: the tier rows' rate / cap / lock + `dedupe_s`, read once (session configuration)
var tick_hz: int; var rate_per_min: PackedInt32Array; var cap_per_think: PackedInt32Array; var lock_ticks: PackedInt32Array; var dedupe_ticks: int; var max_rate: int
static func from_content(c: ContentSet, book: BookParams) -> GovernorParams   # null: a tier row missing, a zero rate or cap, or no dedupe window
class_name CommandGovernor extends RefCounted        # AI-28 (05 s7.8): per bot slot a token bucket, the sliding 60 s window, dedupe, the human-order lock; S4 bytes
enum Verdict { PASS, DEDUPED, LOCKED, NO_TOKENS };  const FORMAT: int;  var st_pass: int; var st_deduped: int; var st_locked: int; var st_no_tokens: int
func _init(params: GovernorParams) -> void;  func grant(slot: int, tier: int, tick: int) -> int;  func admit(slot: int, cmd: Command, tick: int, view: SimView) -> int
func accepted(slot: int, cmd: Command, tick: int) -> void;  func reset(slot: int) -> void;  static func key_of(cmd: Command) -> int
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool
class_name MilitaryParams extends RefCounted         # AI-27: block `military` + per-def tables (session configuration)
const KEYS: PackedStringArray; const CLS_RAID: int; const CLS_SIEGE: int; const CLS_ESCORT: int; const CLS_FIGHTER: int
var raid_period: PackedInt32Array; var siege_period: PackedInt32Array; var concurrent: PackedInt32Array
var core_value: float; var core_pref_mult: float; var public_value_mult: float; var stale_ticks: int; var stale_mult: float; var raid_mult: float; var siege_mult: float; var exposure_mult: float; var unknown_defence: float
var raid_min: int; var raid_max: int; var siege_min: int; var siege_max: int; var rally_m: float; var rally_max_m: float; var rally_step_m: float; var sensor_margin_m: float; var deck_agl_m: float; var siege_agl_m: float
var form_radius_m: float; var form_ready_frac: float; var form_ticks: int; var siege_hold_ticks: int; var search_ticks: int; var ingress_ticks: int
var strike_radius_m: float; var strike_ticks: int; var egress_ticks: int; var abort_loss_frac: float; var abort_risk_mult: float; var abort_risk_floor: float
var min_fuel01: float; var min_hp01: float; var candidates: int; var defence_radius_m: float; var defence_ratio: float; var defence_ticks: int
var muster_ticks: int; var muster_reserve_ore: float; var muster_queue_max: int; var core_def: int
var strength: PackedFloat32Array; var raid_w: PackedFloat32Array; var cls: PackedByteArray; var muster_n: PackedInt32Array
var value: PackedFloat32Array; var factory: PackedInt32Array; var reach: PackedFloat32Array; var muster_defs: PackedInt32Array
static func from_dict(d: Dictionary, c: ContentSet, tick_hz: int) -> MilitaryParams     # null: a missing key, bad value or unknown def
func raid_every(tier: int) -> int;  func siege_every(tier: int) -> int;  func squads_of(tier: int) -> int

class_name Squad extends RefCounted                  # one squad: plan, members, state; S4 bytes
enum Kind { RAID, SIEGE }
enum State { FORM, INGRESS, STRIKE, EGRESS, DONE }
const MAX_MEMBERS: int; const HEADER_BYTES: int
var kind: Kind; var state: State; var slot: int; var target: int; var target_pos: Vector3; var rally: Vector3; var band: int
var plan_risk: float; var value0: float; var lost: float; var members: PackedInt32Array; var member_value: PackedFloat32Array
var leader: int; var defender: int; var since: int; var launched: int; var issued: bool; var aborted: bool; var struck: bool
func enter(s: State, tick: int) -> void;  func has(id: int) -> bool;  func drop(i: int, dead: bool) -> void
func write(b: StreamPeerBuffer) -> void;  static func read(b: StreamPeerBuffer) -> Squad

class_name ForcePool extends RefCounted              # one bot's combat units this think (preallocated)
var n: int; var id: PackedInt32Array; var def: PackedInt32Array; var pos: PackedVector3Array; var power: PackedFloat32Array
var fuel: PackedFloat32Array; var taken: PackedByteArray; var have: PackedInt32Array; var first: PackedInt32Array; var stats_reads: int
func _init(prm: MilitaryParams) -> void
func load(perc: Perception, v: SimView, slot: int, tick: int, busy: PackedInt32Array, lock_ticks: int) -> void
func is_free(oid: int, v: SimView, slot: int, tick: int, lock_ticks: int) -> bool;  static func nearest(perc: Perception, v: SimView, classes: PackedInt32Array, site: Vector3, slot: int, tick: int, lock_ticks: float, min_fuel01: float, idle_only: bool) -> int
func strength(mask: int, only: int) -> float;  func reach_max(mask: int, full: bool) -> float;  func def_of(oid: int) -> int
func pick(at: Vector3, dist_m: float, mask: int, only: int, need: float, min_n: int, max_n: int, siege: bool, out: PackedInt32Array) -> int

class_name RaidPlanner extends RefCounted            # 05 s7.6 raid planner (+ the plan fields both planners share)
var stats_candidates: int; var stats_risks: int
func _init(prm: MilitaryParams, sites: MapSites) -> void
func plan(q: Squad, slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, pool: ForcePool, home: Vector3, avoid: PackedVector3Array, only: int, with_def: int, with_n: int) -> bool
func fill_siege(q: Squad, slot: int, tick: int, target: int, at: Vector3, home: Vector3, v: SimView, perc: Perception, tmap: ThreatMap, picked: PackedInt32Array, defence: float) -> void
static func arc_m(a: Vector3, b: Vector3) -> float
static func rally_point(at: Vector3, home: Vector3, perc: Perception, v: SimView, prm: MilitaryParams, agl: float) -> Vector3

class_name SiegePlanner extends RefCounted           # 05 s7.6 siege planner
var stats_cells: int
func _init(prm: MilitaryParams, sites: MapSites) -> void
func plan(q: Squad, slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, pool: ForcePool, home: Vector3, raids: RaidPlanner, core_first: bool, exposure: bool) -> bool

class_name SquadRunner extends RefCounted            # the squad state machine (FORM INGRESS STRIKE EGRESS, ABORT)
var stats_aborts: int; var stats_strikes: int; var stats_dry: int; var stats_aborts_strike: int   # the last: aborts fired in STRIKE
func rest_risk(q: Squad, v: SimView, tmap: ThreatMap) -> float               # MM3: the risk of the rest of the planned route
func _init(prm: MilitaryParams) -> void
func step(q: Squad, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, lock_ticks: int) -> bool

class_name MilitaryManager extends RefCounted        # one per session, every bot slot; S4 bytes inside CommanderBrain's
const FORMAT: int; const NO_REQUEST: int
var prm: MilitaryParams; var runner: SquadRunner; var raids: RaidPlanner; var sieges: SiegePlanner; var pool: ForcePool
var reserved: PackedInt32Array;  func in_squad(slot: int, id: int) -> bool;  var st_raids: PackedInt32Array; var st_sieges: PackedInt32Array; var st_raid_strikes: PackedInt32Array; var st_siege_strikes: PackedInt32Array
var st_aborts: PackedInt32Array; var st_musters: PackedInt32Array; var st_guards: PackedInt32Array
var st_aborts_strike: PackedInt32Array                                       # of `st_aborts`, the ones fired in STRIKE
func _init(params: MilitaryParams, sites: MapSites, lock_s: float, tick_hz: int, index: Dictionary) -> void
func request_raid(slot: int, target: StringName, with: StringName) -> void;  func squads_of(slot: int) -> Array[Squad]
func think(slot: int, team: int, tier: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, handed_over: bool) -> void;  func defend_only(slot: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, since: int) -> int   # AI-29 caretaker: the defence response only; GUARDed id or 0
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool

class_name EconomyParams extends RefCounted         # AI-25: block `economy` + its def ids (session configuration; seconds -> ticks)
const KEYS: PackedStringArray
static func from_dict(d: Dictionary, c: ContentSet, tick_hz: int) -> EconomyParams   # null: a missing key, bad value or unknown def

class_name EconomyCount extends RefCounted          # AI-25: one think's facts for one slot (preallocated)
var have: PackedInt32Array; var done: PackedInt32Array; var first: PackedInt32Array; var ships: int; var docked: int; var structs_done: int; var sites: int
var site_supply: float; var site_demand: float; var solar_power: float; var ice_income: float; var served_fields: int; var core: Vector3
func _init(content: ContentSet) -> void;  func set_served_m(m: float) -> void;  func set_hold_m(m: float) -> void   # AI-26: first = [def] first finished own structure
func held01(slot: int, contested: Vector3) -> float                            # AI-26: share of the slot's half of the fields held (Refinery / Outpost within the hold radius)
func pole_due(slot: int, tick: int, p: EconomyParams) -> bool                       # AI-26: first Outpost, `pole_after_s`, held share >= `pole_hold_frac`, a pole exists
func load(slot: int, v: SimView, perc: Perception, planner: BuildPlanner, map: MapSites, sun: Vector3, band_deg: float) -> void
func site_of(def: int) -> int;  func free_trap(_slot: int, reach_m: float) -> int;  func unserved_home_field(slot: int) -> Vector3
func home_left01(slot: int, v: SimView) -> float;  func protected(_slot: int, perc: Perception, tmap: ThreatMap) -> Vector3;  func hot_ratio(perc: Perception, tmap: ThreatMap) -> float

class_name TowerFallback extends RefCounted     # AI-26 review: Defence builds the dearest affordable tower when the asked one is not (no wait while the roster holds the pool at its reserve)
static func pick(def: int, low: int, high: int, missile: int, host: CommanderHost) -> int

class_name TowerPlacer extends RefCounted           # AI-25: 05 s7.5.1; per slot attack memory + seen bits + cooldown; S4 bytes
const MEM: int; const SEEN_MISSILE: int; const SEEN_HANGAR: int; const BYTES: int
var st_placed: PackedInt32Array; var st_scored: int
func _init(params: EconomyParams, content: ContentSet, planner: BuildPlanner) -> void;  func reset() -> void
func range_of(def_id: int) -> float;  func seen(slot: int) -> int;  func observe(slot: int, tick: int, v: SimView, perc: Perception, core: Vector3) -> void
func due(slot: int, tick: int, hot: float, n_structs: int) -> bool;  func placed(slot: int, tick: int) -> void;  func tower_type(slot: int, tick: int, have: PackedInt32Array) -> int
func site(slot: int, def_id: int, asset: Vector3, core: Vector3, tick: int) -> Vector3;  func score(slot: int, def_id: int, c: Vector3, off: Vector3, core: Vector3, tick: int) -> float
func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool

class_name ExpansionJob extends RefCounted          # AI-25: the Expansion rule's Outpost pair per slot; S4 bytes
enum Phase { IDLE, MOVE, PRESENCE }
const SRC_BOOK: int; const SRC_DEPLETED: int; const SRC_TRAP: int; const SRC_POLE: int; const BYTES: int
var st_started: PackedInt32Array; var st_placed: PackedInt32Array; var st_pole: PackedInt32Array   # st_pole: AI-26
func _init(params: EconomyParams, book: BookParams, outpost_def: int, tick_hz: int) -> void;  func reset() -> void
static func deferred_pair(run: BookRun, outpost_def: int) -> int               # R0 B.33 A-163; -1 none
func capture(slot: int, run: BookRun) -> void;  func pair_of(slot: int) -> int;  func phase_of(slot: int) -> int;  func used(slot: int) -> int
func wanted(slot: int, run: BookRun, ctx: BookContext, depleted: bool, pole: bool = false) -> int;  func start(slot: int, src: int, tick: int) -> void
func step(slot: int, tick: int, run: BookRun, host: BookHost) -> int;  func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool

class_name EconomyManager extends RefCounted        # AI-25: one per session, every bot slot; S4 bytes inside CommanderBrain's
const FORMAT: int; const NONE: int; const FUNDS: int; const DONE: int
const RULE_HARVESTERS: int; const RULE_ICE: int; const RULE_POWER: int; const RULE_STORAGE: int; const RULE_EXPANSION: int; const RULE_PADS: int; const RULE_DEFENCE: int; const RULE_ROSTER: int; const RULES_ALL: int
const COOL_REPLENISH: int; const COOL_POWER: int; const COOL_ICE: int; const COOL_STORAGE: int; const COOL_PADS: int; const N_COOL: int
var prm: EconomyParams; var towers: TowerPlacer; var expansion: ExpansionJob; var production: ProductionManager; var sun_period_s: float; var sun_phase_deg: float
var st_builds: PackedInt32Array; var st_replenish: PackedInt32Array; var st_thinks: int           # st_builds[slot * 8 + rule bit index]
func _init(params: EconomyParams, content: ContentSet, sites: MapSites, planner: BuildPlanner, book: BookParams, tick_hz: int) -> void
func set_rules(slot: int, mask: int) -> void;  func set_production(p: ProductionManager) -> void;  func set_sun(period_s: float, phase_deg: float) -> void;  func sun_at(tick: int) -> Vector3;  func counts() -> EconomyCount
func think(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, run: BookRun, ctx: BookContext, tier: int = 1) -> void   # AI-26: tier
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool

class_name ProductionParams extends RefCounted      # AI-26: the tier rows' rosters (BotProfileDef.rosters) flattened per (tier, MatchArc) row + per-def tables
const TIERS: PackedStringArray; const MAX_ROW: int; const ARCS: int
var harvester: int; var ore_reserve: PackedFloat32Array; var ice_reserve: PackedFloat32Array; var row_start: PackedInt32Array; var row_size: PackedInt32Array
var def: PackedInt32Array; var want: PackedInt32Array; var cost_ore: PackedFloat32Array; var cost_ice: PackedFloat32Array; var factory: PackedInt32Array
static func from_content(c: ContentSet) -> ProductionParams;  static func row_of(tier: int, arc: int) -> int   # null: a tier row missing, a class that is no ship / ground unit

class_name ProductionManager extends RefCounted     # AI-26: 05 s7.7; one per session; S4 = per-slot rest tick (EconomyManager FORMAT 2)
const BYTES: int;  var prm: ProductionParams;  var st_queued: PackedInt32Array;  var st_cap_rests: PackedInt32Array
func _init(params: ProductionParams, queue_max: int, rest_ticks: int) -> void;  func reset() -> void
func think(slot: int, tier: int, tick: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float, host: CommanderHost) -> float   # Ore of the PRODUCE sent, 0.0 none
func pick(slot: int, tier: int, arc: int, tick: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float) -> int
func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool
```

## Invariants

- OB1 (05 s7.3): steps run in order; a step waits for its `when`; a `when` that is false blocks the steps behind it. A `build` or `produce` step is due only while its `when` holds (absent = `affordable`) and it is affordable (AI-52, R0 B.34 A-169: `CommanderHost.affordable` compares the step's doctrine-resolved Ore and Ice with `SimView.stockpile(team) - SimView.team_owed(team)`, read once per think, less the cost of every `build` / `produce` this host had ACCEPTED earlier in the same think (PR #229 ruling: such a command is in the intake until the next tick and `team_owed` does not price it yet; the next `bind_think` drops the deduction, by then `team_owed` has it). So the Ore and Ice of the team's QUEUED sites and unstarted queue items, priced by the sim, and of the think's own accepted commands are not available; a step behind a queued Outpost stays PENDING until `stockpile - team_owed` covers its cost (a site that starts assembling moves its cost from owed to charged, so that tick alone frees nothing); the `ore>=X` / `ice>=X` terms stay on-hand amounts); a step that costs nothing (`order`, `raid`, `set_replenish`) with no `when` is due at once (R0 B.33 A-162). `BookCondition.compile("")` stays always true; the default is applied in `OpeningBook`. `skip_if_have` counts sites (`have_all`); a `when` `have:` counts finished entities (`have_done`).
- OB2: a REJECTED_PLACEMENT for geometry makes the next think try the next candidate (`BookHost.next_k`); `max_rejects` (3) skip the step. Funds, prerequisites, caps, locks, presence, vision and queue space are WAIT, never a rejection. A site the map does not have (UNRESOLVED) skips at once.
- OB3: a due step that cannot complete for `stall_s` is skipped (SKIPPED_STALL); the stall clock counts a due step's waits for prerequisites, caps, queue space and locks, never a wait on `when` or for funds (A-162; it restarts when the step stops being due). SC-41 leaves a step PENDING at the hand-over only as the `order move` of an Expansion pair that `BookCondition.waits_on_clock` (A-163).
- OB4 (02 AR-1): `OpeningBook.compile` refuses a `build outpost` without `when: presence` or without an `order move` to the same site as the step before it. An Outpost step with no unit in place for `presence_retry_s` re-issues that `order move`.
- OB5: the book hands over to the reactive planner after the last step or at `book_end_s` (`BookRun.done`); a handed-over run issues nothing.
- OB6 (AI-24 review F1, AI-51): a book `order move`'s NOMINAL hold orbit lies inside presence reach: `BookParams.orbit_dist_m(hold_orbit_radius_m)` (order_rules.json hold orbit, horizontal, with `move_agl_m` up) <= `reach_m(outpost_presence_radius_m)` (presence less `presence_slack_cells` build cells); the Commander's own presence test uses the same reach. The order and its presence retry pick an own unit that is not DOCKED, and a docked one only when none else exists (`CommanderHost._pick_unit`). Tests: `test_book_move_reach.gd`, `test/sim/ai/test_sc41_book_move_presence.gd` (AI-53: the orbit holds its radius, so presence holds from arrival to RTB). AI-55 (AI-53 ruling Q2, 05 s7.3): the order point and `CommanderHost.presence` measure from the step's RESOLVED site, the `resolve_site` candidate its `build` will submit, never the token's anchor: `OpeningBook` sets `BookHost.site_def` / `site_k` / `site_issued` to the `build` step's def, `BookRun.cand_k` and `issued` before every `presence` call, before a presence retry and before an `order move` (kind MOVE) whose next step is a `when: presence` `build` to the same site (`site_def` -1 otherwise: the anchor); the anchor stands in only while no candidate resolves (BLOCKED: the `build` then waits for its site, OB3). A `when: presence` that holds therefore never meets a WAIT_PRESENCE in the same think's `build`. Tests: `test_book_site_aim.gd`, `test/sim/ai/test_sc41_outpost_ring_k.gd` (ring 0 blocked, ring k > 0 resolves: the move flies to it, Outpost accepted, zero NO_PRESENCE / WAIT_PRESENCE; `CommanderHost.presence` true for a Dart in reach of the candidate only, false for one in reach of the anchor only).
- BP1 (ADR-05, 02 AR-1): `resolve_site` returns only candidates that pass the pre-check: footprint centre inside a finished friendly build radius, outside every known enemy build radius, clear of own footprints; an anchor outside every radius is pulled to the edge of the nearest one, except a structure on a node (Ice Extractor). Outposts: no radius; >= 800 m from friendly and >= 1,500 m from enemy Cores / Outposts (sites included); candidates within half the presence radius's horizontal reach of the anchor. The planner is a pure function of its loaded lists; the sim stays the judge. The resolved site is canonical (AI-55, 05 s7.3): an Outpost step's presence, its `order move` point and its `build` cell are one `resolve_site` answer for the same (def, token, slot, k, issued) and loaded lists; `anchor` is only the spiral's centre.
- CB1 (05 s7.1, s7.9): the Commander reads positions only from the team's `Perception` (own list, known list) and `SimView` reads of own entities; the book's `order` picks only own units that are not POSSESSED and whose head order was not issued by another player within `lock_s`.
- CB2: a think submits at most `CommandGovernor.grant` commands (the tier row's `max_commands_per_think`, AI-28; without a governor the `opening_book` block's `cmds_per_think` stands in); the book is chosen once per slot by weighted draw on the driver's AI RNG among the books of the slot's doctrine; a doctrine with no book idles.
- CB3 (AI-33, SC-47): the slots, book ids and `BookRun`s are S4 bytes (`CommanderBrain.serialize`, written by `AiDriver` FORMAT 3 after the intel section; AI-28: FORMAT 4 appends the governor section (u32 length + `CommandGovernor.serialize`)); restore + continue is byte-identical (`test_sc47_commander_save_load.gd`). Books are session configuration: restore with the same books or the bytes are refused. AI-27: `CommanderBrain.FORMAT` 2 appends the military section (u32 length + `MilitaryManager.serialize`: per-slot clocks, book raid requests, every `Squad`); FORMAT 1 bytes and any refusal reset both. AI-33b: `MilitaryManager.FORMAT` 2 (`Squad` `plan_risk` / `value0` / `lost` are f64, `HEADER_BYTES` 98; FORMAT 1 refused).
- MM1 (05 s7.6, s7.1): the military manager runs after the book in the same think and on the same command cap (`CommanderHost.submit`); it reads only the team's `Perception` and `ThreatMap` and `SimView` reads of own entities; public targets are map and lobby data only (enemy start slots, their home Ore Fields). Before the book hands over it only steps squads and serves a book `raid` request (retried every think; after the hand-over, once).
- MM2: a launch turn every `raid_period_s` (tier row) while the slot runs fewer than `concurrent_squads`: a due siege first (MatchArc EXPAND on, `siege_period_s` after the last, one at a time; one short of free units holds the raids up to `siege_hold_s`), else a raid. Raid: the best of `candidates` by `value / (1 + route_risk / strength)` x staleness whose squad forms (nearest free raid classes reaching `raid_strength_mult` x the target cell's deck threat, `raid_min..max`, each one's reach on its fuel covering the target). Siege: cells in reach scored `value / (1 + defence)` (a Core x `core_pref_mult` from MatchArc SIEGE or at Core Exposure), the first whose `siege_strength_mult` (`exposure_strength_mult`) x defence the free siege classes cover with `siege_min..max` units on a full tank.
- MM3 (05 s7.6 states): FORM (raids FLAG_LOW to the rally point 2-3 km short of the target, outside known enemy sensor radii; a siege member short of fuel RETURNs first and only a ship with no order left outside `form_radius_m` is sent back, not a ground unit, whose MOVE there failed (AI-59); INGRESS by `form_ready_frac` there or at `form_timeout_s` with one there, the leader the most valuable member at the rally point), INGRESS (leader MOVE, escorts ESCORT), STRIKE (ATTACK; a public point is searched `search_s`), EGRESS (rally, then RETURN). ABORT in INGRESS / STRIKE: losses > `abort_loss_frac` of the launch value, or (INGRESS) `rest_risk` (the planned route from the rally point while the leader is farther from the target, else from the leader) > `abort_risk_mult` x the plan + `abort_risk_floor_dps`: EGRESS at once. Every state's clock runs whether or not its orders were accepted (FORM with nothing out: DONE; a refused RETURN home gives up after one more `egress_timeout_s`), so a stuck squad frees its place.
- MM4 (05 s7.9): a squad never orders a POSSESSED unit, one another player ordered within `lock_s`, or one the RTB rule sent home (a system RETURN): such members leave the squad (not losses); the pool takes only units at or above `min_fuel01` / `min_hp01`.
- MM5: one ORDER carries every member (`Squad.MAX_MEMBERS` 16 <= the wire's 32 ids); a state's orders go together or not at all; no allocation per think except the sim's `Command` objects and a launch's `Squad`.
- MM6 (stand-ins): every `defence_period_s` the defence response GUARDs the hottest own structure (its cell's pressure / own defence above `defence_ratio`; ties: the more valuable) with the free gun ships within `defence_radius_m` of it; a hot cell without a structure (a Harvester line) draws none; the muster queues the `muster` class with the largest deficit (factory standing, queue below `muster_queue_max`, `muster_reserve_ore` kept; a class the host cannot order yet passes to the next). AI-26 replaces the muster, AI-28 the tier rows.
- MM7 (R0 A-182, A-184): `raid_period_s`, `siege_period_s`, `concurrent_squads` are mirrors of the `bot_profiles` tier rows (order easy, normal, hard, brutal; the row is authoritative, AI-28's `check_profiles` enforces equality), read once at session build (`MilitaryParams.from_dict`), never per think.
- EC1 (05 s7.5, s7.3 OB5): the economy runs only for a slot whose book handed over (`BookRun.done`) and is `reactive`, after the book and before the military manager, on the same command cap; it reads the team's Perception / ThreatMap, the planner's loaded lists, SimView reads of own entities and team totals, and public map data (MapSites, the sun from `SunPath` and `set_sun`; fixed sun by default). No enemy entity outside Perception.
- EC2 (spending order, 05 s7.5): Defence (TowerPlacer) > the economy deficits Power, Ice, Storage > production roster (`ProductionManager`, AI-26) > Expansion > Pads (05 ranks no Pads row; the AI-24 books build the first Pads); 05's "tech" tier has no v1 rule. A rule whose need waits for its cost answers FUNDS and every rule behind it waits; one BUILD per think; reactive builds other than Defence wait while `max_sites` own sites assemble; production roster before expansion: an Expansion start waits while the team's free Ore (stockpile - owed) after the Outpost's cost would fall below `roster_reserve_ore`, and a running job holds its Outpost's Ore (FUNDS) until it builds or drops; a rule with no valid site, or `max_rejects` REJECTED_PLACEMENTs, rests `reject_cool_s`. The Harvester roster (2 per served field + 1, max 8, `set_replenish`) runs beside the order (no funds). `set_rules` masks rules per slot (AI-29).
- EC3 (Power): projected ratio = (finished supply + own sites' supply) / (finished demand + own sites' demand), `SimView.power_balance` uncapped; below `power_low` builds power, nothing above it (05 s7.5: below 1.1 -> Solar or Reactor); a Solar Array only on the day side, else a Reactor `reactor_anchor_m` from the Core away from the enemy and >= `reactor_core_min_m` from every Core; at or above `power_stop` no power build (OB7 for the book's).
- EC4 (BP reactive rules): with `sun_dir` set, a Solar Array candidate (book or reactive) passes only where `Economy.solar_factor` >= `solar_min`; `resolve_at` applies BP1's radius rule around a caller anchor (pulled to the nearest radius edge off a node; a node waits) plus the optional Core exclusion.
- EC5 (R0 B.33 A-163): on a slot's first handed-over think `ExpansionJob.capture` records the deferred pair (the first `order move` + `build outpost` to one site at or after the cursor, both PENDING); the Expansion rule's book-time trigger is that pair's `OpeningBook.when_of` gate, with its token and classes; no other unexecuted book step is ever issued. Other triggers: home fields below `expand_field_frac` (contested field), the Ice rule (home-trap pair). Each trigger fires once per slot; a job is an `order move` + presence + `build outpost` aimed at the resolved site (OB6), dropped at `expand_timeout_s`.
- EC6 (05 s7.5.1): the Defence trigger is the highest pressure / defence over the team's structure cells above `tower_pressure`, or a drop in the slot's finished structures since its last think; `tower_cooldown_s` after a placed tower. Type and score as `TowerPlacer`'s header; candidates pass `BuildPlanner.accepts`.
- CG1 (05 s7.8, R0 C2-13; SC-42): every `Command` of a bot slot passes `CommandGovernor.admit`: one token of the bucket (capacity `max_commands_per_think`, refill `max_commands_per_min`; integers, exact) and room in the sliding 60 s window, so no 60 s window ever holds more than `max_commands_per_min` (the bucket alone allows 22 for Easy); a refusal costs nothing and answers the host with REJECTED_RATE (rate, dedupe) or REJECTED_LOCKED (human order). Priority (defence > economy > production > military > expansion) is the call order of the think.
- CG2: dedupe covers ORDER, BUILD and SET_RALLY equal in (player, kind, target, payload) to one the sim ACCEPTED within `dedupe_s` (PRODUCE and the toggles are exempt); the human lock drops an ORDER naming a POSSESSED unit or one whose head order another slot gave within `human_order_lock_s` (SC-27); the managers' own filters stay, the governor is the backstop. S4: bucket, window and dedupe rings per configured slot (`test_command_governor.gd`, FORMAT 4 in `test_commander_brain.gd`).
- EC7 (S4): `EconomyManager.serialize` (per-slot rule clocks, storage clock, candidate index, the ExpansionJob, TowerPlacer and (AI-26, FORMAT 2) ProductionManager bytes) is CommanderBrain's economy section (FORMAT 3 and later); restore + continue is byte-identical inside the economy phase (`test_ai25_save_load.gd`: shipped `AiSession.make` bots saved at 5:30 and 8:00, 60 s on, S4 bytes every 5 ticks); FORMAT 1 / 2 bytes (the economy section's FORMAT 1 too) are refused and reset every manager.
- PM1 (05 s7.7, R0 A-183, A-184): the roster rule (`RULE_ROSTER`) runs inside `EconomyManager.think` after Power / Ice / Storage and before Expansion; one PRODUCE per think of the class with the largest deficit fraction `(want - have) / want` over the team's own counts (`EconomyCount.have`: every own unit of the def, in the field or docked) among those whose factory stands (`EconomyCount.first`), whose queue holds < `roster_queue_max` items (queued items of the class count toward `have`) and whose free Ore / Ice (stockpile - `team_owed`, less this think's earlier PRODUCE) after the base cost stay >= the tier row's `ore_reserve` / `ice_reserve`. The rosters are `BotProfileDef.rosters` of the tier rows, by MatchArc (`open` .. `overtime`); the harvester entry is the economy rule's (`set_replenish`) and not read; the roster reserve of Expansion (`roster_reserve_ore`) keeps funds for it. A REJECTED_CAP (unit cap) rests the slot `reject_cool_s`; the sim is the judge of prerequisites (a Bomber waits for a Hangar). `military.muster` is `{}` (no PRODUCE from `MilitaryManager`). The queue of a factory is read once per think (`SimView.production_queue` returns a copy: one small array per factory per think, not per entity). The roster uses PRODUCE only; `set_replenish` serves the Harvesters (05 s7.7's "defence fighter count" replenish is not used in v1).
- PL1 (05 s7.5 pole, AI-26): `ExpansionJob.SRC_POLE`, once per slot and after the book's, depleted-fields and trap triggers: an own finished Outpost stands, `pole_after_s` passed and `EconomyCount.held01` (home fields + the contested one held by a finished own Refinery or Outpost within `pole_hold_m`) >= `pole_hold_frac`; the pair is an `order move` of `expand_units` + `build outpost` at the `pole` token (the map's `relay_station`), under the presence and spacing rules. The trip's unit must hold `pole_fuel01` (0.9) of its tank (`BookHost.pick_fuel01`: 9.4 km one way against the RTB reserve); the job waits for one (its timeout restarts on each WAIT), so the pole Outpost lands by about 18:00 on the slowest standard book, 11:13 to 13:00 on the others. Tests: `test_pole_rule.gd`, `test/sim/ai/test_ai26_pole.gd`.
- OB7 (AI-25, 05 s7.5 "above 1.6 stop power builds"): with the economy on, a book `build` of a power-producing def (Solar Array, Reactor; not a node) is SKIPPED_HAVE when the team's projected ratio is >= `power_low` and would pass `power_stop` with it: its result, power, is already there.

- Perf (AI-23, `test_commander_perf.gd`; 05 s10 / 03 s4.2 Commander row <= 0.7 ms per slice; dev laptop, SC-41 opening, two bots, vanguard_standard, 600 thinks over 0:00-5:00, best of 3): mean 104 us, p95 155 us, max 523 us. A think is `load_view` (own + known structure lists), one pass over the own list for the counts, then at most `cmds_per_think` steps; `resolve_site` scans <= `scan_cap` candidates against tens of own structures with chord compares (no trigonometry in the loops). No allocation per think except the sim's own `Command` objects. AI-55: an Outpost step's `presence` resolves the site (one `resolve_site`, at most 1 + 8 x 3 Outpost candidates; with ring 0 valid it stops at candidate 0) and the paired `order move` once more; worst case every candidate BLOCKED (`test_think_slice_with_every_outpost_candidate_blocked`, an Outpost stamped on each anchor, 260 thinks at the step, best of 3): mean 387 us vs 297 us before (one extra spiral scan), max ~1.0 ms both; CI runner: mean 265 us, max 765 us; the SC-41 opening row unchanged (227 vs 234 us, same machine and session).
- Perf (AI-28, 05 s10 Commander row, p95 gate 0.7 ms, report-only off the pinned runner): whole think after hand-over p95 528 us on CI (892 us on a dev laptop), economy share p95 401 us, book think p95 338 us; `admit` is two ring scans of <= `max_commands_per_min` entries and one FNV-1a over a payload <= 256 bytes, `grant` four integer reads; no allocation.
- Perf (AI-27, `test/sim/ai/test_ai27_military_perf.gd`; 05 s10 Commander row, the military share of the slice): two bots, 0:00-8:00, 960 thinks: mean 95 us, p95 283 us, max 584 us (dev laptop); round 2 (rest-of-route ABORT, the structure scan of the defence response): mean 113 us, p95 321 us, max 875 us; <= `candidates` route risks per plan; one `ForcePool.load` per think, a handful of squads stepped, at most one plan.
- Perf (AI-26, `test/sim/ai/test_ai26_production_perf.gd`; 05 s10 Commander row, 0.7 ms per slice): two Hard bots, 600 s: the roster think (587 thinks) mean 31 us, p95 38 us, max 152 us; no allocation, one PRODUCE scan over a row of <= 31 entries. Whole Commander slice with the roster (`test_ai25_economy_perf.gd`): mean 642 us, p95 922 us, max 1371 us.
- Perf (AI-25, `test/sim/ai/test_ai25_economy_perf.gd`; 05 s10 Commander row, 0.7 ms per slice): two Hard bots, 5:00-10:00. The economy share (601 thinks): mean 197-251 us, p95 248-384 us (dev laptop; CI runner ~200 / 294 us). The whole Commander think after the hand-over (planner view, book context, economy, military; 599 thinks): mean 447-566 us, p95 608-845 us, max ~1.0-1.2 ms: the mean is inside the row, the p95 touches it on the laptop (the military's raid planning dominates the tail). Per economy think one `EconomyCount.load` over the team's own list (~18), field / trap scans over the slot's Refineries / Extractors, at most one `resolve_site` / `resolve_at` (a rule without a site rests `reject_cool_s`), and on a Defence think one TowerPlacer fan (27 candidates); the hot-cell test reads the structure cells only, never all 384. SimView `power_balance` / `stockpile` / `team_owed` read once per think.

## Open items
- AI-25: AiSession builds a fixed sun; the match bootstrap must call `EconomyManager.set_sun` for a moving one (`needs app`).
- Deprecated (R0 A-184): the `military` keys `muster`, `muster_period_s`, `muster_reserve_ore`, `muster_queue_max` are a tier-independent stand-in for 05 s7.7; an empty `muster` is valid and inert. AI-26 set `muster` to `{}` (the rosters drive production); the keys stay until a major version (10 s4.1).

## Test entry points

`godot/test/unit/sim_ai/commander/`: `test_book_condition.gd` (grammar), `test_site_tokens.gd` (tokens, `MapSites`), `test_build_planner.gd` (BP1), `test_opening_book.gd` (OB1-OB5, `BookRun` bytes), `test_command_governor.gd` (CG1, CG2, bytes), `test_commander_brain.gd` (CB1, CB2, bytes, governor section), `test_commander_perf.gd` (the Commander row), `test_book_move_reach.gd` (OB6), `test_affordable_owed.gd`, `test_affordable_owed_book.gd` (OB1 affordable, owed, same-think deduction), `test_book_site_aim.gd` (OB6 / BP1: the build `presence` and a paired `order move` aim at, AI-55), `test_military.gd` (AI-27: `MilitaryParams` incl. an empty `muster`, `Squad` bytes, `ForcePool.pick` / reach, `MilitaryManager` raid requests and bytes, CB3 FORMAT 2, MM6 defence GUARD, no PRODUCE on an empty muster), `test_squad_runner.gd` (MM3: FORM -> INGRESS, the leader at the rally point, rejoin, ABORT on the rest of the route and on losses, the unissued timeouts), `test_economy.gd` (AI-25: EconomyParams, EC4 day side / `resolve_at` / `radius_gap_m` / `supplied`, EC5 deferred pair + `when_of` gate, EC6 type and fan, EC7 bytes + FORMAT 3, OB7 `power_full`), `test_economy_rules.gd` (EC2: `roster_reserve_ore` before an Expansion start, a running Outpost job holds its Ore). Scenarios `godot/test/sim/ai/`: `test_sc40_opening_vanguard.gd` (SC-40), `test_sc41_all_books.gd` (SC-41), `test_sc42_rate_cap.gd` (SC-42, CG1), `test_sc27_governed.gd` (SC-27 with the governor, CG2), `test_sc43_commander_fog.gd` (SC-43 with the real Commander), `test_sc47_commander_save_load.gd` (CB3), `test_sc41_outpost_ring_k.gd` (OB6 / BP1 on the SC-41 world with ring 0 blocked, AI-55), `test_ai27_raid_launch.gd` (MM2, MM3: each bot raids; a siege from EXPAND), `test_ai27_ambush_abort.gd` (MM3 ABORT), `test_ai27_military_perf.gd` (MM perf); AI-25: `test_sc44_commander_defends_raid.gd` (SC-44), `test_ai25_power_band.gd` (the 10-minute power acceptance), `test_ai25_economy_perf.gd` (EC perf, and the whole Commander think after the hand-over), `test_ai25_save_load.gd` (EC7); the AI-27 acceptance soak is `godot/test/soak/test_ai27_military_soak.gd` (4 bots, 20 min; dev box, not CI). Fixtures `ai23_kit.gd`, `bot_profiles.json`, `ai23_books.json`.
