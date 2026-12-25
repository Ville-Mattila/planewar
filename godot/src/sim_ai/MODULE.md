# sim_ai - MODULE.md

Contract for `godot/src/sim_ai/**` (05; AI-32). Allowed deps: `core`, `content`, `sim` (`tools/deps.json`). No Nodes, `await`,
signals, `Thread`, autoloads. Randomness only through `Rng.fork(&"ai")`. Reads the world only through `SimView` (vision rules),
writes only through `CommandSinkBase`.

| Field | Value |
|---|---|
| Responsibility | Autopilots, the Commander bot and the Adjutant, run inside the sim tick at R0 B.5 step 3 via `SimAiHook`. |
| Lane owner tier | Opus (Commander / brains); Sonnet for recipes against this file |
| May depend on | `core`, `content`, `sim` |
| Must never touch | Nodes, `net`, `presentation`, `ui`; no `await`, signals, `Thread`, autoloads (`Log` only as below) |
| Autoloads used | `Log`: `AiDriver.add_bot` refusals (R0 A-181); `ScriptedDirector` warns once per timed-out route leg (AI-34) |
| Status | AI-03 (2026-10-14): `CommandSink`. AI-04 (2026-10-14): `AiState`, `AiBatch`, `AiBrain`, `AiDriver` scheduling. AI-09 (2026-10-14): `LandingPilot`, AiState landing fields. AI-12 (2026-10-14): target choice points (`TargetParams`, `TargetContext`, `TowerEnvelope`, `TargetChooser`). AI-08 (2026-10-14): `Overlays` SAFETY / RECOVER_CEILING, `OverlayParams`, the driver's release-edge check. AI-11 (2026-10-20): `Separation`, `Formation`, `FormationParams`, `EscortPilot`, AiState FORMAT 4 (`form_slot`, `form_state`, `form_order`, `sep_age`, `sep_push`). AI-13 (2026-10-21): `DartBrain` (+ `DartModes`, `DartCombat`, `AttackRun`, `DartParams`), `Guidance`, `TeamPicture`, AiState FORMAT 5, the A-89 budget OR in `Overlays.run_safety`. AI-22 (2026-10-21): sub-module `sim_ai/perception` (`Perception`, `ThreatMap`, `TeamIntel`; own MODULE.md), `AiDriver` FORMAT 2 with the intel section. AI-14: Lancer, Bomber, Scout brains; the class brains (Dart included) move to the sub-module `sim_ai/brains` (own MODULE.md); AiState FORMAT 6 (`lock_tick`), `AiBrain.bind_intel`. AI-17: the tower brain (`TowerBrain`, `TowerParams` in `sim_ai/brains`), `AiHitLog` + AiState FORMAT 7, one shared tower class in `AiClassTable`, `TeamPicture.near_built`, `TurretAim` (sim/steer). AI-16: the ground follower (`AiGround`, `GroundParams`, `GroundFollower`, 05 s5.7) and AiState FORMAT 8 (the ground block); the Harvester brain is in `sim_ai/brains`. AI-33: SC-47 save/load of the AI state (tests only, no format change). Other brains follow. AI-23: sub-module `sim_ai/commander` (opening book, `BuildPlanner.resolve_site`, `CommanderBrain`; own MODULE.md), `AiBrain.serialize` / `deserialize`, `AiDriver` FORMAT 3 (the bot brain's section after the intel one; FORMAT 2 refused). AI-18: `AiBrain.hears_impacts` / `on_impact`, `AiDriver.on_event(BOMB_IMPACT)` (the Siege Crawler brain is in `sim_ai/brains`; no AiState format change). AI-53: AiState FORMAT 9 (`orbit_i`, the Dart-family orbit integrator). AI-58: `AiSession.make`; `bot_profiles.json` blocks `perception`, `threat`, `opening_book`. AI-21: `SituationCapture` (recorded situations; no format change). AI-27: block `military` (the Commander's `MilitaryManager`, sim_ai/commander); `LandingPilot.release` (DartBrain: a replaced RETURN or a dock leaves no pad claim). AI-15: the Hauler brain (in `sim_ai/brains`), `CommandSink.complete_head` / `fail_head`, `AiBrain.hears_salvage` / `on_salvage` (driver routes SALVAGE_DELIVERED), `LandingPilot` point / open-pad landings, `AiState.LAND_OPEN` / `LAND_POINT` (no format change). AI-28: `AiBots` (the bot table split out of `AiDriver`), `AiDriver.add_bot` / `bind_profiles` / `bot_brain` (R0 A-181), the `CommandGovernor` (sub-module `commander`; `CommanderBrain` FORMAT 4). |
## Public API

```gdscript
class_name CommandSink extends CommandSinkBase     # AI-03: the handle brains take; forwards to the sim's SimSink and counts
func bind(inner: CommandSinkBase) -> void;  func is_bound() -> bool;  func reset_counters() -> void   # AiDriver binds it each on_tick; AI-15: `heads` counts
func complete_head(id: int) -> bool;  func fail_head(id: int, reason: int) -> bool;  func set_head_progress(id: int, value: int) -> bool   # AI-15: forwards to the sim's ControlOrders C4 / C5 (R0 A-61)
func submit(cmd: Command) -> CommandResult         # via SimSink: validated, rate-limited, applied in step 1 of the next tick
func drive(id: int, input: PilotInput) -> bool     # false if POSSESSED or dead (S11), slot untouched
func end_overlay(id: int) -> void                  # TA-59: AiDriver calls it when an overlay ends; clears the replicated overlay byte
func adjutant_alert(team: int, player: int, def_id: int, pos: Vector3) -> void;  func set_ai_tag(id: int, tag: int) -> void   # alert: AI-29 forward; tag: replicated ai_tag u8 (05 s6.1); read back as SimView.ai_tag
func pathing() -> Pathing                          # inner's Pathing; null when unbound
var submits: int; var drives: int; var drives_refused: int; var tags: int   # counters for AiDriver.stats()
class_name AiState extends RefCounted              # AI-04: SoA by entity slot (05 s4.3) + scheduling arrays cls/eid/stagger/last_wake/wake_pending
func _init(slots: int = EntityStore.SLOT_COUNT) -> void;  func ensure_capacity(slots: int) -> void;  func clear_slot(s: int) -> void
func set_mode(id: int, m: int, tick: int) -> void;  func registered_count() -> int
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool   # only registered slots, ascending
# AI-09 (FORMAT 2): land_phase / land_attempts / land_abort / land_flags (u8), land_bearing / land_mark / land_ga_dir (Vector3),
# integ (Vector2), ground_h / lift (f32) per slot; pad_claim by pad slot, written after the records (non-zero, ascending)
const LAND_BUSY: int; const LAND_THREAT: int; const LAND_FOREIGN: int       # land_flags bits, refreshed at think; AI-15: LAND_OPEN, LAND_POINT are kept across thinks
# AI-08 (FORMAT 3): overlay / ov_flags (u8) per slot after fire_mask; the overlays use `integ`; AI-11 (FORMAT 4): form_slot / form_state / sep_age (u8) per slot after ov_flags, form_order (i32) after last_wake, sep_push (Vector3) after land_ga_dir; NO_SLOT = 255; form_slot k + ROSTER_WIDTH = overflow escort; sep_age = Separation.AGE_* flags
const NO_SLOT: int; const ROSTER_WIDTH: int      # form_roster (by escortee slot * ROSTER_WIDTH + class slot -> escort EntityId) is derived: rebuilt by deserialize, not in the bytes
const OV_PULL_UP: int; const OV_RTB_SENT: int; const OV_POSSESSED: int; const OV_SVC_PAUSED: int      # ov_flags bits (OV_SVC_PAUSED: AI-45, an ALERT WAITING_FOR_ICE / WAITING_FOR_ORE named this docked ship; no new bytes; `AiBrain.hears_service_pause()` false by default, true for the Dart family; the `_scan_overlays` fast skip ignores the bit)
# AI-13 (FORMAT 5): sub / passes / prev_mode / wp / bflags (u8) after land_flags, seen_tick / mark_tick / burst_tick / order_tick (i32) after form_order, home / goal (Vector3) after sep_push, hp_mark / clear_m / aim_err (f32) after lift
# AI-14 (FORMAT 6): lock_tick (i32) after order_tick: the start tick of the Lancer's current rocket lock hold (0 = none); FORMAT 5 bytes are refused
# AI-17 (FORMAT 7): the AiHitLog record (21 bytes: tick i32, victim i32, team u8, pos 3 x f32) per slot after rtb_floor, before the path; FORMAT 6 bytes are refused
# AI-16 (FORMAT 8): the AiGround record (35 bytes) per slot after the hit record, before the path; AI-53 (FORMAT 9): orbit_i (f32) per slot after rtb_floor, before the hit record; FORMAT 8 bytes are refused
var orbit_i: PackedFloat32Array                    # AI-53: the DartModes orbit's radial integrator (inward only, in [-0.5, 0]; brains/MODULE.md DB9)
var ground: AiGround                               # AI-16: the ground follower's state by slot (route progress, stuck window, strikes, threat tick)
var tower_target_count: PackedByteArray; var counted_class: int   # AI-17 (derived, not in the bytes): target_count for registered entities of `counted_class` only; `AiDriver.set_brain` sets it for a brain whose `counts_targets()` is true (before registration and before deserialize, like the brains)
var hits: AiHitLog                                 # AI-17: the last HIT each registered entity landed, by attacker slot (written by AiDriver.on_event(HIT), read by the tower choice point)
var target_count: PackedByteArray                  # AI-13: by slot, registered slots whose target is it (derived: rebuilt by deserialize, not in the bytes)
var rtb_floor: PackedFloat32Array                  # AI-13 (FORMAT 5, after aim_err): the cached RTB fuel floor, 0 = unset
func set_target(s: int, t: int) -> void            # AI-13: the one writer of `target` (keeps target_count)
class_name AiBatch extends RefCounted              # ids of one class sorted by slot + `due` scratch
func add(id: int) -> bool;  func remove(id: int) -> bool
class_name AiBrain extends RefCounted              # per-class brain; base is a no-op
func think_batch(ids: PackedInt32Array, n: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void
func act_batch(ids: PackedInt32Array, view: SimView, st: AiState, sink: CommandSink) -> void
func think_bot(slot: int, tier: int, tick: int, view: SimView, sink: CommandSink) -> void;  func set_bot_script(_slot: int, _script_id: StringName) -> bool   # AI-34
const HEAD_ENDED: int;  static func end_head(id: int, st: AiState, sink: CommandSink, reason: int = -1) -> bool   # AI-59: complete_head (-1) or fail_head(OrderFail); true: popped and the next head is new to the brain (brains/ OE)
func bind_rng(rng: Rng) -> void                    # AI-13: AiDriver binds its Rng.fork(&"ai") stream on set_brain and after deserialize
func counts_targets() -> bool                      # AI-17: true for the tower brain: AiState.tower_target_count counts its class (the 05 s6.8 crowd term)
func bind_intel(_intel: TeamIntel) -> void          # AI-14: AiDriver binds its TeamIntel on set_brain and set_intel (null: none); brains only read it
func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool   # AI-23: S4 bytes of a brain with state of its own (the Commander); AiDriver writes the bot brain's after the intel section
func hears_service_pause() -> bool   # AI-45: true for ship brains that dock (DockedMode.note_alert records their pauses)
func hears_impacts() -> bool;  func on_impact(_id: int, _ev: SimEvent, _st: AiState) -> bool;  func hears_salvage() -> bool;  func on_salvage(_id: int, _ev: SimEvent, _st: AiState) -> bool   # AI-15 salvage pair = the same for SALVAGE_DELIVERED (the Hauler's head completion); AI-18: BOMB_IMPACT per registered id of a hearing class, before the thinks; true = wake (the Crawler's relocation)
class_name LandingPilot extends RefCounted         # AI-09: RETURN landing of one ship class over LandingController (05 s5.5)
const RTB_KEYS: PackedStringArray;  const DOCKED: int
var def: ShipDef; var prm: LandingParams; var gains: FlightGains; var probe_params: ProbeParams; var terrain: Terrain; var pad_radius_by_def: PackedFloat32Array
func _init(ship_def: ShipDef, common: FlightCommonDef, rules: RulesDef, flight_gains: FlightGains, landing: LandingParams, probe: ProbeParams, rtb: Dictionary, t: Terrain, pad_radius: PackedFloat32Array) -> void
func needs_rtb(id: int, view: SimView) -> bool;  func fuel_floor(id: int, view: SimView) -> float;  func hp_floor() -> float   # AI-13: needs_rtb's two terms (a brain caches the floor)
func begin(id: int, pad: int, st: AiState) -> void;  func begin_open(id: int, pad: int, st: AiState) -> void;  func begin_point(id: int, at: Vector3, st: AiState, at_phase: int = LandingController.Phase.TRANSIT) -> void;  func on_point(id: int, view: SimView, st: AiState, touch_m: float) -> bool # AI-15: open pad of another team (LAND_OPEN) / a ground point `st.goal` (LAND_POINT) / touched down; RETURN start or divert: L1 TRANSIT on `pad`
func phase(id: int, st: AiState) -> int;  func release(id: int, st: AiState) -> void   # AI-27: drop the pad claim, phase DONE (a replaced RETURN)
func think(id: int, view: SimView, st: AiState) -> void;  func act(id: int, view: SimView, st: AiState, out: PilotInput) -> int   # LandingController.step into `out`; the brain drives it
func select_pad(id: int, view: SimView, exclude: int, st: AiState) -> int   # 05 s5.5 score, fuel rejection, nearest fallback
class_name AiClassTable extends RefCounted          # AI-37: def id -> class batch; ships then ground units in def order, AI-17: then ONE class shared by every tower def, NONE (255) for the rest
const NONE: int;  static func from_content(c: ContentSet) -> PackedByteArray;  static func class_of(table: PackedByteArray, def_id: int) -> int
static func tower_class(c: ContentSet) -> int       # AI-17: the tower class index (NONE without a tower def or when the 16 classes are full)
class_name AiSession extends RefCounted        # AI-58: the shipped driver from content only (reads nothing under res://test); `perception`/`threat`/`opening_book`/`military` (AI-27)/`economy` (AI-25) from `bot_profiles.json` via `ContentSet.bot_blocks`
const BOT_CLASS: int;  static var last_error: String   # 15: the Commander brain class; the reason of the last null `make` (sim_ai cannot log)
static func make(content: ContentSet, terrain: Terrain, map_dir: String, rng: Rng, teams: PackedInt32Array) -> AiDriver   # class table; brain + overlay per autopilot (Dart, Lancer, Bomber, Scout, Harvester, Crawler; the Hauler none yet), tower brain, TeamIntel on `teams`, CommanderBrain on build_orders.json; null (reason in `AiSession.last_error`) on a missing block, a def whose autopilot is absent, bad features.json or a book that does not compile. Caller: set_ai_hook, register pre-hook units, schedule_bot
class_name AiDriver extends SimAiHook              # AI-04
func _init(rng: Rng = null, think_period_ticks: int = 10, cut_period_ticks: int = 15, bot_periods: PackedInt32Array = PackedInt32Array([90, 30, 30, 30])) -> void
func set_bot_script(slot: int, script_id: StringName) -> bool;  func think_period() -> int;  func set_offline_profile(lite: bool) -> void;  func set_cut_rung1(on: bool) -> void;  func ai_rng() -> Rng;  func set_brain(cls: int, brain: AiBrain, bot: bool = false) -> void
func register(id: int, cls: int) -> bool;  func unregister(id: int) -> bool;  func wake(id: int, tick: int) -> bool;  func on_event(ev: SimEvent) -> void          # SPAWN registers by def class (AI-37, A-71); HIT wakes; DEATH unregisters and wakes hunters; BOMB_IMPACT -> on_impact (AI-18)
func set_class_table(table: PackedByteArray) -> void                         # AI-37: def id -> class byte (AiClassTable); empty: SPAWN registers nothing
func schedule_bot(slot: int, tier: int) -> void;  func unschedule_bot(slot: int) -> void;  func bot_due(slot: int, tier: int, tick: int) -> bool
func add_bot(slot: int, profile_id: StringName) -> void;  func set_adjutant_runner(a: Adjutant) -> void;  func adjutant() -> Adjutant;  func set_adjutant(slot: int, profile_id: StringName, enabled: bool, toggles: int) -> void   # AI-28 (R0 A-181): easy / normal / hard / brutal -> schedule_bot; an unknown or `adjutant_*` id or a bad slot: Log.error, no change; AI-29: sim_ai/adjutant/MODULE.md; its state is the last section of `serialize`
func bind_profiles(c: ContentSet) -> void;  func bot_brain() -> AiBrain   # AI-28: the tier ids add_bot resolves (AiSession.make binds them); the Commander brain, read-only (MatchSun.economy_of)
func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void;  func serialize() -> PackedByteArray;  func deserialize(bytes: PackedByteArray) -> bool   # AI-59 (R0 A-198): false = refused whole, the driver empty as the session made it; wholly empty bytes = fresh, true
func stats() -> Dictionary;  func reset_stats() -> void;  func set_overlay_params(cls: int, p: OverlayParams) -> void;  func set_terrain(t: Terrain) -> void   # stats: + "overlay_ticks" (AI-08); per-class overlays; the map's Terrain (default flat datum)
const FORMAT: int                                   # = AiDriverCodec.FORMAT
func set_intel(intel: TeamIntel) -> void;  func threat_map(team: int) -> ThreatMap;  func perception(team: int) -> Perception   # AI-22: per-team intel (sim_ai/perception/MODULE.md), refreshed before the brains; AI-14: set_intel also binds it to every brain
class_name AiDriverCodec                         # AI-59 (R0 A-198): the driver's S4 bytes, FORMAT 4: FORMAT u8, body size u32, hash(body) u32, body = flags, reg counter, bots, RNG, then SECTIONS (state, intel, bot_brain, adjutant), each always written behind its length (0 = none); const FORMAT, HEADER_BYTES: int, SECTIONS: PackedStringArray
static func write(d: AiDriver) -> PackedByteArray;  static func pack(body: PackedByteArray) -> PackedByteArray;  static func read(d: AiDriver, bytes: PackedByteArray) -> bool
class_name AiBots extends RefCounted             # AI-28: the driver's bot table (slots, tiers, 90 / 30 / 30 / 30 periods, stagger 4, the S4 bytes); `tier_of` -1: unknown or Adjutant id
var slot: PackedInt32Array; var tier: PackedInt32Array;  func _init(periods: PackedInt32Array) -> void;  func bind_profiles(c: ContentSet) -> void;  func tier_of(id: StringName) -> int
func schedule(s: int, t: int) -> void;  func unschedule(s: int) -> void;  func due(s: int, t: int, tick: int) -> bool;  func write(b: StreamPeerBuffer) -> void;  func read(b: StreamPeerBuffer) -> bool
```

```gdscript
class_name FormationParams extends RefCounted      # AI-11: separation + formation numbers (05 s5.4, s5.6) and the SL-2 wing slots, read-only
const SEP_KEYS: PackedStringArray;  const FORM_KEYS: PackedStringArray       # required keys of the `separation` / `formation` blocks
var sep_radius_m: float; var sep_gain: float; var sep_push_mps: float; var query_radius_m: float                 # 05 s5.4: 60, 1.0, 20; query <= Spatial.ring2_m (187.9 m)
var look_s: float; var look_miss_m: float; var look_lag_s: float; var look_eff: float; var look_min_s: float; var look_max_mps: float; var look_brake: float   # AI-11 look-ahead
var class_slots: PackedVector3Array; var wing_slots: PackedVector3Array      # (right, forward, up) m; class: tangent frame of the escortee, wing: leader body frame
var k_form: float; var speed_cap_mult: float; var engage_radius_m: float; var rejoin_radius_m: float; var break_utility: float; var max_break_frac: float; var min_heading_speed: float
var wing_tolerance_m: float; var focus_timeout_s: float; var focus_leash_m: float; var break_radius_m: float; var break_s: float; var ceiling_m: float   # wing.json + rules.ceiling_soft_m
static func from_dict(sep: Dictionary, form: Dictionary, wing: WingDef, ceiling_soft_m: float, engage_m: float, ring2_m: float = INF) -> FormationParams   # null on a missing key / bad slot table (1..ROSTER_WIDTH); query_radius_m clamped to Spatial.ring2_m; wing may be null; AI-14: an empty `form` = separation only (no class slots)
func slot_count(wing: bool) -> int
class_name Separation extends RefCounted           # AI-11: 05 s5.4 friendly separation, static only
static func push(id: int, p: Vector3, v: Vector3, team: int, view: SimView, prm: FormationParams) -> Vector3   # velocity to add to the guidance command; one ids_near
const AGE_FRESH: int; const AGE_CLOSING: int                               # sep_age bits: the last think refreshed; that refresh found a closing pair
static func needs_refresh(age: int) -> bool                                 # false only right after a refresh that found no closing pair
static func term(s: int, id: int, p: Vector3, v: Vector3, team: int, view: SimView, prm: FormationParams, st: AiState) -> Vector3   # the one refresh / hold policy: push into st.sep_push[s] or hold it once
class_name Formation extends RefCounted            # AI-11: 05 s5.6 slot geometry, static only
static func slot_world(lp: Vector3, lv: Vector3, lb: Basis, idx: int, wing: bool, prm: FormationParams) -> Vector3   # lb = SimView.basis(leader); clamped to the soft ceiling
static func v_cmd(p: Vector3, slot_pos: Vector3, lv: Vector3, cruise: float, prm: FormationParams) -> Vector3       # lv + k_form (slot - p), capped at cruise x speed_cap_mult
static func max_breakers(count: int, prm: FormationParams) -> int;  static func may_break(slot: int, count: int, prm: FormationParams) -> bool
static func free_slot(used: int, limit: int) -> int                        # lowest clear bit below limit, else AiState.NO_SLOT
class_name EscortPilot extends RefCounted          # AI-11: ESCORT of one ship class (05 s3.1, s5.6), the Dart / Lancer brains call it for an ESCORT head
enum Outcome { FORMING, ENGAGING, LOST }
const FORM: int; const ENGAGE: int; const SPENT: int; const DOCKED: int      # form_state values (SPENT: a FOCUS / BREAK timed out, FORM until the order is re-issued)
var def: ShipDef; var prm: FormationParams; var gains: FlightGains
func _init(ship_def: ShipDef, params: FormationParams, flight_gains: FlightGains) -> void
func think(id: int, view: SimView, st: AiState, tick: int, threat: int = 0, utility: float = 0.0) -> Outcome   # writes guidance_vel / guidance_point / target; LOST: brain fails the order to AUTO
func act(id: int, view: SimView, st: AiState, out: PilotInput) -> bool    # track_velocity on guidance_vel; false while ENGAGE or without an escortee
func release(id: int, st: AiState) -> void;  func slot_error(id: int, view: SimView, st: AiState) -> float
```
```gdscript
class_name AiTag                                   # AI-13 (R0 B.17 A-94): enum holder, `enum Tag` (Enumerations below)
class_name Guidance extends RefCounted             # AI-13: shaping shared by brains and overlays (05 s5.3; A-69, A-89), static
static func band_vz(agl: float, band_agl: float, alt: float, max_alt: float, kp: float, vz_max: float) -> float
static func level(dir_h: Vector3, speed: float, vz: float, u: float, up: Vector3) -> Vector3
static func lifted(v_cmd: Vector3, vel: Vector3, up: Vector3, lift: float) -> Vector3;  static func cleared(v_cmd: Vector3, vel: Vector3, up: Vector3, need: float) -> Vector3
static func floored(v_cmd: Vector3, up: Vector3, agl: float, floor_agl: float, kp: float, vz_max: float) -> Vector3
static func sink_limited(v_cmd: Vector3, b: Basis, up: Vector3, g: FlightGains, room: float) -> Vector3   # at most one pull_up_loss
static func drop_free_clearance(r: ProbeResult, gravity: float) -> float;  static func budget_low(visible: float, b: Basis, v: Vector3, up: Vector3, g: FlightGains) -> bool
static func pull_up_due(terrain: Terrain, b: Basis, p: Vector3, v: Vector3, up: Vector3, g: FlightGains, sample_s: float, visible: float) -> bool
static func toward(p: Vector3, to: Vector3, up: Vector3) -> Vector3;  static func ground_dist(a: Vector3, b: Vector3) -> float
class_name TeamPicture extends RefCounted          # AI-13: per team, the visible enemy ships of the Vision epoch (built once, shared by its choice points)
var builds: int; var period: int
func epoch(team: int, tick: int) -> int;  func reset() -> void
func enemies(view: SimView, team: int, tick: int) -> PackedInt32Array;  func near(view: SimView, team: int, tick: int, origin: Vector3, radius: float) -> int;  func near_ids() -> PackedInt32Array
func near_built(view: SimView, team: int, tick: int, origin: Vector3, radius: float) -> int   # AI-17: near on the positions of the build (no SimView read per ship; the caller adds the one-epoch drift to `radius` and re-checks live)
```
```gdscript
class_name OverlayParams extends RefCounted        # AI-08: per-class overlay numbers from the autopilot def (05 s2.4, s4.4), read-only
const KEYS: PackedStringArray                      # safety_clear/min_hold/max_hold/force_rtb_fuel01, recover_ceiling_gamma_deg / _exit_alt_m
var bridge: BridgeParams; var ground: bool; var clear_tti_s: float; var min_hold_ticks: int; var max_hold_ticks: int
var force_rtb_fuel01: float; var rc_gamma_rad: float; var rc_exit_alt_m: float; var ceiling_hard_m: float; var v_cruise: float
static func for_ship(ap: Dictionary, def: ShipDef, rules: RulesDef, tick_hz: int, flight_common: FlightCommonDef) -> OverlayParams   # null on a missing key; R0 B.15 A-90
static func for_ground(ap: Dictionary, rules: RulesDef, tick_hz: int) -> OverlayParams              # safety_min_hold_s only
class_name DockedMode extends RefCounted           # AI-45: DOCKED mode against the real Docking (R0 B.24 A-119), static
static func note_alert(st: AiState, ev: SimEvent, brains: Array[AiBrain]) -> void   # ALERT WAITING_FOR_ICE / ORE (a = kind, b = ship of a class whose brain `hears_service_pause`) -> OV_SVC_PAUSED, kept across Overlays.enter / clear; AiDriver.on_event feeds it
static func leaves(id: int, s: int, view: SimView, st: AiState, needs_order: bool, auto_launch01: float) -> bool   # service_progress full, or paused and fuel01 >= auto_launch01; the Bomber: an order head exists; a RETURN head only once the service is full (A-167)
static func clear(st: AiState, s: int) -> void;  static func attack_over(id: int, view: SimView, st: AiState, sink: CommandSink) -> bool   # clear: ends the pause memory (the ship flew); attack_over (AI-59): completes the docked ship's ATTACK on a dead target
static func leaves_launch_pad(id: int, s: int, view: SimView, st: AiState, needs_order: bool, auto_launch01: float, launch_by_def: PackedByteArray) -> bool   # R0 A-189 (appended; `leaves` unchanged): true at once when the ship is docked on a `launch_pad` structure (Shipyard, `PadTables.launch`) unless needs_order (Bomber: `leaves`), else `leaves`
class_name PadTables extends RefCounted             # AI-32: per-def pad tables of the Dart family, static, built once at fill
static func radius(c: ContentSet) -> PackedFloat32Array;  static func launch(c: ContentSet) -> PackedByteArray   # StructureDef.pad_radius_m (pads > 0) / `launch_pad` (R0 A-189), by def id
class_name AiDebug extends RefCounted              # AI-32: inspector data, read-only, allocates (never on a think path)
static func tag_name(tag: int) -> StringName;  static func unit_state(st: AiState, id: int) -> Dictionary   # `AiTag.Tag` ordinal -> HUD name (&"?" unknown); {registered, id, class, mode, tag, mode_since, prev_mode, target, aux_id, overlay, ov_flags, sub, wp, order_tick}; Commander: `CommanderBrain.debug_state(slot)` (commander/MODULE.md)
class_name Overlays extends RefCounted             # AI-08: 05 s2.4 overlays executed in step 3, static
const NONE: int; const SAFETY: int; const RECOVER_CEILING: int   # = ControlMachine.Overlay ordinals
static func enter(id: int, v: SimView, st: AiState, p: OverlayParams, tick: int) -> void   # release edge: RECOVER_CEILING at >= ceiling_hard_m, else SAFETY
static func clear(st: AiState, s: int) -> void;  static func scan(ids: PackedInt32Array, view: SimView, state: AiState, op: OverlayParams, tick: int, p: int, out: PackedInt32Array) -> int
static func run(id: int, v: SimView, st: AiState, p: OverlayParams, terrain: Terrain, sink: CommandSink, tick: int, probe: ProbeResult, out: PilotInput) -> bool   # true: ended
static func run_safety(id: int, v: SimView, st: AiState, p: OverlayParams, terrain: Terrain, sink: CommandSink, tick: int, probe: ProbeResult, out: PilotInput) -> bool
static func run_recover_ceiling(id: int, v: SimView, st: AiState, p: OverlayParams, terrain: Terrain, sink: CommandSink, probe: ProbeResult, out: PilotInput) -> bool
static func run_ground_safety(id: int, st: AiState, p: OverlayParams, sink: CommandSink, tick: int, out: PilotInput) -> bool
class_name TargetParams extends RefCounted         # AI-12: choice-point constants from an autopilots.json entry (05 s6.2, s6.8)
static func from_dict(d: Dictionary) -> TargetParams   # null unless target_weights, target_dist_falloff_m, target_under_tower_penalty, switch_margin
func bind(entity_index: Dictionary) -> void;  func weight(def_id: int, loaded: bool, building: bool = false) -> float   # class name -> def id; `hauler_loaded` pseudo class; AI-14: `structure_building` (a structure under construction)
const BUILDING_KEY: StringName; var w_building: float   # AI-14: the structure_building weight (0: off; the chooser reads the flags only then)
static func num(d: Dictionary, key: String, fallback: float) -> float;  static func as_num(v: Variant, fallback: float) -> float   # typed JSON readers
static func dict_of(d: Dictionary, key: String) -> Dictionary;  static func entity_def(entity_index: Dictionary, name: StringName) -> int
static func for_tower(d: Dictionary) -> TargetParams   # AI-17: an `ap_tower` entry's optional tower_* / guard_mult / attacked_* / max_candidates keys only (no ship keys required)
var max_candidates: int   # default 8: cost bound of a choice point
var switch_margin: float; var tower_switch_margin: float; var rank_weights: PackedFloat32Array   # + the 05 inline multipliers (optional keys)
class_name TowerEnvelope extends RefCounted        # AI-12: one tower def's envelope + priority, built from the towers.json `tower` block (C2-15)
static func from_block(block: Dictionary, entity_index: Dictionary, params: TargetParams) -> TowerEnvelope
func in_envelope(h_rel: float, agl: float) -> bool;  func kind_ok(def_id: int) -> bool;  func base_weight(def_id: int, loaded: bool) -> float
func has_floor() -> bool                           # AI-17: target_agl_min > 0, i.e. the caller must read the terrain at all; in_envelope tests AGL only then
func eligible(p_tower: Vector3, p_t: Vector3, def_id: int, range_m: float, terrain_h: float) -> bool
class_name TargetContext extends RefCounted        # AI-12: per-team preallocated facts (attacked_until / guard_until / targeted_by by slot, enemy tower list, score scratch)
var guard_until: PackedInt32Array;  func guard_attacked(id: int, tick: int) -> bool   # AI-17: attackers of the GUARDed structure (the x2 of choose_tower); attacked_until is the separate x1.5 mark
func mark_attacker(id: int, tick: int, window_ticks: int) -> void;  func attacked_recently(id: int, tick: int) -> bool;  func add_targeter(id: int) -> void;  func remove_targeter(id: int) -> void
func add_tower(pos: Vector3, range_m: float, env: TowerEnvelope) -> bool;  func clear_towers() -> void;  func under_tower(p_t: Vector3, def_id: int, terrain_h: float) -> bool
class_name TargetChooser extends RefCounted        # AI-12: static choice points with hysteresis
static func score_ship(w: float, dist: float, hp01: float, attacked: bool, under_tower: bool, targeters: int, p: TargetParams) -> float
static func score_tower(base: float, attacking: bool, hp01: float, towers_on_it: int, guard_attacker: bool, slew_s: float, p: TargetParams) -> float
static func pick(ids: PackedInt32Array, scores: PackedFloat32Array, n: int, current: int, margin: float) -> int
static func choose_ship(view: SimView, team: int, cand: PackedInt32Array, n: int, origin: Vector3, radius: float, current: int, tick: int, ctx: TargetContext, p: TargetParams, out: PackedInt32Array) -> int
static func choose_tower(view: SimView, team: int, tower_pos: Vector3, aim: Vector3, env: TowerEnvelope, range_m: float, cand: PackedInt32Array, n: int, current: int, tick: int, ctx: TargetContext, p: TargetParams, guarded: int, out: PackedInt32Array, enemies_only: bool = false) -> int   # AI-17: enemies_only skips the alive / team reads (candidates are enemies by construction); x2 by ctx.guard_attacked (not attacked_recently); scores[j] of the first pass is the base weight (no second def read)
class_name AiHitLog extends RefCounted             # AI-17: the last HIT an attacker landed, by attacker slot (05 s6.8 x1.5 / GUARD x2); in AiState FORMAT 7
const NO_TEAM: int; const RECORD_BYTES: int;  var tick: PackedInt32Array; var victim: PackedInt32Array; var team: PackedByteArray; var pos: PackedVector3Array
func resize(slots: int) -> void;  func clear(s: int) -> void;  func record(s: int, hit_tick: int, victim_id: int, victim_team: int, at: Vector3) -> void
func attacking(s: int, of_team: int, now: int, window: int, near: Vector3, r2: float) -> bool;  func guarding(s: int, guarded: int, now: int, window: int) -> bool
func write(b: StreamPeerBuffer, s: int) -> void;  func read(b: StreamPeerBuffer, s: int) -> void
```

```gdscript
class_name AiGround extends RefCounted             # AI-16 (brake_run: unbroken BRAKE ticks driven by the AI, booked by the brain and the ground overlay; RUN_UNKNOWN while a pilot drives): the ground follower's state by slot (in AiState FORMAT 8); the route itself is AiState.path / path_ticket / goal / guidance_point (the cached aim)
const RECORD_BYTES: int                            # 35: five i32, three u8, a Vector3
const RUN_UNKNOWN: int                             # 255: brake_run after a tick the AI did not drive (refused drive, ground SAFETY enter)
var idx: PackedInt32Array; var req: PackedInt32Array; var ver: PackedInt32Array; var stuck_tick: PackedInt32Array; var threat: PackedInt32Array   # route progress; tick of the ticket / last refused request; path-grid face stamp; stuck window start; last threat tick
var faces: PackedByteArray; var strikes: PackedByteArray; var brake_run: PackedByteArray; var stuck_pos: PackedVector3Array   # faces the route crosses (bit per face); stuck strikes (05 s5.7); position at the window start
func resize(slots: int) -> void;  func clear(s: int) -> void;  func write(b: StreamPeerBuffer, s: int) -> void;  func read(b: StreamPeerBuffer, s: int) -> void
class_name GroundParams extends RefCounted         # AI-16: the `follow` block of an autopilot def + the BRAKE hold of ground_common (05 s5.7, R0 C2-09); no defaults
const KEYS: PackedStringArray                      # lookahead_m 40, kp_yaw 2.0, thrust_turn 0.4, turn_slow_deg 45, pivot_m, arrive_m, path_wait_ticks 30, stuck_progress_m 5, stuck_window_s 10, deviate_m, aim_every_ticks
var lookahead_m: float; var kp_yaw: float; var thrust_turn: float; var turn_slow_rad: float; var pivot_m: float; var arrive_m: float; var path_wait_ticks: int
var stuck_progress_m: float; var stuck_window_ticks: int; var deviate_m: float; var aim_every_ticks: int; var brake_ticks: int   # brake_ticks = ceil(ground_reverse_hold_s x hz - 0.5) - 1: BRAKE is never held up to the sim's reverse hold
static func from_dict(follow: Dictionary, common: GroundCommonDef, tick_hz: int) -> GroundParams;  const ORDER_KEYS: PackedStringArray;  static func has_orders(c: ContentSet) -> bool;  static func order_num(c: ContentSet, key: String) -> float   # from_dict null on a missing / non-positive key; AI-59: the order_rules numbers the ground and tower brains read
class_name GroundFollower extends RefCounted       # AI-16: 05 s5.7 ground following, static; state in AiState (path, path_ticket, goal, guidance_point, ground)
enum Poll { IDLE, PENDING, READY, NO_PATH };  enum Drive { FOLLOWING, ARRIVED }
static func flat(p: Vector3, q: Vector3) -> float  # tangent-plane distance at p (ignores the radial offset: hills, bounding radius)
static func request(s: int, from: Vector3, to: Vector3, mask: int, st: AiState, sink: CommandSink, tick: int) -> bool   # Pathing.request via the sink; drops the old ticket and route; false = no ticket (the unit waits and asks again)
static func clear(s: int, st: AiState, sink: CommandSink) -> void;  static func has_route(s: int, st: AiState) -> bool
static func poll(s: int, st: AiState, sink: CommandSink, view: SimView) -> Poll   # an answered ticket becomes st.path[s] (+ faces, version stamp) and is released; NO_PATH: proven none
static func stamp(mask: int, view: SimView) -> int;  static func changed(s: int, st: AiState, view: SimView) -> bool   # a face the route crosses changed (structure, wreck): repath, no strike
static func off_route(s: int, p: Vector3, st: AiState, prm: GroundParams) -> bool
static func stuck(s: int, p: Vector3, tick: int, st: AiState, prm: GroundParams) -> bool;  static func restart_window(s: int, p: Vector3, tick: int, st: AiState) -> void   # < stuck_progress_m in the window
static func wait(s: int, tick: int, st: AiState, prm: GroundParams, out: PilotInput) -> void;  static func book_brake(s: int, buttons: int, st: AiState) -> void;  static func lose_brake(s: int, st: AiState) -> void;  static func stop(out: PilotInput) -> void   # wait: BRAKE only while the unbroken run (brake_run) < brake_ticks, then a BRAKE-free tick; lose_brake = the run is unknown (a pilot drove: the next AI tick has no BRAKE); stop = thrust 0, no BRAKE
static func drive(s: int, p: Vector3, fwd: Vector3, tick: int, st: AiState, prm: GroundParams, out: PilotInput) -> Drive   # pure pursuit; aim rescanned every aim_every_ticks, cached in guidance_point
class_name SituationCapture extends RefCounted   # AI-21: the recorded situation of 05 s11.1 (debug `ai_capture <entity>`; `needs app`: wire the command) as plain data; vision only; debug tooling, allocates, never in a think
const VERSION: int; const ALL_KINDS: int; const DEFAULT_RADIUS_M: float;  static func capture(view: SimView, st: AiState, id: int, radius_m: float = DEFAULT_RADIUS_M) -> Dictionary;  static func to_json(situation: Dictionary) -> String;  static func parse(text: String) -> Dictionary;  static func entity(view: SimView, id: int, observer_team: int) -> Dictionary;  static func order_of(o: OrderSpec) -> Variant;  static func order_from(d: Dictionary) -> OrderSpec;  static func state_of(st: AiState, s: int) -> Dictionary;  static func apply_state(st: AiState, s: int, d: Dictionary) -> void;  static func vec(v: Vector3) -> Array;  static func vec3(a: Array) -> Vector3;  static func num_of(x: Variant) -> float;  static func arr_of(x: Variant) -> Array;  static func dict_of(x: Variant) -> Dictionary;  static func num(d: Dictionary, k: String) -> float;  static func inum(d: Dictionary, k: String) -> int;  static func flag(d: Dictionary, k: String) -> bool;  static func arr(d: Dictionary, k: String) -> Array;  static func dict(d: Dictionary, k: String) -> Dictionary
```

**Overlays (AI-08).** `ControlMachine` sets the store's overlay on release; `SimView` does not expose it, so `AiDriver`
sees the release itself: the control state of an entity marked possessed (or in an overlay) is read every tick, of the
others on their think phase (1/P per tick) or at once through `on_event(POSSESSED)`; the first tick a marked live entity
is not POSSESSED, `Overlays.enter` starts RECOVER_CEILING (at or above `ceiling_hard_m`, the C11 case) or SAFETY. Per
tick, after the class's `act_batch` (so the overlay's `drive` wins): SAFETY holds the release velocity shaped by the A-69 lift
(`integ`, pitch seeded with `Assist.trim_lead`), PULL_UP (`Assist.pull_up`) from TTI < `safety_pull_up_tti_s` until TTI >= `safety_clear_tti_s`,
one RETURN request (FLAG_PREPEND) below `safety_force_rtb_fuel01`, ends at TTI >= clear and >= min hold, or at max hold
unless pulling up. RECOVER_CEILING: heading kept, `recover_ceiling_gamma_deg` path at `v_cruise` + lift, the SAFETY
checks, ends at <= `recover_ceiling_exit_alt_m`. A ship DOCKED / LANDED ends its overlay at once (05 s2.5). Ground SAFETY: BRAKE for `safety_min_hold_s`. An entity in an overlay
does not think; at the end it is woken. LINK_BRIDGE is `Assist.link_bridge` in `SimWorld` step 4 (sim/steer).

