class_name EntityPlacer extends RefCounted
## `SimWorld.spawn_placed` (GD-64, R0 B.41 A-196): one entity a mission host places, outside the tick. A structure or tower
## is stamped finished on its build cell as a start-kit piece is (footprint, power, pads) and carries its doctrine's rounds; a
## ground unit stands on the terrain, stopped; a ship flies at `alt_m` above the terrain at its cruise speed, or stands DOCKED
## tail-down on a free pad. Costs nothing, is never refused by a cap, emits SPAWN (stamped with the current `tick()`, so with
## the step before the one it first takes part in). No state of its own, no RNG; allocates only in `Build.stamp`.

var _store: EntityStore
var _players: PlayerTable
var _defs: WorldDefs
var _terrain: Terrain
var _events: SimEvents
var _applier: CommandApplier
var _build: Build
var _economy: Economy
var _docking: Docking


func _init(store: EntityStore, players: PlayerTable, defs: WorldDefs, terrain: Terrain, events: SimEvents,
		applier: CommandApplier, build: Build, economy: Economy, docking: Docking) -> void:
	_store = store
	_players = players
	_defs = defs
	_terrain = terrain
	_events = events
	_applier = applier
	_build = build
	_economy = economy
	_docking = docking


## The new EntityId, or NULL_ID with nothing changed: an unknown def, an inactive slot, a zero `at` (unless docked), a full
## store, an occupied footprint cell, a ship with neither `alt_m` > 0 nor a pad, a pad that is not free, a pad for a non-ship.
func place(slot: int, def_id: int, at: Vector3, facing: Vector3, alt_m: float, dock_at: int, tick: int) -> int:
	var kind: int = _defs.entity_kind(def_id)
	if kind < 0 or not _players.is_active(slot) or (dock_at != EntityId.NULL_ID and kind != EntityStore.K_SHIP):
		return EntityId.NULL_ID
	if dock_at != EntityId.NULL_ID:
		return _docked(slot, def_id, dock_at, tick)
	if at.is_zero_approx():
		return EntityId.NULL_ID
	var n: Vector3 = at.normalized()
	var fwd: Vector3 = facing - n * facing.dot(n)
	fwd = Sphere.tangent_frame(n).y if fwd.is_zero_approx() else fwd.normalized()
	if kind == EntityStore.K_STRUCTURE:
		return _structure(slot, def_id, n, fwd)
	var p: Vector3 = _terrain.surface_point(n)
	var v: Vector3 = Vector3.ZERO
	if kind == EntityStore.K_SHIP:
		if alt_m <= 0.0:
			return EntityId.NULL_ID
		p += n * alt_m
		v = fwd * _defs.ship(slot, def_id).v_cruise
	return _id(_applier.spawn(def_id, slot, _players.team[slot], p, v, fwd, tick))


## True when ship slots may dock on structure `pad` for `team` now: a live finished structure of the team with a service pad
## (nobody docked on it, nobody waiting for it, as `Touchdown` judges a landing) or a launch pad with nobody on it.
func pad_free(pad: int, team: int) -> bool:
	if not _store.alive(pad):
		return false
	var p: int = EntityId.slot(pad)
	if _store.kind[p] != EntityStore.K_STRUCTURE or _store.team[p] != team or (_store.flags[p] & EntityStore.F_BUILDING) != 0:
		return false
	var serves: bool = PadQueries.serves(_store, _defs, p)
	if not serves and _defs.launch_pad_by_def[_store.def_id[p]] == 0:
		return false
	for s: int in _store.ships:
		if (_store.flags[s] & EntityStore.F_DOCKED) != 0 and _store.link[s] == pad:
			return false
	return not serves or _docking.queue.head(pad) == EntityId.NULL_ID


func _structure(slot: int, def_id: int, n: Vector3, fwd: Vector3) -> int:
	var cell: int = Sphere.cell_of(n, Sphere.GRID_BUILD)
	for c: int in _build.footprint_cells(def_id, cell, 0):
		if (_build.grid.flags_of(c) & BuildGrid.OCCUPIED) != 0:
			return EntityId.NULL_ID
	var id: int = _build.stamp(slot, def_id, cell, 0, true)
	if id == EntityId.NULL_ID:
		return id
	var s: int = EntityId.slot(id)
	var up: Vector3 = _store.up[s]                            # the footprint centre's radial, not quite `n`
	_store.fwd[s] = (fwd - up * fwd.dot(up)).normalized()
	_applier.load_out(s, slot, def_id)
	_economy.mark_dirty()
	var _e: SimEvent = _events.emit(SimEvent.Kind.SPAWN, id, def_id, _store.pos[s], 0.0, _store.team[s])
	return id


# Tail-down on the pad as `Touchdown` leaves a landed ship; on a launch pad as `LaunchBay.dock` does (DOCKED, not LANDED),
# but not enrolled there: a placed ship waits for its pilot's or autopilot's thrust (Docking D13).
func _docked(slot: int, def_id: int, pad: int, tick: int) -> int:
	if not pad_free(pad, _players.team[slot]):
		return EntityId.NULL_ID
	var p: int = EntityId.slot(pad)
	var n: Vector3 = _store.up[p]
	var s: int = _applier.spawn(def_id, slot, _players.team[slot], _store.pos[p] + n * _defs.radius_of(def_id), Vector3.ZERO, n, tick)
	if s < 0:
		return EntityId.NULL_ID
	_store.fwd[s] = n
	_store.up[s] = _store.fwd[p]
	_store.flags[s] |= EntityStore.F_DOCKED
	if PadQueries.serves(_store, _defs, p):
		_store.flags[s] |= EntityStore.F_LANDED
	_store.link[s] = pad
	return _store.id_of(s)


func _id(s: int) -> int:
	return _store.id_of(s) if s >= 0 else EntityId.NULL_ID
