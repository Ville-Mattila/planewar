class_name SimWorld extends RefCounted
## The tick driver (03 s3.5, s4.1; R0 B.5 tick order). Content is injected at `_init` (no autoload in the sim);
## `load_map` builds every system for one match. `step()` runs, in order: 1 queued commands (+ disconnect releases),
## 2 human inputs into input slots (silent-pilot rule), 3 control check + AI hook, 3b pathing (TA-50), 4 assist
## substitution (`AssistStep`: `Assist.link_bridge`, AI-08; auto-dock AI-10; then `Docking.track`), 5 kinematics (ships: DOCKED skipped,
## A-41, terrain contacts to Collision; ground: GroundMotion, TA-38, then BarrelSlew, GD-50), 6 projectiles, 7 spatial rebuild, 8 collision,
## 9 weapon fire, damage from the contacts and fuses (Combat), landings (`Docking.land`, GD-15), deferred deaths (+ footprints,
## sites, queues), 10 Economy, Construction, Production, docking service and the match timers, 11 vision, 12 the
## caller drains events. Helpers: `sim/world/`; control transitions: `sim/control/` (05 s2, AI-02).

const _MAPS_ROOT: String = "res://content/maps/"
static var _features_dir_override: String = ""   ## test seam: the dir the Relay Stations are read from instead of the map's (GD-51)
const _BUDGET_RUNGS_MAX: int = 8   ## rung 7 (native twins) is code, not a profile entry; 8 is A-55

var rng: Rng = Rng.new(0)              ## S7: the only RNG of the match; no forks exist yet
var spatial: Spatial = null            ## read-only outside the sim lane: step 7's hash (tests, Combat, Vision)
var collision: Collision = null        ## read-only outside the sim lane: step 8's Contact records
var vision: Vision = null              ## read-only outside the sim lane: step 11 (TA-37); net reads interest_*()

var _defs: WorldDefs
var _rules: MatchRules = null
var _store: EntityStore = null
var _proj: ProjectileStore = null
var _terrain: Terrain = Terrain.new()
var _orders: OrderQueue = null
var _players: PlayerTable = null
var _inputs: InputSlots = null
var _events: SimEvents = SimEvents.new()
var _state: MatchState = MatchState.new()
var _validator: CommandValidator = null
var _applier: CommandApplier = null
var _control: ControlMachine = null
var _intake: CommandIntake = null
var _judge: MatchJudge = null         ## GD-20: elimination, defeat, surrender, hard end (sim/match/)
var _econ: EconomyHub = null            ## Build, Economy, Construction, Production (TA-19)
var _motion: ProjectileMotion = null
var _combat: Combat = null
var _ships: ShipMotion = null
var _ground: GroundMotion = null
var _turrets: TurretSlew = null
var _barrel: BarrelSlew = null         ## step 5: ground barrels (GD-50); step 9 fires along them
var _profiler: TickProfiler = TickProfiler.new()
var _view: LocalSimView = null
var _sink: SimSink = null
var _hook: SimAiHook = null
var _pathing: Pathing = null           ## step 3b; sim_ai reaches it only through CommandSinkBase.pathing() (A-55)
var _restoring: bool = false           ## deserialize: the region graphs come from the bytes, load_map skips prepare
var _match_seed: int = 0
var _bridge: Array[BridgeParams] = []  ## step 4: LINK_BRIDGE parameters by local ship index (null: no autopilot def)
var _assist_probe: ProbeResult = ProbeResult.new()
var _assist_dock: AutoDock = null    ## step 4: Assist.auto_dock per player slot (GD-55; S4, FORMAT 19)
var _assist_in: PilotInput = PilotInput.new()
var _map_id: StringName = &""
var _dt: float = 0.0


func _init(content: ContentSet) -> void:
	_defs = WorldDefs.new(content)


# S18 (BUG-5): the subsystems point back at each other and a RefCounted cycle is never freed, so the world cuts them.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _econ != null:
		_validator.judge = null
		_econ.unlink()