## Enumerations (append-only; ordinals frozen; R0 B.3)
- **DOCKED mode (AI-45, A-119).** `DartBrain` (and Lancer / Bomber / Scout) think a docked ship at its class slice: AiTag.DOCKED and no input while `DockedMode.leaves` is false; true (service complete, i.e. SERVICED, or a service pause with `fuel01 >= landing.auto_launch_fuel01`, 0.5 in `autopilots.json`; the Bomber: only when an `order_head` exists, 05 s2.5 row 3; a RETURN head, which `Docking` completes at SERVICED / LAUNCHED (R0 B.34 A-167, BUG-7; no brain pops it), waits for the full service, so the order queued behind it leads the next think) -> LAUNCH, driven every tick with thrust 1.0 along the pad normal (`basis(link).y`) until the sim's thrust hold (`flight_common.launch_thrust_min` / `launch_hold_s`) launches it; the next think after `LAUNCHED` leaves LAUNCH for PATROL above `launch_climb_agl_m`. `landing.auto_launch_fuel01` is optional in the schema (the Bomber has none: `DartParams.auto_launch_fuel01` -1). The pause memory is sticky until the ship flies. A ship DOCKED on a `launch_pad` structure (the Shipyard: no service) leaves at once (R0 A-189): a released Dart relaunches through the D13 hold and patrols, no rally MOVE, the socket is free for the next ship; the Bomber's order rule is unchanged. SC-17 / SC-18: `test/sim/ai/test_docked_mode.gd`.
- `AiTag.Tag` (`sim_ai/ai_tag.gd`; R0 B.17 A-94; the replicated `ai_tag` u8, 05 s6.1): 0 NONE, 1 LAUNCH, 2 PATROL, 3 INTERCEPT, 4 ENGAGE, 5 EXTEND, 6 EVADE, 7 BOMB, 8 RETURN, 9 DOCKED, 10 PULL_UP, 11 MOVE, 12 HOLD, 13 GUARD, 14 ESCORT, 15 LOITER, 16 FLEE, 17 SEARCH, 18 FERRY_PICK, 19 LOAD, 20 FERRY_DROP, 21 TOW, 22 CAPTURE, 23 PICK_FIELD, 24 TO_FIELD, 25 MINE, 26 TO_REFINERY, 27 QUEUE, 28 UNLOAD, 29 SIEGE, 30 RELOCATE, 31 TRACK, 32 OFFLINE, 33 IDLE (0-15 the Dart, AI-13; 16-33 reserved for AI-14 / AI-16 / AI-17 / AI-18; a new word is appended at the end).

