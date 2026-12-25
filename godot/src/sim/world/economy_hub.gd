class_name EconomyHub extends RefCounted
## The economy-side systems of one `SimWorld` composed in one place (TA-19), so `SimWorld` and `CommandApplier` stay
## small: `Build` (placement, footprints), `Economy` (pools, power, payment), `Construction` (sites) and `Production`
## (queues), `Docking` (landing, pad queues, service; GD-15). Step 1 routes BUILD, CANCEL_BUILD, PRODUCE and CANCEL_PRODUCE here (re-checked by the validator first,
## S10); step 9's deaths release footprints, sites and queues (`on_death`); step 10 runs Economy, Construction,
## Production. `spawn_start_kit` lays out the C2-14 opening for one player. No Nodes, no signals, no RNG.

var build: Build
var economy: Economy
var construction: Construction
var production: Production
var repair: SelfRepair
var supply: SupplyNet                    ## GD-18: the Pylon graph, supplied flags and tower refill (02 s5.4)
var salvage: Salvage                     ## GD-19: wrecks, pods, tows and delivery (02 s13)
var docking: Docking                     ## GD-15: landing grade, pad queues, resupply service (03 s6.4, 02 s2.3)
var score: ScoreKeeper                   ## GD-27: score events and the match result counters (02 s17.1)
var harvest: Harvest                     ## GD-12: Ore Fields, mining and Refinery docks (02 s8.2)
var ice: IceExtract                      ## GD-14: Cold Traps, Extractor buffers, the pipe and Hauler transfer (02 s8.3)
var relay: RelayCapture                  ## GD-23: Relay Station capture and hold (02 s5.3)
var placer: EntityPlacer                 ## GD-64: `SimWorld.spawn_placed` (R0 A-196)
var start_refineries: StartRefineries = StartRefineries.new()   ## ART-29: the Refinery points the map baked (R0 A-79 (2))

var _store: EntityStore
var _players: PlayerTable
var _defs: WorldDefs
var _events: SimEvents
var _applier: CommandApplier
var _validator: CommandValidator
var _terrain: Terrain
var _tick: int = 0


func _init(store: EntityStore, players: PlayerTable, defs: WorldDefs, rules: MatchRules, terrain: Terrain,
		events: SimEvents, applier: CommandApplier, validator: CommandValidator) -> void:
	_store = store
	_players = players
	_defs = defs
	_events = events
	_applier = applier
	_validator = validator
	_terrain = terrain
	build = Build.new(defs, store, players, terrain, rules)
	economy = Economy.new(store, players, defs, rules.tick_hz, events, build)
	economy.sun_period_s = rules.sun_period_s
	economy.sun_phase_deg = rules.sun_phase_deg
	economy.cold_trap_sunlit_mult = rules.cold_trap_sunlit_mult if rules.cold_trap_sunlit_mult >= 0.0 \
			else (defs.economy.cold_trap_sunlit_mult if defs.economy != null else 1.0)
	construction = Construction.new(store, players, defs, events, economy, build)
	construction.applier = applier
	production = Production.new(store, players, defs, rules, events, economy, applier)
	repair = SelfRepair.new(store, defs, economy, rules.tick_hz)
	supply = SupplyNet.new(store, defs, rules.tick_hz)
	salvage = Salvage.new(store, defs, economy, events, terrain, rules.tick_hz, rules.caps.wrecks if rules.caps != null else 0)
	docking = Docking.new(store, players, defs, economy, events, applier, rules.tick_hz)
	docking.touchdown.tows = salvage                            # GD-37: a landing drops the tows (A-104)
	score = ScoreKeeper.new(store, players, defs, events, rules.tick_hz)
	harvest = Harvest.new(store, defs, rules, economy)
	ice = IceExtract.new(store, defs, economy, score)
	relay = RelayCapture.new(store, defs, score, events)
	placer = EntityPlacer.new(store, players, defs, terrain, events, applier, build, economy, docking)
	validator.build = build
	validator.production = production


## BUG-5 (S18): cuts the back-pointers this hub wired (validator -> Build / Production, AutoReplenish -> Production),
## so no RefCounted cycle outlives the world; `SimWorld` calls it from NOTIFICATION_PREDELETE.
func unlink() -> void:
	_validator.build = null
	_validator.production = null
	production.replenish.unlink()


## `SimWorld.load_map`: the baked map's Ore Fields (GD-12), Cold Traps (GD-14, NODE | COLD_TRAP on their build cells, GD-61; a
## restore reads the flags from S4), Start Refineries (ART-29) and Solar Plateaus (GD-23), from `map_dir`.
func load_map_dir(map_dir: String, restoring: bool) -> void:
	var _fields: int = harvest.fields.load_map_dir(map_dir)
	var _traps: int = ice.nodes.load_map_dir(map_dir)
	var _refs: int = start_refineries.load_map_dir(map_dir)
	if not restoring:
		ice.nodes.mark_cells(build.grid)
	economy.set_plateaus(SunPath.load_plateaus(map_dir))