## Builds every system for one match: `map` null or with an empty id keeps the flat datum (tests); otherwise
## `res://content/maps/<id>` is loaded and SHA-verified (S9). Failure leaves the world unusable.
func load_map(map: MapDef, _seed: int, rules: MatchRules) -> Result:
	if _defs.rules == null or _defs.common == null:
		return Result.failure(ERR_UNCONFIGURED, "SimWorld: content has no rules / flight_common")
	_wire(rules)
	_map_id = map.id if map != null else &""
	if _map_id != &"":
		var err: Error = _terrain.load_map(_MAPS_ROOT + String(_map_id))
		if err != OK:
			return Result.failure(err, "SimWorld: map %s failed to load" % _map_id)
		err = MapPathing.prepare(_pathing, _defs.content.ground_units, _MAPS_ROOT + String(_map_id), _restoring)   # A-55
		if err != OK:
			return Result.failure(err, "SimWorld: path grid of %s failed to load" % _map_id)
		_econ.load_map_dir(_MAPS_ROOT + String(_map_id), _restoring)   # Ore Fields, Cold Traps, Start Refineries, Solar Plateaus
		var _relays: int = 0 if _restoring else MapRelays.spawn(_features_dir(), _defs, _terrain, _store, _applier, _state.tick)   # GD-51: its Relay Stations
	collision.configure(_defs.projectile_radius, _defs.pad_radius_by_def, _defs.common, rules.tick_hz)
	collision.height = _defs.height_by_def   # GD-42: the structure body puck (R0 B.21 A-110)
	collision.launch_pad = _defs.launch_pad_by_def
	collision.open_pad = _defs.open_pad_by_def   # GD-23: an open pad (capture_s > 0) ...
	collision.capturer = _defs.capturer_by_def   # ... takes a capturer of any team (R0 B.30 A-146)
	_match_seed = _seed
	rng = Rng.new(_seed)
	return Result.success()


func _features_dir() -> String:
	return _features_dir_override if _features_dir_override != "" else _MAPS_ROOT + String(_map_id)


func add_player(slot: int, team: int, doctrine: StringName, kind: int) -> void:
	if slot < 0 or slot >= PlayerTable.SLOTS or team < 0 or team >= PlayerTable.TEAMS or _players == null:
		return
	if _defs.economy != null and _players.active[slot] == 0:   # C2-14: per player, summed into the team pool; a mission's own (A-200) or the def's
		_players.team_ore[team] += _rules.start_ore if _rules.start_ore >= 0 else _defs.economy.start_ore
		_players.team_ice[team] += _rules.start_ice if _rules.start_ice >= 0 else _defs.economy.start_ice
	_players.active[slot] = 1
	_players.team[slot] = team
	_players.kind[slot] = kind
	_players.doctrine[slot] = String(doctrine)
	_players.connected[slot] = 0 if kind == PlayerTable.KIND_OPEN else 1
	_players.disconnect_tick[slot] = -1
	var _ok: bool = _defs.resolve(slot, doctrine)
	vision.bind(slot, _defs.resolved(slot))


## Disconnect: the player is flagged now; its possession ends in step 1 of the next tick (05 C12).
func remove_player(slot: int) -> void:
	if _players != null and _players.is_active(slot) and _players.connected[slot] != 0:
		_players.connected[slot] = 0
		_players.disconnect_tick[slot] = _state.tick


## Admin action (05 C18): `slot`'s possession ends with RELEASED(reason=ADMIN) in step 1 of the next tick.
func admin_release(slot: int) -> void:
	if _control != null:
		_control.admin_release(slot)


## C2-14: lays out `economy.start_kit` for `slot` around `centre` (Core), the Refinery toward `toward`; see `EconomyHub`.
## Call after `add_player`, before the first `step()`; false when a structure does not fit.
func spawn_start_kit(slot: int, centre: Vector3, toward: Vector3) -> bool:
	return _econ.spawn_start_kit(slot, centre, toward, _state.tick) if _econ != null else false


## A-196 (GD-64): the mission host's one placement call, free of cost and caps; the EntityId or NULL_ID (`EntityPlacer.place`).
## Call after `add_player` and between steps, never inside one, and `step` before `serialize` (its SPAWN is not yet drained).
func spawn_placed(slot: int, def_id: int, at: Vector3, facing: Vector3, alt_m: float, dock_at: int) -> int:
	return _econ.placer.place(slot, def_id, at, facing, alt_m, dock_at, _state.tick) if _econ != null else EntityId.NULL_ID


func set_ai_hook(hook: SimAiHook) -> void:
	_hook = hook


## Validates and queues `cmd` for step 1 of the next `step()` (S1, S10); PILOT_INPUT is stored at once.
func apply_command(cmd: Command) -> CommandResult:
	if _intake == null:
		var r: CommandResult = CommandResult.new()
		r.code = CommandResult.Code.REJECTED_PHASE
		return r
	return _intake.submit(cmd)


