extends GdUnitTestSuite
## UX-71: timing on the injected clock, context rules, mode switches, layouts and the GUI / `ui_cancel` boundary.

const AT: Vector2 = Vector2(120.0, 80.0)

var _router: InputRouter
var _kit: RtsInputKit


func before_test() -> void:
	_router = auto_free(InputRouter.new()) as InputRouter
	_kit = RtsInputKit.new(_router)


func _take() -> Array[StringName]:
	var out: Array[StringName] = _kit.kinds()
	_kit.got.clear()
	return out


func test_hold_thresholds_on_both_sides() -> void:
	var cases: Array = [   # [down, up, threshold ms, tap kinds, hold kinds]
		[["mouse", MOUSE_BUTTON_RIGHT, true, AT], ["mouse", MOUSE_BUTTON_RIGHT, false, AT], 400,
			[Intents.ORDER_CONTEXT], [Intents.ORDER_MENU, Intents.ORDER_MENU]],
		[["pad", JOY_BUTTON_X, true], ["pad", JOY_BUTTON_X, false], 400,
			[Intents.ORDER_CONTEXT], [Intents.ORDER_MENU, Intents.ORDER_MENU]],
		[["pad", JOY_BUTTON_A, true], ["pad", JOY_BUTTON_A, false], 350,
			[Intents.SELECT], [Intents.SELECT_PAINT, Intents.SELECT_PAINT]],
		[["pad", JOY_BUTTON_Y, true], ["pad", JOY_BUTTON_Y, false], 500, [Intents.POSSESS], [Intents.QUICK_FLY]],
		[["key", KEY_2, true], ["key", KEY_2, false], 500, [Intents.GROUP_SELECT], [Intents.GROUP_ASSIGN]],
		[["pad", JOY_BUTTON_DPAD_DOWN, true], ["pad", JOY_BUTTON_DPAD_DOWN, false], 600,
			[Intents.GROUP_SELECT], [Intents.GROUP_ASSIGN]],
	]
	for c: Array in cases:
		var ms: int = c[2]
		var tap: Array[StringName] = []
		tap.assign(c[3])
		var hold: Array[StringName] = []
		hold.assign(c[4])
		_kit.play([["wait", 2000], c[0], ["wait", ms - 1], c[1]])
		assert_array(_take()).override_failure_message("tap " + str(c[0])).is_equal(tap)
		_kit.play([["wait", 2000], c[0], ["wait", ms], c[1]])
		assert_array(_take()).override_failure_message("hold " + str(c[0])).is_equal(hold)


func test_a_release_past_the_threshold_without_a_poll_is_still_a_hold() -> void:
	_kit.play([["key", KEY_2, true]])
	_kit.now += 700
	_kit.play([["key", KEY_2, false]])
	assert_array(_take()).is_equal([Intents.GROUP_ASSIGN])


func test_double_click_window_and_distance() -> void:
	var down: Array = ["mouse", MOUSE_BUTTON_LEFT, true, AT]
	var up: Array = ["mouse", MOUSE_BUTTON_LEFT, false, AT]
	_kit.play([down, up, ["wait", 300], down, up])
	assert_array(_take()).is_equal([Intents.SELECT, Intents.SELECT_SAME])
	_kit.play([["wait", 2000], down, up, ["wait", 301], down, up])
	assert_array(_take()).is_equal([Intents.SELECT, Intents.SELECT])
	var far: Vector2 = AT + Vector2(40.0, 0.0)
	_kit.play([["wait", 2000], down, up, ["mouse", MOUSE_BUTTON_LEFT, true, far], ["mouse", MOUSE_BUTTON_LEFT, false, far]])
	assert_array(_take()).is_equal([Intents.SELECT, Intents.SELECT])


func test_lmb_travel_within_slop_is_a_click() -> void:
	var near: Vector2 = AT + Vector2(10.0, 0.0)
	_kit.play([["mouse", MOUSE_BUTTON_LEFT, true, AT], ["motion", near], ["mouse", MOUSE_BUTTON_LEFT, false, near]])
	assert_array(_take()).is_equal([Intents.SELECT])
	_kit.play([["wait", 2000], ["mouse", MOUSE_BUTTON_LEFT, true, AT], ["motion", AT + Vector2(11.0, 0.0)]])
	assert_array(_take()).is_equal([Intents.SELECT_BOX])


