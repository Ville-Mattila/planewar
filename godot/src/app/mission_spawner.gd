class_name MissionSpawner extends RefCounted
## The match host's half of a mission's `entities` (02 s16.3, R0 B.41 A-196; GD-64): places them through `SimWorld.spawn_placed`,
## decides when timed entries and respawns are due, tells the script director where the tags are, and owns that state for the
## save. `MissionRuntime` never sees it. The order is what makes a save on any tick exact:
##   new match: `MatchWorldBuilder.build_world(setup, content, debug, mission)` (kits), `place_start`, driver, `register_kit_units`,
##     `start_tags`, `MissionRuntime.set_features(features())`
##   each tick: `place_due`, `world.step()`, drain, `MissionRuntime.on_tick`, `after_tick`; save only here
##   load: `AiDriver.set_bot_script`, `SimWorld.deserialize`, `MissionRuntime.deserialize`, `restore`, `resume_tags`, `set_features`
## Nothing may be placed between a drain and a save: that SPAWN would be in neither the world's bytes nor the hook's.

const _IDS: String = "ids"
const _DUE: String = "due"
const _DIED: String = "died"

var last_error: String = ""

var _mission: MissionDef
var _places: MissionPlaces
var _content: ContentSet
var _director: ScriptedDirector = null
var _height_at: Callable = Callable()
var _ids: PackedInt32Array = PackedInt32Array()    ## per entry: the entity placed last, 0 = none yet
var _due: PackedByteArray = PackedByteArray()      ## per entry: 1 = place it before the next step
var _died: PackedInt32Array = PackedInt32Array()   ## per entry with `respawn_s`: the tick its unit was found dead, -1 = alive or none
var _told: Dictionary = {}                         ## entries whose failed placement was logged (not state)


## A mission with `errors` never runs: `last_error` is set, `place_start` and `restore` return false and nothing is placed.
func _init(mission: MissionDef, map_features: Dictionary, content: ContentSet, terrain: Terrain) -> void:
	_mission = mission if mission.is_valid() else MissionDef.new()
	last_error = "" if mission.is_valid() else mission.errors[0]
	_content = content
	_height_at = terrain.height_at
	_places = MissionPlaces.new(_mission, map_features, content.economy.start_adjacent_dist_m)
	var n: int = _mission.entities.size()
	var _r: int = _ids.resize(n) | _due.resize(n) | _died.resize(n)
	_ids.fill(EntityId.NULL_ID)
	_due.fill(0)
	_died.fill(-1)


## Copies the rule fields a mission sets into `rules` (campaign C6, R0 A-200): the sun, the match timers (0 or absent = none) and
## the start stock. Before `SimWorld.load_map` and `add_player`.
static func copy_rules(mission: MissionDef, rules: MatchRules) -> void:
	rules.sun_period_s = mission.sun_period_s
	rules.sun_phase_deg = mission.sun_phase_deg
	rules.cold_trap_sunlit_mult = mission.cold_trap_sunlit_mult
	rules.core_exposure_s = mission.core_exposure_s if mission.core_exposure_s > 0.0 else -1.0
	rules.hard_end_s = mission.hard_end_s if mission.hard_end_s > 0.0 else -1.0
	rules.start_ore = mission.start_ore
	rules.start_ice = mission.start_ice
	rules.adjutant_allowed = _adjutant_of(mission)


## `rules.adjutant` ("off" | "economy" | "full" / "allowed"). Absent: full where the mission offers the economy assist
## (`MissionRuntime` turns it on with the assist profile, which only `full` accepts), else off.
static func _adjutant_of(mission: MissionDef) -> StringName:
	match str(mission.rules.get("adjutant", "")):
		"off":
			return &"off"
		"economy":
			return &"economy"
		"full", "allowed":
			return &"full"
	return &"full" if mission.assist_options.has("economy") else &"off"


## Places every untimed entry in file order, before step 1. False (reason in `last_error`): the mission does not load.
func place_start(w: SimWorld) -> bool:
	if last_error != "":
		return false
	if not _places.errors.is_empty():
		last_error = _places.errors[0]
		return false
	for i: int in _ids.size():
		var e: Dictionary = _mission.entities[i]
		if e.has("def") and not MissionEntities.is_timed(e) and not _place(w, i, e):
			last_error = "entities[%d] (%s) cannot be placed" % [i, str(e["def"])]
			return false
	_test_due(w, [])
	return true


## A new match: `d` learns every tag, with the entity id where one stands and 0 for a place or a unit still to come.
func start_tags(d: ScriptedDirector) -> void:
	_director = d
	for i: int in _ids.size():
		_tell(i)


## After a load: later placements report to `d`, whose own bytes already hold the tags.
func resume_tags(d: ScriptedDirector) -> void:
	_director = d


## What `MissionRuntime.set_features` takes: the map's features and the mission's tags as world positions.
func features() -> Dictionary:
	return _places.positions(_height_at)


