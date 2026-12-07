class_name InputRouter extends Node
## Routes device events to the DeviceMonitor and emits one PilotInput per physics tick in flight modes
## (06 s2.1-2.3). Runs before ClientSession.tick() (priority -10). Raw PilotInput comes from `sampler` when set
## (tests, replays), else from the mapper of the active class: GAMEPAD -> gamepad_mapper, POINTER -> kbm_mapper,
## TOUCH -> touch_mapper (UX-04); in GROUND every class samples `ground_mapper` instead (UX-48). The assist stack
## (UX-07) runs after the mapper.

enum Mode { MENU, FLIGHT, TURRET, GROUND, RTS, PLACEMENT, TEXT, PEEK }

signal pilot_input(input: PilotInput)
signal intent(kind: StringName, payload: Dictionary)
signal input_class_changed(kind: int)
signal glyph_set_changed(glyphs: StringName)

## Callable() -> PilotInput supplying the raw sample each tick; an invalid Callable yields a neutral input.
var sampler: Callable
var gamepad_mapper: GamepadFlightMapper = GamepadFlightMapper.new()
var kbm_mapper: KbmFlightMapper = KbmFlightMapper.new()
var touch_mapper: TouchFlightMapper = TouchFlightMapper.new()
## GROUND mode, all three classes (UX-48): drive, steer, BRAKE, FIRE1 and the barrel holds; orbit goes out as FREE_LOOK.
var ground_mapper: GroundMapper = GroundMapper.new()
## Touch gestures (UX-04). The HUD sets `gestures.stick_zone` and `gestures.fire_zone`.
var gestures: GestureRecognizer = GestureRecognizer.new()
## RTS-mode mouse, keyboard and gamepad camera intents (UX-45). The HUD sets `rts_mapper.viewport_size`.
var rts_mapper: RtsCameraMapper = RtsCameraMapper.new()
## FIRE long-press opens the wing radial only while no hostile is within 800 m (06 s3.1); `app` keeps this current.
var wing_radial_allowed: bool = false
## Assist stack inputs (UX-07): `app` sets the profile on a tier or settings change and refreshes the context each tick.
## With either null the raw sample goes out unchanged. TURRET runs only the button gates; GROUND never runs the stack.
var assist_state: AssistState = AssistState.new()

var _monitor: DeviceMonitor
var _mode: Mode = Mode.MENU
var _match_class: int = -1
var _wing_open: bool = false
var _profile: AssistProfile = null
var _context: AssistContext = null


func _init() -> void:
	process_physics_priority = -10
	_monitor = DeviceMonitor.new(InputClass.boot_class())


func _input(event: InputEvent) -> void:
	route_event(event, Time.get_ticks_msec())


## Feeds an event to the monitor and emits class and glyph changes. Public for tests and replays.
func route_event(event: InputEvent, now_ms: int) -> void:
	if event is InputEventMouseMotion and is_flight_mode(_mode):
		var rel: Vector2 = (event as InputEventMouseMotion).relative
		if _mode == Mode.GROUND:
			ground_mapper.add_mouse_motion(rel)
		else:
			kbm_mapper.add_mouse_motion(rel)
	if _mode == Mode.RTS:
		_emit_all(rts_mapper.feed(event))
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		_handle_gestures(gestures.feed(event, now_ms))
	var before_class: int = _monitor.active_class
	var before_glyphs: StringName = _monitor.glyph_set
	if not _monitor.feed(event, now_ms):
		return
	if _monitor.active_class != before_class:
		input_class_changed.emit(_monitor.active_class)
	if _monitor.glyph_set != before_glyphs:
		glyph_set_changed.emit(_monitor.glyph_set)


## Advances gesture timers (long press, FIRE hold). Public for tests and replays.
func poll_gestures(now_ms: int) -> void:
	_handle_gestures(gestures.poll(now_ms))


## Flight modes: FLICK_UP -> FLIP, FIRE hold -> WING_RADIAL. RTS: gestures -> camera and selection intents (06 s3.3).
func _handle_gestures(list: Array[Gesture]) -> void:
	for g: Gesture in list:
		if is_flight_mode(_mode):
			_flight_gesture(g)
		elif _mode == Mode.RTS:
			var r: Dictionary = GestureIntents.rts_intent(g)
			if not r.is_empty():
				var kind: StringName = r.get(&"kind", &"")
				var payload: Dictionary = r.get(&"payload", {})
				intent.emit(kind, payload)


