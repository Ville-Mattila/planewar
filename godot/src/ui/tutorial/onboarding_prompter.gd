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