func test_paint_radius_matches_pick_math() -> void:
	_kit.play([["pad", JOY_BUTTON_A, true], ["wait", RtsActionMapper.HOLD_PAINT_MS]])
	for held_ms: int in [0, 600, 1200, 5000]:
		_kit.got.clear()
		_kit.now = 1000 + RtsActionMapper.HOLD_PAINT_MS + held_ms
		_router.poll_gestures(_kit.now)
		var p: Dictionary = _kit.got.back()[1]
		assert_float(p[Intents.K_RADIUS] as float).is_equal_approx(PickMath.paint_radius_du(float(held_ms) / 1000.0), 0.001)


func test_armed_placement_inputs_drive_the_ghost_only() -> void:
	_kit.play([["ctx", &"placement_armed"], ["ctx", &"has_selection"],
		["mouse", MOUSE_BUTTON_LEFT, true, AT], ["wait", 800], ["mouse", MOUSE_BUTTON_LEFT, false, AT],
		["mouse", MOUSE_BUTTON_RIGHT, true, AT], ["wait", 800], ["mouse", MOUSE_BUTTON_RIGHT, false, AT],
		["pad", JOY_BUTTON_A, true], ["wait", 800], ["pad", JOY_BUTTON_A, false],
		["pad", JOY_BUTTON_RIGHT_SHOULDER, true], ["pad", JOY_BUTTON_B, true], ["key", KEY_T, true], ["key", KEY_ESCAPE, true]])
	assert_array(_take()).is_equal([Intents.BUILD_CONFIRM, Intents.BUILD_CANCEL, Intents.BUILD_CONFIRM,
		Intents.BUILD_ROTATE, Intents.BUILD_CANCEL, Intents.BUILD_ROTATE, Intents.BUILD_CANCEL])


func test_arming_during_a_press_drops_its_release() -> void:
	_kit.play([["mouse", MOUSE_BUTTON_LEFT, true, AT], ["ctx", &"placement_armed"], ["wait", 900],
		["mouse", MOUSE_BUTTON_LEFT, false, AT]])
	assert_array(_take()).is_empty()


func test_drawer_focus_takes_face_buttons_and_dpad() -> void:
	_kit.play([["ctx", &"drawer_focused"], ["ctx", &"has_selection"]])
	for b: int in [JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN]:
		_kit.play([["pad", b, true], ["wait", 800], ["pad", b, false]])
	_kit.play([["key", KEY_SPACE, true]])
	assert_array(_take()).is_empty()


func test_b_and_esc_give_exactly_one_thing() -> void:
	_kit.play([["pad", JOY_BUTTON_B, true]])
	assert_array(_take()).is_equal([Intents.BACK])
	_kit.play([["ctx", &"has_selection"], ["ctx", &"drawer_focused"], ["pad", JOY_BUTTON_B, true], ["key", KEY_ESCAPE, true]])
	assert_array(_take()).is_equal([Intents.BACK, Intents.BACK])
	_router.rts_actions.drawer_focused = false
	_router.rts_actions.has_selection = false
	_kit.play([["key", KEY_ESCAPE, true]])   # nothing to take: left to ui_cancel
	assert_array(_take()).is_empty()


class Probe extends Node:
	var seen: int = 0

	func _unhandled_input(event: InputEvent) -> void:
		if event.is_action_pressed(&"ui_cancel") or event is InputEventMouseButton:
			seen += 1


func _probe_and_router() -> Probe:
	var probe: Probe = auto_free(Probe.new()) as Probe
	add_child(probe)
	add_child(_router)
	_router.set_physics_process(false)
	_router.set_mode(InputRouter.Mode.RTS)
	return probe


func test_esc_is_consumed_only_when_it_did_something() -> void:
	var probe: Probe = _probe_and_router()
	var esc: InputEvent = RtsInputKit.event(["key", KEY_ESCAPE, true])
	get_viewport().push_input(esc)
	assert_int(probe.seen).is_equal(1)
	_router.rts_actions.has_selection = true
	get_viewport().push_input(esc)
	assert_int(probe.seen).is_equal(1)
	assert_array(_take()).is_equal([Intents.DESELECT])


func test_a_click_the_gui_takes_does_not_reach_the_world() -> void:
	var button: Button = auto_free(Button.new()) as Button
	button.size = Vector2(60.0, 40.0)
	add_child(button)
	var _p: Probe = _probe_and_router()
	for pos: Vector2 in [Vector2(20.0, 20.0), Vector2(200.0, 200.0)]:
		for pressed: bool in [true, false]:
			get_viewport().push_input(RtsInputKit.event(["mouse", MOUSE_BUTTON_LEFT, pressed, pos]), true)
		if pos.x < 100.0:
			assert_array(_take()).is_empty()
	assert_array(_take()).is_equal([Intents.SELECT])


