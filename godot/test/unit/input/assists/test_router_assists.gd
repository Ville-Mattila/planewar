extends GdUnitTestSuite
## Unit tests for the InputRouter assist hook (UX-07): the stack runs after the sampler in flight modes only.

var _router: InputRouter
var _last: PilotInput


func before_test() -> void:
	_router = auto_free(InputRouter.new()) as InputRouter
	_last = null
	_router.pilot_input.connect(func(p: PilotInput) -> void: _last = p)
	_router.sampler = func() -> PilotInput: return AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2)


func test_no_profile_leaves_the_raw_sample_alone() -> void:
	_router.set_mode(InputRouter.Mode.FLIGHT)
	var _e: bool = _router.emit_tick()
	assert_int(_last.buttons).is_equal(PilotInput.FIRE2)


func test_profile_and_context_run_the_stack() -> void:
	var p: AssistProfile = AssistProfile.new()
	p.bomb_release = true
	_router.set_assist_profile(p)
	var c: AssistContext = AssistKit.ctx()
	c.secondary_is_bomb = true
	_router.set_assist_context(c)
	_router.set_mode(InputRouter.Mode.FLIGHT)
	var _e: bool = _router.emit_tick()
	assert_int(_last.buttons & PilotInput.FIRE2).is_equal(0)


func test_ground_mode_never_runs_the_stack() -> void:
	var p: AssistProfile = AssistProfile.new()
	p.bomb_release = true
	_router.set_assist_profile(p)
	_router.set_assist_context(AssistKit.ctx())
	_router.set_mode(InputRouter.Mode.GROUND)
	_router.ground_mapper.pad_poller = func() -> PadState: return PadState.new()
	var _e: bool = _router.emit_tick()
	assert_object(_last).is_not_null()


func test_peek_levels_the_ship_through_the_stack() -> void:
	var p: AssistProfile = AssistKit.profile(AssistProfile.Tier.FULL)
	_router.set_assist_profile(p)
	_router.set_assist_context(AssistKit.ctx(deg_to_rad(40.0)))
	_router.set_mode(InputRouter.Mode.PEEK)
	for i: int in 10:
		var _e: bool = _router.emit_tick()
	assert_float(_last.roll).is_less(0.0)


func test_profile_invert_pitch_reaches_the_mappers() -> void:
	var p: AssistProfile = AssistProfile.new()
	p.invert_pitch = true
	_router.set_assist_profile(p)
	assert_bool(_router.kbm_mapper.invert_pitch).is_true()
	assert_bool(_router.gamepad_mapper.invert_pitch).is_true()
	assert_bool(_router.touch_mapper.invert_pitch).is_true()


func test_kbm_mapper_exposes_mouse_and_keys_for_mouse_aim() -> void:
	var m: KbmFlightMapper = KbmFlightMapper.new()
	var st: KbmState = KbmState.new()
	st.mouse_delta = Vector2(12.0, -3.0)
	st.d = true
	st.q = true
	var _o: PilotInput = m.map(st, 1.0 / 30.0)
	assert_vector(m.last_mouse_px).is_equal(Vector2(12.0, -3.0))
	assert_float(m.last_roll_key).is_equal(1.0)
	assert_float(m.last_yaw_key).is_equal(1.0)


func test_turret_runs_only_the_button_gates() -> void:
	var p: AssistProfile = AssistProfile.build(InputClass.Kind.TOUCH, InputClass.Kind.TOUCH, true, {})
	_router.set_assist_profile(p)
	var c: AssistContext = AssistKit.ctx(deg_to_rad(40.0))
	c.secondary_is_bomb = true
	c.targets_pos = PackedVector3Array([c.pos + Vector3(30.0, 0.0, -400.0)])
	c.targets_vel = PackedVector3Array([Vector3.ZERO])
	_router.set_assist_context(c)
	_router.sampler = func() -> PilotInput: return AssistKit.raw(0.0, 0.0, 0.0, 0.6, PilotInput.FIRE1 | PilotInput.FIRE2)
	_router.set_mode(InputRouter.Mode.TURRET)
	for i: int in 30:   # 1 s neutral: ARCADE, auto-level, cruise, auto-throttle and aim assist would all act on a ship
		var _e: bool = _router.emit_tick()
	assert_float(_last.pitch).is_equal(0.0)
	assert_float(_last.yaw).is_equal(0.0)
	assert_float(_last.roll).is_equal(0.0)
	assert_float(_last.thrust).is_equal(0.6)
	assert_int(_last.buttons).is_equal(PilotInput.FIRE1)   # bomb gate: no prediction, FIRE2 withheld