## One tick in the R0 B.5 order; profile rows per 03 s4.4 when `MatchRules.profile_enabled`.
func step() -> void:
	if _intake == null:
		return
	var t: int = _state.tick + 1
	_state.tick = t
	_events.tick = t
	_econ.begin_tick(t)
	_profiler.begin()
	_intake.apply_all(t)                                     # 1
	_control.step_releases()                                 # 1: C12 disconnect, C18 admin
	_control.step_inputs(t)                                  # 2: C13 / C14
	_profiler.lap(TickProfiler.ROW_COMMANDS)
	_control.control_check()                                 # 3: C11, C18, C17, then the hook
	if _hook != null:
		_events.forward(_hook)                               # 3: A-71, then the think slice
		_hook.on_tick(t, _view, _sink)
	_profiler.lap(TickProfiler.ROW_AI)
	_pathing.expansions_per_tick = path_expansions_per_tick()   # 3b: cut rung 8 reaches the budget (TA-49)
	var _units: int = _pathing.advance()
	_profiler.lap(TickProfiler.ROW_PATHING)
	_assist_substitution()                                   # 4
	_profiler.lap(TickProfiler.ROW_AI)
	_ships.step(t, _dt)                                      # 5 (DOCKED skipped, A-41)
	_econ.salvage.follow.step(_dt)                           # 5: towed wrecks follow their anchors (GD-37)
	_ground.step(t, _dt)                                     # 5: GroundMotion (TA-38)
	_turrets.step(_dt)                                       # 5: tower slew (GD-09, A-118)
	_barrel.step(_dt)                                        # 5: ground barrel elevation (GD-50)
	_profiler.lap(TickProfiler.ROW_KINEMATICS)
	_motion.step(t, _dt)                                     # 6
	_profiler.lap(TickProfiler.ROW_PROJECTILES)
	spatial.rebuild()                                        # 7
	_profiler.lap(TickProfiler.ROW_SPATIAL)
	collision.step(t)                                        # 8 + 8b
	_profiler.lap(TickProfiler.ROW_COLLISION)
	_step_combat(t)                                          # 9
	_profiler.lap(TickProfiler.ROW_COMBAT)
	_step_match(t)                                           # 10
	_profiler.lap(TickProfiler.ROW_ECONOMY)
	vision.step(t, _rules.sim_budget_profile)                # 11: staggered per team (TA-37)
	_profiler.lap(TickProfiler.ROW_VISION)
	_profiler.finish()                                       # 12: the caller drains events


func tick() -> int:
	return _state.tick


func view() -> SimView:
	return _view


func drain_events() -> Array[SimEvent]:
	return _events.drain(_hook != null)


## The whole match state (S4) as `SimSerialize` lays it out; events are not included (the caller drains them every tick).
func serialize() -> PackedByteArray:
	return SimSerialize.write(self)


## A world equal to the one `serialize` saw (S4), with `hook` attached and handed its bytes; null when `bytes`
## are refused (`SimSerialize.check`), malformed, or the map fails to load.
static func deserialize(bytes: PackedByteArray, content: ContentSet, hook: SimAiHook) -> SimWorld:
	return SimSerialize.read(bytes, content, hook)


## The 14 rows of 03 s4.4 for the last tick, in ms (zeros unless `MatchRules.profile_enabled`); a copy.
func profile() -> PackedFloat32Array:
	return _profiler.rows.duplicate()


## Activates cut rungs 1..level of 03 s4.3 by rewriting `MatchRules.sim_budget_profile`; consumers read the list:
## rung 1 the AI hook (think cadence), rung 2 Vision (`cut_ladder.rung_2_vision_hz`, read every step); rung 3 caps live
## projectiles at `cut_ladder` `rung_3_projectile_cap` here; rung 8 is read through `path_expansions_per_tick()`; rungs 4, 5 and 6 wait for their systems.
func set_budget_profile(level: int) -> void:
	var n: int = clampi(level, 0, _BUDGET_RUNGS_MAX)
	var rungs: PackedInt32Array = PackedInt32Array()
	for k: int in n:
		var _a: bool = rungs.push_back(k + 1)
	_rules.sim_budget_profile = rungs
	var live_cap: int = _rules.caps.projectiles if _rules.caps.projectiles > 0 else ProjectileStore.SLOT_COUNT
	_proj.live_cap = mini(live_cap, _defs.rules.rung_3_projectile_cap) if n >= 3 else live_cap