## True for the command kinds step 1 routes here instead of `CommandApplier`.
static func handles(kind: Command.Kind) -> bool:
	return kind == Command.Kind.BUILD or kind == Command.Kind.CANCEL_BUILD or kind == Command.Kind.PRODUCE \
			or kind == Command.Kind.CANCEL_PRODUCE \
			or kind == Command.Kind.SET_RALLY or kind == Command.Kind.TOGGLE_AUTO_REPLENISH


## Step 1: applies `cmd` after the validator's re-check (a command made invalid by an earlier one has no effect).
func apply(cmd: Command) -> void:
	if _validator.check(cmd) != CommandResult.Code.ACCEPTED:
		return
	match cmd.kind:
		Command.Kind.BUILD:
			var id: int = build.place(cmd.player, CommandPayload.u16_at(cmd, 0), CommandPayload.u32_at(cmd, 2), CommandPayload.u8_at(cmd, 6))
			if id != EntityId.NULL_ID:
				construction.enrol(EntityId.slot(id))
		Command.Kind.CANCEL_BUILD:
			var s: int = EntityId.slot(cmd.target)
			if construction.is_site(s):
				var _ore: int = construction.cancel(s)
		Command.Kind.PRODUCE:
			var _ok: bool = production.enqueue(EntityId.slot(cmd.target), cmd.player, CommandPayload.u16_at(cmd, 0), CommandPayload.u8_at(cmd, 2))
		Command.Kind.CANCEL_PRODUCE:
			production.cancel(EntityId.slot(cmd.target), CommandPayload.u8_at(cmd, 0))
		Command.Kind.SET_RALLY:
			production.launch.set_rally(EntityId.slot(cmd.target), CommandPayload.v3_at(cmd.payload, 0))
		Command.Kind.TOGGLE_AUTO_REPLENISH:
			production.replenish.apply(cmd.player, cmd.payload)


## Start of every tick: the clock `Build` stamps sites with and the early share lock reads.
func begin_tick(t: int) -> void:
	_tick = t
	build.set_clock(t)


## Step 10 (the economy row): pools and power, construction, production, docking service.
func step(t: int, dt: float) -> void:
	economy.set_clock(t)
	economy.step()
	construction.step(t, dt)
	production.step(t, dt)
	docking.step(t, dt)
	relay.step(dt)
	harvest.step(t, dt)
	ice.step(dt)
	salvage.step(t)
	supply.step(t, economy.structure_epoch)
	repair.unsupplied = supply.unsupplied   # the repair pass reads the flags of this tick
	repair.step(t)
	score.end_tick(build.spent_ore)                  # GD-27: the events of steps 9-10, pilot time, Ore spent


## Step 9, before the deferred free of slot `s`: it leaves its wrecks (GD-19); a dying structure frees its footprint, its site and its queue.
func on_death(s: int) -> void:
	if (_store.flags[s] & EntityStore.F_ALIVE) == 0:
		return
	var _wrecks: int = salvage.on_death(s, _tick)   # GD-19: ships, ground units and finished structures leave wrecks
	if _store.kind[s] != EntityStore.K_STRUCTURE:
		return
	var finished: bool = (_store.flags[s] & EntityStore.F_BUILDING) == 0
	build.release_site(s)
	construction.forget(s)
	production.forget(s)
	economy.mark_dirty()
	if finished:
		# 04 s3.6: structure, def u16 (extra[0..1] LE), killer
		var e: SimEvent = _events.emit(SimEvent.Kind.STRUCTURE_LOST, _store.id_of(s), _store.attacker[s], _store.pos[s], 0.0, _store.team[s])
		e.extra = PackedByteArray([_store.def_id[s] & 0xFF, (_store.def_id[s] >> 8) & 0xFF])


## C2-14 (02 s8.1): `economy.start_kit` for `slot` around `centre` (a direction from the planet centre): the Core there,
## the Refinery at the map's baked Start Refinery point (`StartRefineries`) or else `start_refinery_dist_m` toward `toward` (Home Field A), the Shipyard `start_adjacent_dist_m` beside the
## Core, the Vehicle Bay beside the Refinery, the Harvester already mining Field A (BUG-4, R0 B.6; `_spawn_unit`); every piece on the terrain (BUG-3). All finished, all pre-built (they count
## against `max_per_player`). False when a structure cannot be created (entity store full or a def without footprint); occupancy is not checked, the kit is laid out on a clear site.
func spawn_start_kit(slot: int, centre: Vector3, toward: Vector3, tick: int) -> bool:
	var eco: EconomyDef = _defs.economy
	if eco == null or not _players.is_active(slot):
		return false
	var n: Vector3 = centre.normalized()
	var along: Vector3 = (toward - n * toward.dot(n)).normalized()
	var side: Vector3 = n.cross(along)
	var ref_dir: Vector3 = start_refineries.dir_for(slot, n)   # the baked start_refinery_s<n> is canonical (R0 A-79 (2)) ...
	if ref_dir == Vector3.ZERO:
		ref_dir = _step(n, along, eco.start_refinery_dist_m)   # ... else the C2-14 rule toward Home Field A
	var ok: bool = true
	for id: String in eco.start_kit:
		var def: int = _defs.content.entity_index.get(StringName(id), -1)
		match id:
			"core":
				ok = _stamp(slot, def, n) and ok
			"refinery":
				ok = _stamp(slot, def, ref_dir) and ok
			"shipyard":
				ok = _stamp(slot, def, _step(n, side, eco.start_adjacent_dist_m)) and ok
			"vehicle_bay":
				ok = _stamp(slot, def, _step(ref_dir, side, eco.start_adjacent_dist_m)) and ok
			_:
				if _defs.entity_kind(def) != EntityStore.K_STRUCTURE:
					ok = _spawn_unit(slot, def, along, ref_dir, toward, tick) and ok
	economy.mark_dirty()
	return ok