func test_emulated_mouse_is_ignored() -> void:
	_kit.play([["mouse", MOUSE_BUTTON_LEFT, true, AT, {"device": InputEvent.DEVICE_ID_EMULATION}],
		["mouse", MOUSE_BUTTON_LEFT, false, AT, {"device": InputEvent.DEVICE_ID_EMULATION}]])
	assert_array(_take()).is_empty()


func test_keys_follow_the_physical_position_on_us_and_finnish_layouts() -> void:
	# Finnish and US share the letter and digit caps; a layout that does not (keycode != physical) must still bind by
	# position. Finnish-only caps (O with diaeresis on the US semicolon key) bind nothing.
	var us: Array = [["key", KEY_R, true], ["key", KEY_F, true], ["key", KEY_T, true]]
	_kit.play(us)
	assert_array(_take()).is_equal([Intents.POSSESS, Intents.QUICK_FLY])
	_kit.play([["key", KEY_R, true, {"keycode": KEY_P, "unicode": 112}], ["key", KEY_F, true, {"keycode": KEY_U}]])
	assert_array(_take()).is_equal([Intents.POSSESS, Intents.QUICK_FLY])
	_kit.play([["key", KEY_SEMICOLON, true, {"keycode": 214, "unicode": 246}]])
	assert_array(_take()).is_empty()


func test_echo_repeats_nothing() -> void:
	_kit.play([["key", KEY_R, true, {"echo": true}]])
	assert_array(_take()).is_empty()


func _kbm_held(codes: Array) -> void:
	_router.kbm_mapper.poller = func() -> KbmState: return KbmState.from_held(PackedInt32Array(codes), Vector2.ZERO)


func test_the_possess_and_quick_fly_keys_do_not_leak_into_flight() -> void:
	_router.route_event(RtsInputKit.event(["key", KEY_W, true]), 0)   # POINTER class
	_kit.play([["key", KEY_R, true]])
	var sent: Array[int] = []
	var _c: int = _router.pilot_input.connect(func(p: PilotInput) -> void: sent.append(p.buttons))
	_router.set_mode(InputRouter.Mode.FLIGHT)
	_kbm_held([KEY_R, KEY_F])
	var _a: bool = _router.emit_tick()
	var _b: bool = _router.emit_tick()
	_kbm_held([])
	var _d: bool = _router.emit_tick()
	_kbm_held([KEY_R])   # a new press releases as before
	var _e: bool = _router.emit_tick()
	assert_array(sent).is_equal([0, 0, 0, PilotInput.RELEASE])


func test_the_release_press_emits_nothing_in_rts() -> void:
	_router.set_mode(InputRouter.Mode.FLIGHT)
	_kit.play([["key", KEY_R, true], ["pad", JOY_BUTTON_DPAD_DOWN, true]])
	_router.set_mode(InputRouter.Mode.RTS)
	_kit.play([["key", KEY_R, true, {"echo": true}], ["pad", JOY_BUTTON_DPAD_DOWN, false], ["key", KEY_R, false]])
	assert_array(_take()).is_empty()


func test_peek_exits_on_the_release_of_a_press_made_in_peek() -> void:
	_router.set_mode(InputRouter.Mode.FLIGHT)
	_router.set_mode(InputRouter.Mode.PEEK)
	_kit.play([["key", KEY_TAB, false], ["pad", JOY_BUTTON_BACK, false]])   # releases of the presses that opened it
	_kit.play([["key", KEY_TAB, true]])
	assert_array(_take()).is_empty()
	_kit.play([["key", KEY_TAB, false]])
	assert_array(_take()).is_equal([Intents.PEEK])


func test_mode_change_forgets_pending_holds() -> void:
	_kit.play([["pad", JOY_BUTTON_Y, true]])
	_router.set_mode(InputRouter.Mode.FLIGHT)
	_router.set_mode(InputRouter.Mode.RTS)
	_kit.play([["wait", 900], ["pad", JOY_BUTTON_Y, false]])
	assert_array(_take()).is_empty()


func test_a_listener_may_change_the_mode_from_a_hold() -> void:
	var _c: int = _router.intent.connect(func(_k: StringName, _p: Dictionary) -> void: _router.set_mode(InputRouter.Mode.FLIGHT))
	_kit.play([["pad", JOY_BUTTON_Y, true], ["pad", JOY_BUTTON_X, true], ["wait", 900]])
	assert_array(_take()).is_equal([Intents.QUICK_FLY])