## Immediately before `world.step()`: the entries found due after the last one. One that does not fit is tried again every tick.
func place_due(w: SimWorld) -> void:
	for i: int in _due.size():
		if _due[i] == 0:
			continue
		var e: Dictionary = _mission.entities[i]
		if _place(w, i, e):
			_due[i] = 0
			_died[i] = -1
			_tell(i)
		elif not _told.has(i):
			_told[i] = true
			Log.warn(&"app", "mission %s: entities[%d] (%s) does not fit yet, retried every tick" % [_mission.id, i, str(e["def"])])


## Last in the tick, after `MissionRuntime.on_tick`: which entries the next tick places.
func after_tick(w: SimWorld, objectives: Array[ObjectiveState]) -> void:
	_test_due(w, objectives)


## Id of the entity entry `i` placed last, 0 when none.
func entity_id(i: int) -> int:
	return _ids[i]


## The state a save keeps, as JSON-safe lists with one value per `entities` entry.
func save_state() -> Dictionary:
	return {_IDS: Array(_ids), _DUE: Array(_due), _DIED: Array(_died)}


## Takes back `save_state` (numbers may have become floats in a JSON header); false and no change when it is not one of this mission.
func restore(state: Dictionary) -> bool:
	if last_error != "":
		return false
	var ids: PackedInt32Array = _ints(state.get(_IDS), 0)
	var due: PackedInt32Array = _ints(state.get(_DUE), 0)
	var died: PackedInt32Array = _ints(state.get(_DIED), -1)
	var n: int = _ids.size()
	if ids.size() != n or due.size() != n or died.size() != n:
		return false
	for i: int in n:
		var e: Dictionary = _mission.entities[i]
		if due[i] > 1 or (not e.has("def") and (ids[i] != EntityId.NULL_ID or due[i] != 0)):
			return false
	for i: int in n:
		_ids[i] = ids[i]
		_due[i] = due[i]
		_died[i] = died[i]
	return true


func _place(w: SimWorld, i: int, e: Dictionary) -> bool:
	var slot: int = roundi(Def.num(e["slot"]))
	var def: int = _content.entity_index.get(StringName(str(e["def"])), -1)
	var dock: int = EntityId.NULL_ID
	var p: Dictionary = e["place"]
	if p.has("dock"):
		dock = _pad(w, slot, str(p["dock"]))
		if dock == EntityId.NULL_ID:
			return false
	var id: int = w.spawn_placed(slot, def, _places.dir(i), _places.facing(i), _places.alt_m(i), dock)
	if id == EntityId.NULL_ID:
		return false
	_ids[i] = id
	return true


# The structure a `dock` names: the entity of the tagged entry, or the owner's own standing Core / Shipyard.
func _pad(w: SimWorld, slot: int, dock: String) -> int:
	var v: SimView = w.view()
	if dock.begins_with(MissionEntities.DOCK_TAG):
		var tag: StringName = StringName(dock.trim_prefix(MissionEntities.DOCK_TAG))
		for i: int in _ids.size():
			if _places.tag(i) == tag:
				return _ids[i] if v.alive(_ids[i]) else EntityId.NULL_ID
		return EntityId.NULL_ID
	var def: int = _content.entity_index.get(StringName(dock), -1)
	for id: int in v.structures():
		if v.def_id(id) == def and v.owner(id) == slot:
			return id
	return EntityId.NULL_ID


# Due before the step after tick `now`: a timed entry at its second, a dead unit `respawn_s` after the tick it was found dead.
func _test_due(w: SimWorld, objectives: Array[ObjectiveState]) -> void:
	var now: int = w.tick()
	var hz: float = float(_content.rules.tick_hz)
	for i: int in _ids.size():
		var e: Dictionary = _mission.entities[i]
		if _due[i] != 0 or not e.has("def"):
			continue
		if _ids[i] == EntityId.NULL_ID:
			_due[i] = 1 if _starts(e, now, hz, objectives) else 0
		elif e.has("respawn_s"):
			if _died[i] < 0 and not w.view().alive(_ids[i]):
				_died[i] = now
			if _died[i] >= 0 and now >= _died[i] + _ticks(e["respawn_s"], hz):
				_due[i] = 1


static func _starts(e: Dictionary, now: int, hz: float, objectives: Array[ObjectiveState]) -> bool:
	if e.has("at_s"):
		return now >= _ticks(e["at_s"], hz)
	for o: ObjectiveState in objectives:
		if String(o.id) == str(e.get("after", "")):
			return o.status == ObjectiveState.Status.DONE and now >= roundi(o.done_at_s * hz) + _ticks(e.get("delay_s", 0.0), hz)
	return false


static func _ticks(seconds: Variant, hz: float) -> int:
	return roundi(Def.num(seconds) * hz)


func _tell(i: int) -> void:
	if _director != null and _places.tag(i) != &"":
		_director.set_tag(_places.tag(i), _ids[i], _places.dir(i))


# The whole numbers >= `lo` of a JSON list; empty for anything else.
static func _ints(v: Variant, lo: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	if typeof(v) != TYPE_ARRAY:
		return out
	var list: Array = v
	for x: Variant in list:
		var f: float = Def.num(x)
		if (typeof(x) != TYPE_FLOAT and typeof(x) != TYPE_INT) or f != floorf(f) or f < float(lo) or f > float(0x7FFFFFFF):
			return PackedInt32Array()
		var _a: bool = out.push_back(roundi(f))
	return out