## Path budget of this tick: `rules.path_expansions_per_tick`, `cut_ladder.rung_8_path_expansions_per_tick` at rung 8.
## `Pathing.expansions_per_tick` is assigned this value by the step 3b wiring (TA-50).
func path_expansions_per_tick() -> int:
	if _rules.sim_budget_profile.has(8):
		return _defs.rules.rung_8_path_expansions_per_tick
	return _defs.rules.path_expansions_per_tick


## Vision's per-team interest lists (03 s3.6; layout in sim/vision/MODULE.md): team t, interest cell c
## (Sphere.cell_of(p, GRID_INTEREST)) -> interest_ids()[interest_start()[t * 384 + c] + k], k < interest_count()[...].
## Read-only and valid until the next step() (S3); shared, not copied, so do not keep them across ticks.
func interest_start() -> PackedInt32Array:
	return vision.grid.cell_start


func interest_count() -> PackedInt32Array:
	return vision.grid.cell_count


func interest_ids() -> PackedInt32Array:
	return vision.grid.ids


## Build, Economy, Construction and Production of this world (TA-19): tests and the Commander bot's economy reads.
func economy() -> EconomyHub:
	return _econ


## The match result of 02 s17.1 as of now (final once MATCH_END fired): per-player rows and the structure value per team.
func match_result() -> MatchResult:
	var r: MatchResult = _econ.score.result(_state.winner_team, _state.ended_tick if _state.ended() else _state.tick)
	r.structure_value = _judge.values_by_team()   # the 02 s12.1 value, not ScoreKeeper's cost sum
	return r


func terrain() -> Terrain:
	return _terrain


func store() -> EntityStore:
	return _store


## The shield domes (GD-10): charge and collapse reads for tests and the view; mutated only by `step()`.
func shields() -> ShieldDomes:
	return _combat.shields


## The match judge (GD-20): structure value, winner and end reason reads for tests and the view; mutated only by `step()` and commands.
func judge() -> MatchJudge:
	return _judge


func projectiles() -> ProjectileStore:
	return _proj


func _wire(rules: MatchRules) -> void:
	_rules = rules
	if rules.tick_hz <= 0:
		rules.tick_hz = _defs.rules.tick_hz
	if rules.caps == null:
		rules.caps = CapsDef.new()
	_dt = 1.0 / float(rules.tick_hz)
	_store = EntityStore.new()
	_proj = ProjectileStore.new(rules.caps.projectiles if rules.caps.projectiles > 0 else ProjectileStore.SLOT_COUNT)
	_terrain = Terrain.new()
	spatial = Spatial.new(_store, _proj)
	collision = Collision.new(_store, _proj, spatial, _terrain)
	collision.friendly_fire = rules.friendly_fire
	_orders = OrderQueue.new(_store)
	_players = PlayerTable.new()
	_inputs = InputSlots.new()
	_events = SimEvents.new()
	_state = MatchState.new()
	_control = ControlMachine.new(_store, _orders, _players, _inputs, _events, _defs.rules.ceiling_hard_m, rules.tick_hz)
	_control.configure(_defs.rules)
	collision.shooter_grace_ticks = _defs.rules.shooter_grace_ticks
	_validator = CommandValidator.new(_store, _players, _defs, rules, _control)
	var c: ContentSet = _defs.content
	if c.order_rules != null:
		_validator.order_rules = OrderRules.from_def(c.order_rules)
		_validator.order_rules.bind(c.ships, c.ground_units, c.structures)
		_orders.limit = _validator.order_rules.queue_max
		_control.orders.rules = _validator.order_rules
	_applier = CommandApplier.new(_store, _orders, _players, _inputs, _events, _defs, _validator, _control)
	_intake = CommandIntake.new(_validator, _applier, _state)
	_motion = ProjectileMotion.new(_store, _proj, _defs)
	_combat = Combat.new(_store, _proj, collision, spatial, _defs, rules, _events, _applier, _inputs)
	_combat.fire.terrain = _terrain
	_motion.terrain = _terrain
	_ships = ShipMotion.new(_store, _inputs, _defs, collision, _terrain)
	_profiler.enabled = rules.profile_enabled
	_econ = EconomyHub.new(_store, _players, _defs, rules, _terrain, _events, _applier, _validator)
	_combat.shields.bind(_econ.economy, _econ.supply)
	_intake.economy = _econ
	_econ.salvage.orders = _orders           # GD-19: the head HAUL / TOW order of a ship hooks wrecks in step 10
	_econ.salvage.players = _players         # GD-40: the possessed ship's DOCK edge hooks a wreck in step 10
	_econ.salvage.inputs = _inputs
	_econ.docking.orders = _control.orders   # BUG-7 (R0 B.34 A-167): Docking completes a RETURN head at SERVICED / LAUNCHED
	_pathing = Pathing.from_rules(_defs.rules)
	_pathing.set_terrain(_terrain)
	_econ.salvage.paths.pathing = _pathing   # GD-39: a resting wreck blocks its path cell (255)
	_ground = GroundMotion.new(_store, _inputs, _defs, _terrain, _pathing)
	_turrets = TurretSlew.new(_store, _inputs, _defs)
	_barrel = BarrelSlew.new(_store, _inputs, _defs)
	_combat.fire.barrel = _barrel
	_view = LocalSimView.new(_store, _proj, spatial, _terrain, _players, _defs, _orders, rules, _state, _pathing)
	_view.production = _econ.production
	_view.shields = _combat.shields
	_view.docking = _econ.docking
	_view.build = _econ.build
	_view.construction = _econ.construction
	_view.barrel = _barrel
	_judge = MatchJudge.new(_store, _players, _defs, rules, _events, _applier, _control, _econ.score, _state)
	_combat.bind_judge(_judge)
	_intake.judge = _judge
	_validator.judge = _judge
	_view.score = _econ.score
	_view.fields = _econ.harvest.fields
	_sink = SimSink.new(_intake, _store, _inputs, _pathing)
	_sink.orders = _control.orders   # AI-15: the brains complete / fail a head order (C4 / C5)
	_sink.events = _events          # AI-29: the Adjutant's feed alerts
	vision = Vision.new(_store, _defs, rules.tick_hz)
	_view.vision = vision
	_bridge = BridgeParams.table(c, _defs.rules, rules.tick_hz)
	_assist_dock = AutoDock.new(_store, _defs, _terrain, _econ.salvage, _econ.docking)


