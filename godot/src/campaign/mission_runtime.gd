class_name MissionRuntime extends RefCounted
## Runs one campaign mission (02 s16.3, GD-29): objectives, fail conditions, triggers and the assist options. It reads only
## `SimView` and the tick's `SimEvent`s, and acts only through `Command`s on the sink (C3-10: the Commander-assist option turns
## the Adjutant on). Objective and fail evaluation live in `ObjectiveEvents`, `ObjectiveStates` and `MissionFails`.
## A mission whose `MissionDef` has errors never runs: `result()` is LOST and `load_error()` names the first error.

enum Result { RUNNING, WON, LOST }

const _FALLBACK_TICK_HZ: int = 30                 ## used only when ContentDB has no rules loaded (unit tests)
const _ADJUTANT_ASSIST: int = 0                   ## SET_ADJUTANT profile: assist (05 s8)
const _ADJUTANT_TOGGLES: int = 1 | 2 | 8          ## economy | replenish | expand (campaign assist mode runs with expand on)
const _SNAPSHOT_OBJECTIVES: PackedStringArray = ["DESTROY", "PROTECT", "HAVE_UNITS", "HOLD", "ORDER"]
const _SNAPSHOT_FAILS: PackedStringArray = ["ENTITY_LOST", "ENEMY_DELIVERS"]

var _mission: MissionDef = null
var _sink: CommandSinkBase = null
var _ctx: MissionContext = MissionContext.new()
var _objectives: Array[ObjectiveState] = []
var _fails: Array[ObjectiveState] = []
var _fired: Dictionary = {}
var _dialogue: PackedStringArray = PackedStringArray()
var _assists: PackedStringArray = PackedStringArray()
var _result: MissionRuntime.Result = MissionRuntime.Result.RUNNING
var _load_error: String = ""
var _lost_by: StringName = &""
var _started: bool = false
var _needs_snapshot: bool = false


func _init(mission: MissionDef, sink: CommandSinkBase) -> void:
	_mission = mission
	_sink = sink
	_ctx.slot = mission.player_slot
	_ctx.tick_hz = ContentDB.rules.tick_hz if ContentDB.rules != null and ContentDB.rules.tick_hz > 0 else _FALLBACK_TICK_HZ
	_ctx.dt_s = 1.0 / float(_ctx.tick_hz)
	_ctx.def_resolver = ContentDB.def_index
	if ContentDB.scoring != null:
		set_assist_window_s(Def.num(ContentDB.scoring.assist.get("window_s", 0.0)))
	if not mission.is_valid():
		_load_error = mission.errors[0]
		_result = MissionRuntime.Result.LOST
		return
	for o: Variant in mission.objectives:
		_objectives.append(_state_of(o, false))
	for f: Variant in mission.fail:
		_fails.append(_state_of(f, true))
	_needs_snapshot = _objectives.any(func(s: ObjectiveState) -> bool: return _SNAPSHOT_OBJECTIVES.has(String(s.kind)) or s.assist == &"pilot") \
			or _fails.any(func(s: ObjectiveState) -> bool: return _SNAPSHOT_FAILS.has(String(s.kind)))


## Overrides the shared-kill window of a `pilot` objective (default `scoring.json` `assist.window_s`).
func set_assist_window_s(seconds: float) -> void:
	_ctx.window_ticks = ceili(seconds * float(_ctx.tick_hz))


## Options the player switched on in mission select ("economy", "pilot"); only options the mission offers count.
func set_assists(enabled: PackedStringArray) -> void:
	_assists = PackedStringArray()
	for a: String in enabled:
		if _mission.assist_options.has(a) and not _assists.has(a):
			var _p: bool = _assists.append(a)
	_ctx.pilot_assist = _assists.has("pilot")


## World positions of map features by name (`near_feature`, `features`); the host reads them from the baked map.
func set_features(features: Dictionary) -> void:
	_ctx.features = features


## Overrides how a def name becomes a def id (default `ContentDB.def_index`).
func set_def_resolver(resolver: Callable) -> void:
	_ctx.def_resolver = resolver


## The camera tier the local player has reached ("chase", "tactical", "commander"), reported by `ui` (CAMERA_TIER objectives).
func on_camera_tier(tier: StringName) -> void:
	_ctx.camera_tier = tier
	_ctx.tiers_seen[tier] = true