func write_state(buf: StreamPeerBuffer) -> void:
	build.write_state(buf)
	economy.write_state(buf)
	construction.write_state(buf)
	production.write_state(buf)
	docking.write_state(buf)
	score.write_state(buf)
	harvest.fields.write_state(buf)
	ice.nodes.write_state(buf)
	salvage.write_state(buf)                                  # GD-55: the held-DOCK latch (A-164)


func read_state(buf: StreamPeerBuffer) -> bool:
	return build.read_state(buf) and economy.read_state(buf) and construction.read_state(buf) \
			and production.read_state(buf) and docking.read_state(buf) \
			and score.read_state(buf) and harvest.fields.read_state(buf) and ice.nodes.read_state(buf) \
			and salvage.read_state(buf)


# The start kit's ground unit (sim/world W10). A Harvester (resolved `mine_rate` > 0) with an Ore Field at `toward` (Home
# Field A) is "already mining" it (R0 B.6, 02 s8.1): just inside the field's edge on the Refinery side (its bounding
# radius in, where a Harvester coming from the Refinery first stands in the field: the shortest first leg, 02 s8.2's
# "Refinery to Home Field A"), facing the Refinery, stopped, holding a MINING claim (Harvest H3). Otherwise (no field
# there: the flat datum, or another unit; or H3 would refuse the claim: no free miner slot, under 1 Ore) it stands
# `start_adjacent_dist_m` past the Refinery, empty (TA-19).
func _spawn_unit(slot: int, def: int, along: Vector3, ref_dir: Vector3, toward: Vector3, tick: int) -> bool:
	var rd: ResolvedDefs = _defs.resolved(slot)
	var g: GroundUnitDef = rd.ground_unit(def) if rd != null else null
	var fl: OreFields = harvest.fields
	var f: int = fl.field_at(toward.normalized()) if g != null and g.mine_rate > 0.0 else -1
	if f >= 0 and (fl.miners[f] >= fl.max_miners[f] or fl.amount[f] < 1.0):
		f = -1   # Harvest H3's claim guard (a free miner slot, at least 1 Ore): no claim, the TA-19 placement
	if f < 0:
		var d: Vector3 = _step(ref_dir, along, _defs.economy.start_adjacent_dist_m)
		return _applier.spawn(def, slot, _players.team[slot], _ground(d), Vector3.ZERO, along, tick) >= 0
	var c: Vector3 = harvest.fields.dirs[f]
	var to_ref: Vector3 = ref_dir - c * ref_dir.dot(c)
	to_ref = -along if to_ref.is_zero_approx() else to_ref   # a Refinery over the field centre: the side of the Core
	var at: Vector3 = _step(c, to_ref, maxf(harvest.fields.radius_m[f] - g.bounding_radius, 0.0))
	var face: Vector3 = ref_dir - at * ref_dir.dot(at)
	var s: int = _applier.spawn(def, slot, _players.team[slot], _ground(at), Vector3.ZERO, face if not face.is_zero_approx() else to_ref, tick)
	if s < 0:
		return false
	_store.link[s] = Harvest.pack(Harvest.State.MINING, f)
	fl.miners[f] += 1   # counted like H3's claim, so a second kit on this field before step 1 sees it (step 10 recounts from links)
	return true


# The ground point under unit direction `d` (BUG-3); GroundMotion lifts a unit by its radius.
func _ground(d: Vector3) -> Vector3:
	return d * (Sphere.PLANET_RADIUS + _terrain.height_at(d))


func _stamp(slot: int, def: int, dir: Vector3) -> bool:
	return build.stamp(slot, def, Sphere.cell_of(dir, Sphere.GRID_BUILD), 0, true) != EntityId.NULL_ID


# `dir` moved `metres` along the great circle that leaves it toward the unit tangent `tangent`.
func _step(dir: Vector3, tangent: Vector3, metres: float) -> Vector3:
	var a: float = metres / Sphere.PLANET_RADIUS
	var t: Vector3 = (tangent - dir * tangent.dot(dir)).normalized()
	return dir * cos(a) + t * sin(a)