func _flight_gesture(g: Gesture) -> void:
	if g.kind == Gesture.Kind.FLICK_UP:
		if _mode == Mode.GROUND:
			return   # FLIP does not exist on the ground; a queued flip would leak into the next flight sample
		touch_mapper.queue_flip()
	elif g.kind == Gesture.Kind.FIRE_HOLD:
		if g.phase == Gesture.Phase.BEGIN and wing_radial_allowed:
			_wing_open = true
		elif g.phase == Gesture.Phase.END and _wing_open:
			_wing_open = false
		else:
			return
		intent.emit(Intents.WING_RADIAL, {Intents.K_OPEN: _wing_open, Intents.K_POS: g.pos})


## Emits the held-input camera intents (Q/E, RS, triggers) for one tick; RTS only. Public for tests and replays.
func emit_rts_tick(dt: float) -> void:
	if _mode == Mode.RTS:
		_emit_all(rts_mapper.tick(dt))


func _emit_all(list: Array[Dictionary]) -> void:
	for r: Dictionary in list:
		var kind: StringName = r.get(&"kind", &"")
		var payload: Dictionary = r.get(&"payload", {})
		intent.emit(kind, payload)


func _physics_process(delta: float) -> void:
	poll_gestures(Time.get_ticks_msec())
	emit_rts_tick(delta)
	var _emitted: bool = emit_tick()


## Emits `pilot_input` once if the mode is a flight mode; returns whether it emitted.
## PEEK sends neutral axes with thrust held (assists then level the ship, 06 s2.3).
func emit_tick() -> bool:
	if not is_flight_mode(_mode):
		return false
	var sample: PilotInput = null
	if sampler.is_valid():
		var raw: Variant = sampler.call()
		if raw is PilotInput:
			sample = raw
	if sample == null:
		sample = _mapper_sample()
	if _mode == Mode.PEEK:
		sample.pitch = 0.0
		sample.yaw = 0.0
		sample.roll = 0.0
		sample.buttons = 0
	if _profile != null and _context != null:
		if _mode == Mode.TURRET:
			AssistStack.gate_buttons(sample, _context, _profile)   # tower pitch / yaw are slew rates: no flight assists
		elif _mode != Mode.GROUND:
			sample = _assisted(sample)
	pilot_input.emit(sample)
	return true


func set_assist_profile(profile: AssistProfile) -> void:
	_profile = profile
	if profile != null:
		gamepad_mapper.invert_pitch = profile.invert_pitch
		kbm_mapper.invert_pitch = profile.invert_pitch
		touch_mapper.invert_pitch = profile.invert_pitch
	assist_state.reset()


func set_assist_context(ctx: AssistContext) -> void:
	_context = ctx


func _assisted(sample: PilotInput) -> PilotInput:
	var st: AssistState = assist_state
	var pointer: bool = _monitor.active_class == InputClass.Kind.POINTER and not sampler.is_valid()
	st.mouse_px = kbm_mapper.last_mouse_px if pointer else Vector2.ZERO
	st.roll_key = kbm_mapper.last_roll_key if pointer else 0.0
	st.yaw_key = kbm_mapper.last_yaw_key if pointer else 0.0
	if _mode == Mode.PEEK:
		st.mouse_px = Vector2.ZERO
		st.roll_key = 0.0
		st.yaw_key = 0.0
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	return AssistStack.apply(sample, _context, _profile, st, dt)


func _mapper_sample() -> PilotInput:
	if _mode == Mode.GROUND:
		var g: PilotInput = ground_mapper.sample_for(_monitor.active_class)
		if ground_mapper.orbit != Vector2.ZERO:
			intent.emit(Intents.FREE_LOOK, {Intents.K_VEC: ground_mapper.orbit})
		return g
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	match _monitor.active_class:
		InputClass.Kind.GAMEPAD:
			return gamepad_mapper.sample(dt)
		InputClass.Kind.POINTER:
			return kbm_mapper.sample(dt)
		InputClass.Kind.TOUCH:
			return touch_mapper.sample(dt)
	return PilotInput.new()


## Flight modes emit pilot_input; MENU, RTS, PLACEMENT and TEXT never do (06 s2.3).
static func is_flight_mode(m: Mode) -> bool:
	return m == Mode.FLIGHT or m == Mode.TURRET or m == Mode.GROUND or m == Mode.PEEK


func input_class() -> int:
	return _monitor.active_class


func match_input_class() -> int:
	return _match_class


func set_match_input_class(kind: int) -> void:
	_match_class = kind


func set_mode(new_mode: Mode) -> void:
	if new_mode != _mode:
		rts_mapper.reset()
		ground_mapper.reset()
	_mode = new_mode


func current_mode() -> Mode:
	return _mode


func current_glyph_set() -> StringName:
	return _monitor.glyph_set