func on_tick(view: SimView, events: Array[SimEvent]) -> void:
	if _result != MissionRuntime.Result.RUNNING:
		return
	_begin(view, events)
	for f: ObjectiveState in _fails:
		MissionFails.step_events(f, _ctx)
	PilotMarks.read(_objectives, _ctx)
	for o: ObjectiveState in _objectives:
		ObjectiveEvents.step(o, _ctx)
	PilotMarks.drop(_objectives, _ctx)
	if _needs_snapshot:
		_ctx.snap.refresh(view, _ctx.teams)
	for f: ObjectiveState in _fails:
		MissionFails.step_state(f, _ctx)
	for o: ObjectiveState in _objectives:
		ObjectiveStates.step(o, _ctx)
		_deadline(o)
	_fire_triggers()
	_resolve()
	_ctx.prev_stock = _ctx.stock
	_ctx.has_prev = true


func objective_states() -> Array[ObjectiveState]:
	return _objectives


func result() -> MissionRuntime.Result:
	return _result


## The error that stopped the mission from loading, "" when it loaded.
func load_error() -> String:
	return _load_error


## Id of the fail entry or required objective that lost the mission, &"" while running or won.
func lost_by() -> StringName:
	return _lost_by


## True when an offered assist option is on: the medal caps at silver (C3-10).
func assist_used() -> bool:
	return not _assists.is_empty()


func elapsed_s() -> float:
	return _ctx.t_s


## Dialogue keys whose trigger fired since the last call.
func take_dialogue() -> PackedStringArray:
	var out: PackedStringArray = _dialogue
	_dialogue = PackedStringArray()
	return out


## The whole mission state between two ticks (`MissionStateIo`), for the save next to the world's bytes.
func serialize() -> PackedByteArray:
	return MissionStateIo.write(self)


## Takes back what `serialize` gave, on a runtime made for the same mission; false and no change for anything else. The host still
## calls `set_features` (computed again), never `set_assists`: the options are in the bytes and the Adjutant command was sent.
func deserialize(bytes: PackedByteArray) -> bool:
	return MissionStateIo.read(self, bytes)


func _state_of(src: Variant, is_fail: bool) -> ObjectiveState:
	var d: Dictionary = src
	var st: ObjectiveState = ObjectiveState.new()
	st.kind = StringName(str(d.get("kind", "")))
	st.id = StringName(str(d.get("id", st.kind)))
	st.optional = Def.flag(d.get("optional", false))
	st.assist = StringName(str(d.get("assist", "")))
	st.params = MissionDef._params(d)
	st.constraint = not is_fail and (st.kind == &"PROTECT" or st.kind == &"NO_EVENT")
	return st


func _begin(view: SimView, events: Array[SimEvent]) -> void:
	_ctx.view = view
	_ctx.events = events
	_ctx.t_s = float(view.tick()) * _ctx.dt_s
	_ctx.team = view.player_state(_ctx.slot).team
	_ctx.stock = view.stockpile(_ctx.team)
	if not _started:
		_started = true
		_read_teams(view)
		if _assists.has("economy"):
			var _r: CommandResult = _sink.submit(Command.set_adjutant(_ctx.slot, true, _ADJUTANT_ASSIST, _ADJUTANT_TOGGLES))


func _read_teams(view: SimView) -> void:
	var _n: int = _ctx.teams.resize(0)
	for t: Variant in _mission.teams:
		var members: Array = t
		for s: Variant in members:
			var tm: int = view.player_state(roundi(Def.num(s))).team
			if tm >= 0 and not _ctx.teams.has(tm):
				var _a: bool = _ctx.teams.append(tm)


## `before_s` on any objective: still pending after it, the objective failed.
func _deadline(o: ObjectiveState) -> void:
	if o.is_pending() and o.params.has("before_s") and _ctx.t_s > Def.num(o.params["before_s"]):
		o.fail()


func _fire_triggers() -> void:
	for i: int in _mission.triggers.size():
		var t: Dictionary = _mission.triggers[i]
		if not _fired.has(i) and _ctx.t_s >= Def.num(t.get("at_s", 0.0)):
			_fired[i] = true
			var _a: bool = _dialogue.append(str(t.get("key", "")))


## A tripped fail entry or a failed required objective loses; all required non-constraint objectives done wins.
func _resolve() -> void:
	for f: ObjectiveState in _fails:
		if f.status == ObjectiveState.Status.FAILED:
			_lose(f.kind)
			return
	var need: int = 0
	var done: int = 0
	for o: ObjectiveState in _objectives:
		if o.optional:
			continue
		if o.status == ObjectiveState.Status.FAILED:
			_lose(o.id)
			return
		if not o.constraint:
			need += 1
			done += 1 if o.status == ObjectiveState.Status.DONE else 0
	if need > 0 and done == need:
		_win()


func _lose(by: StringName) -> void:
	_result = MissionRuntime.Result.LOST
	_lost_by = by


func _win() -> void:
	for o: ObjectiveState in _objectives:
		if o.constraint:
			o.complete(_ctx.t_s)
	_result = MissionRuntime.Result.WON
