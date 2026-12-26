class_name OnboardingPrompter extends RefCounted
## The prompt state machine (06 s12, UX-36): current step, idle escalation (pulse, arrow, skip) and the funnel events.
## Pure: the host feeds time and signals; OnboardingPromptView draws what this says.

signal changed

enum Level { NONE, PULSE, ARROW, SKIP }

const STEP_EVENT: String = "onboarding_step"
const MISSION_EVENT: String = "onboarding_mission"
const _RATIO_SLACK: float = 0.001
const _IN_TOWER: StringName = &"event:possessed_tower"
const _OUT_OF_TOWER: StringName = &"event:released_tower"

var mission: StringName = &""
var input_kind: int = InputClass.Kind.POINTER
var note: StringName = &""          ## locale key of a short notice beside the card ("invert pitch is on"), &"" none

var _steps: Array[OnboardingStep] = []
var _sink: FunnelSink = null
var _index: int = -1
var _have: int = 0
var _idle_s: float = 0.0
var _time_s: float = 0.0
var _step_start_s: float = 0.0
var _level: Level = Level.NONE
var _holding: bool = false
var _held_s: float = 0.0
var _ratio: Dictionary[StringName, float] = {}   ## objective id -> 0..1 (latched)
var _done: Dictionary = {}           ## objective id -> true (latched)
var _finished: bool = false
var _seen: Dictionary[StringName, bool] = {}   ## one-off signals that have happened (latched)
var _in_tower: bool = false
var _was_in_tower: bool = false
var _note_left_s: float = 0.0


func _init(p_mission: StringName, sink: FunnelSink, p_input_kind: int) -> void:
	mission = p_mission
	_sink = sink
	input_kind = p_input_kind
	_steps = OnboardingBeats.steps(p_mission)


## Emits the mission start and the first step's start. Once only; a mission without beats stays idle.
func start() -> void:
	if _index >= 0 or _finished or _steps.is_empty():
		return
	_emit(MISSION_EVENT, &"", "start", {})
	_enter(0)


func advance(delta_s: float) -> void:
	if note != &"":
		_note_left_s -= delta_s
		if _note_left_s <= 0.0:
			note = &""
			changed.emit()
	if current() == null:
		return
	_time_s += delta_s
	_idle_s += delta_s
	var level_now: Level = _level_for(_idle_s)
	if level_now != _level:
		_level = level_now
		changed.emit()
	if _holding and _level == Level.SKIP:
		_held_s += delta_s
		if _held_s >= OnboardingBeats.num("skip_hold_s"):
			var _ok: bool = skip()


func set_input_class(kind: int) -> void:
	if kind != input_kind:
		input_kind = kind
		changed.emit()


## A transient signal. "event:possessed_tower" / "event:released_tower" set where the player is (a release outside a tower is
## ignored); any other one ("client:alert_jump", "event:lock_broken") is latched as having happened.
func notify(name: StringName) -> void:
	if name == _IN_TOWER:
		_in_tower = true
		_was_in_tower = true
	elif name == _OUT_OF_TOWER:
		if not _in_tower:
			return
		_in_tower = false
	else:
		_seen[name] = true
	_settle()
	changed.emit()


## First strong pitch input on the probe step (06 s12 1:00-1:20). True when it pulls the nose down, i.e. the player
## expects the other sign: the host switches invert pitch on, and `note` says so for note_s.
func on_pitch(value: float) -> bool:
	var s: OnboardingStep = current()
	if s == null or not s.pitch_probe or absf(value) < OnboardingBeats.num("pitch_strong"):
		return false
	_set_have(s.count)
	if value >= 0.0:
		return false
	note = &"ui.onboarding.invert_on"
	_note_left_s = OnboardingBeats.num("note_s")
	changed.emit()
	return true


## Latched progress 0..1 of a mission objective (may arrive before its step).
func objective_progress(id: StringName, ratio: float) -> void:
	_ratio[id] = maxf(ratio, _ratio_of(id))
	_settle()


func objective_done(id: StringName) -> void:
	_done[id] = true
	_settle()


## The gamepad "hold to skip" button state; it only acts once the skip offer is showing.
func hold_skip(pressed: bool) -> void:
	_holding = pressed
	if not pressed:
		_held_s = 0.0


## "Skip this step": only after skip_s of no progress.
func skip() -> bool:
	if current() == null or _level != Level.SKIP:
		return false
	_end_step("skipped")
	return true


## Mission over ("completed", "failed", "quit"): closes the open step as abandoned.
func finish(result: String) -> void:
	if _finished or _index < 0:
		return
	if current() != null:
		_emit_step_end("abandoned")
	_finished = true
	_emit(MISSION_EVENT, &"", "end", {"result": result, "dur_s": _time_s})
	changed.emit()


func current() -> OnboardingStep:
	if _finished or _index < 0 or _index >= _steps.size():
		return null
	return _steps[_index]


## The step whose text, icon and anchor are on screen: the current one, except that a step needing a tower shows the
## "possess" beat again while the player is in none. The funnel keeps counting the current step.
func shown() -> OnboardingStep:
	var s: OnboardingStep = current()
	if s != null and s.needs_tower and not _in_tower:
		for other: OnboardingStep in _steps:
			if other.done_on == _IN_TOWER:
				return other
	return s


func level() -> Level:
	return _level


## Progress of the current step's counter (for "{done}/{total}").
func have() -> int:
	return _have