## Invariants

- Unbound, `CommandSink` refuses everything (base behaviour). Bound, every call forwards unchanged: it never decides validity.
- `drive` never writes a POSSESSED entity's slot (S11, enforced by `SimSink`).
- Hook bytes: `SimAiHook.serialize / deserialize` are the opaque S4 bytes appended to `SimWorld.serialize()`; bytes that are cut, altered or of another FORMAT are refused whole (A-198, `test/sim/ai/test_save_refusal.gd`): no world loads with a part of its AI state.

- Think when `(tick + stagger) % P == 0`, `stagger` = per-entity round-robin counter (serialized): each entity thinks exactly 30/P times per 30 ticks, phases equally loaded. `P` = 10 (online), 15 offline/Lite or cut-ladder rung 1.
- Wake: next `on_tick`, accepted at most once per 5 ticks per entity. Bots: `(tick + 4 * slot) % P == 0`, P = 90/30/30/30 by tier (R0 C2-13).
- Batches stay sorted by slot (order is a function of state); dead entities are dropped at their next think; POSSESSED ones are skipped.
- Perf (03 s4.2 AI row): scheduling only, 400 units, no-op brain: ~130 us/tick on the dev machine (`test_ai_driver_perf.gd`).
- R0 B.12 A-71: `SimWorld` forwards the previous tick's drained events to `SimAiHook.on_event` before `on_tick` (TA-57); `AiDriver.on_event` registers AI-driven entities on SPAWN (def -> class table) and unregisters on DEATH (AI-37); `register()` stays public for rigs. Periods come from `autopilots.json` / `bot_profiles.json` with AI-19.
- OV1: an overlay starts on the tick of the release (no latency) for an entity the driver knew to be possessed; overlays run every tick, after the class's act; an entity in an overlay never thinks and is woken when it ends; possession drops it (`test_overlays.gd`, SC-11).
- OV2: SAFETY never ends during a PULL_UP; it ends at TTI >= `safety_clear_tti_s` after `safety_min_hold_s`, else at `safety_max_hold_s` (SC-11: overlay ends with TTI >= 4 s).
- OV3: one RETURN request per overlay at most, none when fuel is above the threshold or the head is already RETURN (SC-12).
- OV4: overlay state (`overlay`, `ov_flags`, `integ`, `overlay_since`, `guidance_vel`, `tti`) is in the S4 bytes; restore + continue is byte-identical (`test_overlays_deterministic_and_s4`).
- Perf (AI-08, `test_overlays_perf.gd`, best of 6): release-edge check +0.17 us per registered unit per tick (+69 us at 400); one overlay tick (`Overlays.run`: 6 height samples + `track_velocity`) 10-12 us, against the 05 s10 act row's 6 us per ship: overlays run on released ships only (a handful per tick), never on the roster.
- The def -> class table (`set_class_table`, AI-37) is session configuration, not part of the S4 bytes: a restored session calls `set_class_table(AiClassTable.from_content(...))` again before the next tick.
- Resolved by TA-59: the SAFETY RETURN (FLAG_PREPEND) goes through `SimSink.submit` as a system order (issuer -1, no rate token); `SimView.overlay(id)` and `CommandSinkBase.end_overlay(id)` clear the replicated overlay byte when SAFETY / RECOVER_CEILING ends (`AiDriver` calls it).
- Open (needs content, AI-19): `autopilots.json` with the `safety_*`, probe and `flight` keys and the AI-08 additions `recover_ceiling_gamma_deg` (-20) and `recover_ceiling_exit_alt_m` (1400) in the schema; the session builds `OverlayParams` per class and calls `set_terrain(world.terrain())`.
- TC1: choice points read only `SimView` candidates that are alive, enemy and `visible_to(team, id)`; ties go to the earlier candidate; a new choice must exceed `switch_margin` (tower: `tower_switch_margin`) times the current's score, a current no longer a candidate is dropped (`test_target_chooser.gd`). No envelope or priority literal in `sim_ai/`: both come from `towers.json` via `TowerEnvelope`.
- TC2: cost is bounded by `TargetParams.max_candidates` (8): one cheap pass keeps the best N by `w / (1 + dist / falloff)` (insertion into the caller's `out`), then only those are fully scored; `out` and `ctx.scores` must hold N (asserted). 05 s10 think row = 25 us for 6 probes + 1 neighbour query + 1 choice point; measured `choose_ship` N=8 ~43 us with a typed-array fake view (3x CI tolerance bound 75 us), n=64 ~207 us (`test_cost_of_one_choice_point_at_the_budget_row`): over the row on this desktop debug build, so brains call it at most every other think or with a pre-filtered N <= 4 until the Architect revisits the row. The modifiers can reorder candidates the pre-score ranks 9th or lower; accepted.
- TC4 (AI-17): the tower choice point separates the two marks: `ctx.attacked_until` = the candidate hit a STRUCTURE of the tower's team (`AiHitLog` victim, one `def_id` read) within `attacked_window_s` with the hit inside `tower_attack_radius_m` of the tower (x1.5); `ctx.guard_until` = it hit the GUARDed structure within the window (x2, only under a GUARD order). The brain writes both per candidate at each think (scratch, never state). The crowd term (x0.7 above `tower_crowd_count` towers) reads `AiState.tower_target_count`: towers only (`test_tower_counts.gd`). `TowerEnvelope.in_envelope` tests the AGL floor only when `target_agl_min` > 0 and the chooser reads `terrain_height` only then (`has_floor`).
- GF1 (AI-16, 05 s5.7, R0 C1-05; `test_ground_follower.gd`): a route is asked with `Pathing.request` and answered by polling the ticket (`poll`, every act while pending); there is no AI-side query cap and no A* in sim_ai. A unit without a route waits: BRAKE for at most `brake_ticks` (14 at 30 Hz, one short of the sim's reverse hold, so waiting never reverses a unit), then thrust 0 without BRAKE. Pure pursuit: yaw = `kp_yaw` x heading error (left +, clamped), thrust 1.0 falling to `thrust_turn` at `turn_slow_deg`, a pivot on the spot near the goal when the error is large; arrival within `arrive_m` flat distance. Distances are flat so a hill never keeps a goal out of reach.
- GF2 (AI-16): route health is the brain's, from `GroundFollower`: a ticket unanswered `path_wait_ticks` is one strike, `NO_PATH` skips to strike 2, less than `stuck_progress_m` in `stuck_window_s` is one strike, a changed path-grid face on the route or a unit farther than `deviate_m` from it repaths without a strike. Strike 1 repaths, strike 2 picks another destination, strike 3 gives the destination up (no `ORDER_FAILED(STUCK)` call exists on `CommandSinkBase`: needs sim, brains/MODULE.md Open).
- SV1 (AI-33, SC-47; `test/sim/ai/test_sc47_save_load_ai_state.gd`): a restore is `SimWorld.deserialize(bytes, content, hook)` into a driver configured as a session does (class table, brains, overlay params, `set_intel`, `bind_fields`; then `set_terrain` after) and nothing else; the driver bytes round-trip equal, and the next 300 ticks match a continuous run in `mode`, `target`, `aux_id` every tick and in the S4 bytes (mixed air skirmish, 3 seeds, saved at 20 s and at 10:00, each save asserted to hold non-default aux_id / land_phase and, at 10:00, dead units; Harvesters saved at 15 / 40 / 75 s). Any new AI state a brain keeps outside `AiState` / `TeamIntel` breaks this test: put it in the bytes (and bump FORMAT). AI-33b (`test_sc47_skirmish_save_load.gd`, CI shard `sim-ai-d`): the same on an `AiSession.make` match with Commander bots, the Adjutant and the caretaker saved at 10:00; Commander, Adjutant and world bytes equal every tick.
- GF3 (AI-16): the ground block is in the S4 bytes (FORMAT 8; FORMAT 7 refused), `test_ai16_contract.gd`; restore + continue mid-cycle is byte-identical (`test_harvester_brain.gd`).
- HL1 (AI-17): `AiDriver.on_event(HIT)` records `(tick, victim, victim team, position)` for a registered attacker (`state.eid` = `ev.b`) and nothing for another; the record is cleared with the slot and is in the S4 bytes (FORMAT 7; `test_ai_hit_log.gd`: round trip, FORMAT 6 refused, growth with capacity). `TeamPicture.near_built` returns the ships whose position at the build was within `radius`: the caller widens `radius` by the farthest a ship moves in one epoch (`TowerParams.slack_m`) and the chooser filters by the live range.
- TC3: `ctx.targeted_by` counts the chooser itself when it holds `current`; the chooser subtracts it, so focus fire counts the other ships only.
- Resolved by AI-13 (R0 B.15 A-89): `Overlays.run_safety` starts PULL_UP at TTI < `safety_pull_up_tti_s` OR when the visible clearance (AGL, one height sample, or the probe's worst drop-free clearance) is below `FlightController.pull_up_loss` (`test_safety_overlay_ors_the_pull_up_budget_into_its_trigger`; SC-11 on cradle).
- Open (AI-12): optional `autopilots` keys read by `TargetParams` (`attacked_mult`, `low_hp_mult`, `focus_mult`, `tower_*`, `guard_mult`, `tower_rank_weights`) **need content** in `autopilots.schema.json`; they default to the 05 literals (`TargetParams` constants and `DEFAULT_RANK_WEIGHTS`; flagged, not yet read from a def). The bomb-prediction step and horizon for `Ballistics.predict_impact` are brain parameters from the same def.

- Landing (AI-09): a pad is busy for a ship when another ship occupies it, is first in `pad_queue`, or holds a live claim
  (`pad_claim`: alive, `aux_id` = the pad, phase not HOLD / GO_AROUND); a ship claims at think once inside the gate on a
  free pad and releases on HOLD, GO_AROUND, divert and dock. Pad geometry is cached per pad id (derived, not S4 bytes).
  Pad selection scans `SimView.structures()` once per RETURN start or divert (05 s10: the only roster scan here);
  `w_hangar` and `risk01` are neutral until the threat map lands. The threat flag is any enemy projectile within
  `threat_radius_m` of the pad (bombs / rockets are not distinguishable through SimView yet). **Needs content (AI-19):**
  the `rtb` block gains `hold_fuel_reserve_s` 25, `pad_eta_scale_s` 60, `pad_queue_s` 15, `pad_w_one_queued` 0.6,
  `pad_w_more_queued` 0.3, `threat_radius_m` 300 (05 s5.5 numbers; fixture `test/sim/ai/ai09_params.json`).
- Perf (05 s10, `test_think_and_act_cost`, dev laptop, `LandingWorld` view): think 14.6 us (25 us row), act 14.3 us per
  landing ship (6 us row; 10 us of it is `LandingController.step`, see `sim/steer/MODULE.md`).

- Formation (AI-11, 05 s5.4 / s5.6; `test_formation.gd`, `test_escort_pilot.gd`, `test_sc39_escort_formation.gd`, `test_swarm_separation.gd`): F1 slot offsets are (right, forward, up) in the escortee's tangent frame (class) or body frame (SL-2 wing, `escort_slot >= 0`, `wing.json` back / right / up converted on load); `v_cmd = v_leader + k_form (slot - p)`, capped at cruise x 1.1; a slot above `rules.ceiling_soft_m` is pulled down to it. F2 a class slot is assigned once per order (lowest free index of the escortee's roster row `form_roster`, entries validated against `aux_id` / `form_slot` / liveness on use; no spatial query), kept in `form_slot`, dropped by `release`; with every class slot held, a further escort is an overflow escort: it doubles up on slot `EntityId.slot(id) % n`, stored as that + `ROSTER_WIDTH` outside the roster (the roster names holders only, so restore rebuilds the same rows), keeps it when a holder leaves and never breaks out (the break share counts holders); the brain must call `release` whenever it stops routing a ship to `EscortPilot` (an order replaced without a LOST think), else the stale holder keeps its slot while its `aux_id` is unchanged; at most `max_break_frac` of the escorts (at least one, the higher slots) leave formation, FORM breaks only for utility > `break_utility` within `engage_radius_m` of the escortee, rejoins when the threat is gone or beyond `rejoin_radius_m`; FOCUS / BREAK use the `wing.json` leash and time limits and, once timed out, stay `SPENT` until the order is re-issued (`form_order` = issue_tick). F3 `think` writes `guidance_vel` (formation + separation) and, while ENGAGING, `target`; the brain flies the attack and applies terrain shaping (05 s5.3) to `guidance_vel` before `act`. F4 `Separation`: the 05 s5.4 proximity ring plus an AI-11 look-ahead (below); friendly ships only, enemies never; SC-39 (Bomber MOVE 5 km, 2 Dart ESCORT): in slot 88-96 % of the run, no DEATH, smallest gap 8.7 m (join-up).
- Separation look-ahead (AI-11; 05 s5.4 as amended by R0 B.14 A-84; the doc formula alone cannot meet the acceptance): the ring (60 m, 20 m/s) gives a head-on pair 0.3 s and an overtaker no sideways push; flight-model measurements (Dart / Lancer / Bomber step response to a 30 degree heading command: ~1 s lag, then 0.7-1.0 m of lateral offset per m/s of push per second) make the ring too late. For each friendly neighbour closing within `look_s` (4 s; a slow closer is judged at the horizon) whose predicted miss is under `look_miss_m` (80 m): push sideways (horizontal part of the miss vector, else `up x v_rel`, opposite for the two ships) at `deficit / (look_eff max(t - look_lag_s, look_min_s))` m/s, at most `look_max_mps`; only the most urgent neighbour counts (sums cancel in a clump); a ship catching up on a neighbour ahead also sheds `look_brake` x the closing speed x urgency.
- Separation refresh (AI-11 round 3, `Separation.term`, the one policy EscortPilot and `SwarmWorld` call): a think holds the cached term only right after a refresh that found no closing pair (a friendly in the query approaching at >= 1 m/s); otherwise it refreshes. Flags in `sep_age` (AGE_FRESH, AGE_CLOSING), FORMAT 4 unchanged. Measured on `SwarmWorld` (12 mixed ships, fair starts, query 180 m), 300 seeds: 4 collide (every-think baseline 4; holding only when the look-ahead term is zero also 4, but on other seeds incl. seed 6 of the CI 50; the unconditional every-second-think hold was 11); stress (same destinations) 19 of 300 (every think 21; look-ahead-zero rule 14); CI: 50 seeds zero collisions, stress 30 seeds better than without separation; without separation 30 of 50 seeds collide. SC-39 refresh share 0.74-0.81 of the FORMING thinks (wing 0.64).
- Perf (AI-11, `test_escort_perf.gd`; 05 s10 think row 25 us, act row 6 us; dev machine, 4 escorts + 12 friendly Darts within 300 m + 240 far Darts over many cells, best of 6 batches of 1000 per-call timings): query radius `query_radius_m` 180 m <= `Spatial.ring2_m` (187.9 m), the ring path; group count and slot assignment read the roster row, no spatial query. Held think ~8 us, refresh think ~38 us. The formation spawns in one tick (parallel flight). Quiet case (refresh share 0.50) mean 23.2-23.5 us, median 29, p95 39; threat-gate case (share 0.50) mean 28.2-28.3; closing-neighbour case (a friendly head-on 150 m ahead: refresh every think) mean 38-39, p95 39-41; act 7.1. A flown formation (SC-39, share ~0.78) costs about 30 us per think: the row is met by the steady case only; a brain that also probes and chooses targets budgets the refresh think against its own row. CI bound: row x `CI_FACTOR` 2 on the per-call mean (05 s10 rows are per-tick sums, so a mean is the comparison; 05 s11.1 keeps p95 assertions for the pinned runner; R0 A-62: no row moves before it is measured); the closing case x 2 more (transient).
- Open (needs sim, R0 B.14 A-85 -> TA-60): the ORDER wire payload (`CommandPayload.read_order`, 04 s2.5) carries no `escort_slot` / `escort_mode` / `focus`, so SL-2 orders cannot reach the queue by `Command` yet; `EscortPilot` reads them from `SimView.order_head`, tests inject through `OrderQueue.push` (`FormationKit.escort_order`).
- Open (needs content, R0 B.14 A-86 -> AI-19): `engage_radius_m` comes from `order_rules.json` `escort_engage_radius_m` (OrderRulesDef), not the `formation` block; `autopilots.json` `separation` block gains `push_mps`, `lookahead_s`, `lookahead_miss_m`, `lookahead_lag_s`, `lookahead_eff`, `lookahead_min_s`, `lookahead_max_mps`, `lookahead_brake`, `query_radius_m`, and a `formation` block with `FormationParams.FORM_KEYS` (fixture `test/sim/ai/ai11_params.json` carries the 05 values until then).

- Perf (AI-22, `test_intel_perf.gd`, S-SIM-1 `PerfTickWorld`, 1,198 live; gdUnit runs on the dev laptop, best of 7, which varied ~3x with machine load): threat update, worst of the 8 teams' own vision, 85-292 us (row 300, asserted unscaled on the pinned runner); refresh + update slice 560-1,814 us (0.7 ms x CI_FACTOR 2); stress "team 0 sees all 943 enemies" update 337-625 us (x2), slice 2.6-4.3 ms (report only). Standalone (no debugger): update 38-45 us, slice ~270 us, `visible_ids` ~135 us of it. Hard counters: a warm refresh = 1 `visible_ids` + 1 read per listed entity; one spread per (side, cell, range class), ring lengths exact.

## Test entry points

`godot/test/unit/sim_ai/test_command_sink.gd`, `test_ai_driver.gd`, `test_ai_driver_perf.gd` (fixtures `ai_test_kit.gd`),
`test_landing_pilot.gd`; scenarios `godot/test/sim/ai/test_sc_landing.gd` (SC-02..SC-08; `LandingScenario`, `LandingWorld`); `test_landing_band_slope.gd` (A-158 sloped-pad band); `test_target_chooser.gd`;
`test_overlays.gd`, `test_overlays_perf.gd` (AI-08); `godot/test/sim/ai/test_sc_overlays.gd` (SC-11, SC-12, SC-22, SC-23,
SC-25, determinism and S4; fixtures `overlay_kit.gd`, `ai08_autopilots.json`); AI-20 possession edge cases: `test_sc_possession.gd` (SC-13, 14, 15, 24, 26, 27) and `test_sc_possession_index.gd` mapping SC-13..SC-27 to their suites).
`test_formation.gd`, `test_escort_pilot.gd`, `test_escort_perf.gd` (AI-11; fixtures `godot/test/sim/ai/formation_kit.gd`, `swarm_world.gd`, `ai11_params.json`); `godot/test/sim/ai/test_sc39_escort_formation.gd` (SC-39), `test_swarm_separation.gd` (50-seed swarm).
`test_situation_capture.gd` (AI-21: `FakeSimView`, `SituationReplay`, the recorded situation files in the `situations` directory), `test_perception.gd`, `test_threat_map.gd`, `test_team_intel.gd`, `test_intel_perf.gd`, scenario `godot/test/sim/ai/test_sc43_fog_fairness.gd` (AI-22; contract in the perception sub-module MODULE.md).
`test_ground_follower.gd`, `test_ai16_contract.gd` (AI-16: `GroundFollower`, `GroundParams`, `AiGround`, AiState FORMAT 8; the Harvester brain is in the brains sub-module; kit `godot/test/sim/ai/ai16_kit.gd`, which loads the shipped defs); scenarios `godot/test/sim/ai/test_sc_ground_follow.gd` (SC-48, SC-51).
`test_ai_hit_log.gd`, `test_tower_params.gd` (AI-17: AiHitLog, AiState FORMAT 7, the class table's tower class, the envelope-literal grep check; the tower brain's tests are in the brains sub-module). `test_ai14_contract.gd` (AI-14 contract: AiState lock_tick round trip, `bind_intel`, separation-only FormationParams, the structure_building weight). The class brains' tests (also listed in the brains sub-module):
`godot/test/unit/sim_ai/commander/` and `godot/test/sim/ai/test_sc40_opening_vanguard.gd`, `test_sc41_all_books.gd`, `test_sc43_commander_fog.gd`, `test_sc47_commander_save_load.gd` (AI-23; contract in the commander sub-module MODULE.md; kit `ai23_kit.gd`).
`test_dart_brain.gd`, `test_dart_perf.gd` (AI-13; fixtures `godot/test/sim/ai/dart_kit.gd`, `ai13_autopilots.json`); scenarios `godot/test/sim/ai/test_sc_dart.gd` (SC-01, SC-28, SC-29), `test_sc_dart_terrain.gd` (SC-09, SC-10, SC-11 on cradle, the dive bound).