# Step 4 (R0 B.5): assist substitution (`AssistStep`, sim/steer): LINK_BRIDGE (05 C10, C13; AI-08) through
# `Assist.link_bridge`, and the possessed ship's DOCK-held landing law (`Assist.auto_dock` through `AutoDock`, GD-55).
func _assist_substitution() -> void:
	_econ.salvage.claim_docks()                               # GD-40 W12: the DOCK claims are decided once, here, before auto_dock
	AssistStep.run(_store, _players, _inputs, _terrain, _bridge, _assist_probe, _assist_in)
	_assist_dock.run(_players, _inputs, _bridge)              # GD-55: the DOCK-held landing law, for the players AssistStep skipped
	_econ.docking.track(_inputs)                              # GD-15: the manual-landing record, DOCK held


# Step 9: Combat fires weapons (GD-36), applies the step-8 contacts (GD-08: damage, blasts, ramming) and the fuses,
# then the deferred deaths of this tick drop their fire state and are freed (03 s4.1 rule 6). Combat draws on the
# world's `rng`, passed per step (S7).
func _step_combat(t: int) -> void:
	_combat.fire.tower_power = _econ.economy.tower_rates()   # 02 s8.4: from the step-10 power cache
	var _absorbed: int = _combat.shields.absorb(t)           # 02 s4.3 rule 6, before the contacts (GD-10)
	_combat.step(t, rng)
	_judge.step_selfdestruct(t)                              # GD-20: due self-destructs join this tick's deaths (cause SELF_DESTRUCT)
	_econ.docking.land(t, collision)                         # GD-15: PAD contacts -> LANDING / DOCKED, crash deaths join below
	_econ.score.on_dying(_applier.dying, t)                  # GD-27: kills, assists, landing points while the dead are still in the store
	for s: int in _applier.dying:
		_combat.forget(s)
		_econ.on_death(s)
	_applier.resolve_deaths(t)


# Step 10 match timers (02 s12.1), after the economy: `MatchJudge.step` fires CORE_EXPOSURE once at core_exposure_s, eliminates
# a player whose last Core fell, defeats a team (05 C16 `release_team`), counts surrender votes and ends the match at
# hard_end_s by structure value (every possession released, MATCH_END; GD-20, sim/match/).
func _step_match(t: int) -> void:
	if _state.ended():
		return
	_econ.step(t, _dt)
	_combat.fire.unsupplied = _econ.supply.unsupplied   # GD-18: step 9 of the next tick reads this tick's flags
	_combat.shields.step(t)                             # GD-10: collapse ends, Core shield expiry, Projector recharge
	_judge.step(t)