## The state a mission save keeps (APP-03), JSON-safe. The mission and the sink are the host's to make again.
func to_state() -> Dictionary:
	var ratios: Dictionary = {}
	for id: StringName in _ratio:
		ratios[String(id)] = _ratio[id]
	var seen: Array = []
	for n: StringName in _seen:
		seen.append(String(n))
	var done: Array = []
	for id: StringName in _done:
		done.append(String(id))
	return {"index": _index, "have": _have, "idle_s": _idle_s, "time_s": _time_s, "step_start_s": _step_start_s,
			"level": int(_level), "ratio": ratios, "done": done, "seen": seen, "in_tower": _in_tower,
			"was_in_tower": _was_in_tower, "finished": _finished, "note": String(note), "note_left_s": _note_left_s}


## Takes `to_state` back on a new prompter of the same mission, without a funnel record; false and no change otherwise.
func from_state(d: Dictionary) -> bool:
	var i: int = _state_int(d, "index", -2)
	var level_no: int = _state_int(d, "level", -1)
	if i < -1 or i > _steps.size() or level_no < 0 or level_no > int(Level.SKIP) or not (d.get("ratio") is Dictionary) \
			or not (d.get("done") is Array) or not (d.get("seen") is Array):
		return false
	_index = i
	_have = _state_int(d, "have", 0)
	_idle_s = _state_float(d, "idle_s")
	_time_s = _state_float(d, "time_s")
	_step_start_s = _state_float(d, "step_start_s")
	_level = level_no as Level
	_holding = false
	_held_s = 0.0
	_ratio.clear()
	var ratios: Dictionary = d["ratio"]
	for k: Variant in ratios:
		_ratio[StringName(str(k))] = _state_float(ratios, k)
	_done.clear()
	var done_list: Array = d["done"]
	var seen_list: Array = d["seen"]
	for k: Variant in done_list:
		_done[StringName(str(k))] = true
	_seen.clear()
	for k: Variant in seen_list:
		_seen[StringName(str(k))] = true
	_in_tower = d.get("in_tower") == true
	_was_in_tower = d.get("was_in_tower") == true
	_finished = d.get("finished") == true
	note = StringName(str(d.get("note", "")))
	_note_left_s = _state_float(d, "note_left_s")
	changed.emit()
	return true


static func _state_float(d: Dictionary, key: Variant) -> float:
	var v: Variant = d.get(key, 0.0)
	if v is float:
		return v
	if v is int:
		var n: int = v
		return float(n)
	return 0.0


static func _state_int(d: Dictionary, key: String, fallback: int) -> int:
	return roundi(_state_float(d, key)) if d.get(key) is float or d.get(key) is int else fallback


func _level_for(idle: float) -> Level:
	if idle >= OnboardingBeats.num("skip_s"):
		return Level.SKIP
	if idle >= OnboardingBeats.num("arrow_s"):
		return Level.ARROW
	return Level.PULSE if idle >= OnboardingBeats.num("pulse_s") else Level.NONE


func _enter(i: int) -> void:
	_index = i
	_have = 0
	_idle_s = 0.0
	_held_s = 0.0
	_holding = false
	_level = Level.NONE
	_step_start_s = _time_s
	if current() == null:
		changed.emit()
		return
	_emit(STEP_EVENT, current().id, "start", {})
	changed.emit()
	_settle()


## Closes the current step when the state says so. "done": its own objective progress or signal happened. "passed": a
## transient step ("input:", "client:", "event:") the player is past without doing it, because the next objective step after
## it is reached or, for "release the tower", the player is in no tower.
func _settle() -> void:
	var s: OnboardingStep = current()
	if s == null:
		return
	if s.objective_id() != &"":
		var reached: int = _reached(s)
		if reached > _have:
			_set_have(reached)
	elif _happened(s.done_on):
		_set_have(s.count)
	elif _next_objective_reached() or (s.done_on == _OUT_OF_TOWER and not _in_tower):
		_end_step("passed")


## Whether a transient step's condition holds now. The tower beats follow where the player is; a pitch is never latched.
func _happened(name: StringName) -> bool:
	if name == _IN_TOWER:
		return _in_tower
	if name == _OUT_OF_TOWER:
		return _was_in_tower and not _in_tower
	return _seen.has(name)


func _next_objective_reached() -> bool:
	for i: int in range(_index + 1, _steps.size()):
		var later: OnboardingStep = _steps[i]
		if later.objective_id() != &"":
			return _reached(later) >= later.count
	return false


## How many of `s.total` the latched objective state covers.
func _reached(s: OnboardingStep) -> int:
	var id: StringName = s.objective_id()
	if _done.has(id):
		return s.total
	if s.total <= 1:       # a single step waits for DONE (a climb's ratio is full before the way back)
		return 0
	return floori(_ratio_of(id) * float(s.total) + _RATIO_SLACK)


func _ratio_of(id: StringName) -> float:
	return _ratio[id] if _ratio.has(id) else 0.0


func _set_have(n: int) -> void:
	_have = n
	_idle_s = 0.0
	_held_s = 0.0
	_level = Level.NONE
	if _have >= current().count:
		_end_step("done")
	else:
		changed.emit()


func _end_step(result: String) -> void:
	_emit_step_end(result)
	_enter(_index + 1)


func _emit_step_end(result: String) -> void:
	_emit(STEP_EVENT, current().id, "end", {"result": result, "dur_s": _time_s - _step_start_s})


func _emit(event: String, step_id: StringName, phase: String, extra: Dictionary) -> void:
	var ev: Dictionary = {"event": event, "mission": String(mission), "phase": phase,
			"input_class": OnboardingText.class_suffix(input_kind), "t_s": _time_s}
	if step_id != &"":
		ev["step"] = String(step_id)
	ev.merge(extra)
	_sink.record(ev)
