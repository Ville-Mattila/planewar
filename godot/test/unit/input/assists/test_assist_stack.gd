extends GdUnitTestSuite
## Unit tests for assists/assist_stack.gd: ordering, engagement timing, thrust ownership, bomb release (06 s2.3, s3.6).

const DT: float = 1.0 / 30.0

var _st: AssistState


func before_test() -> void:
	_st = AssistState.new()


func _profile(level: bool, throttle: bool, cruise: bool, bomb: bool, steer: int = AssistProfile.Steer.DIRECT) -> AssistProfile:
	var p: AssistProfile = AssistProfile.new()
	p.tier = AssistProfile.Tier.FULL
	p.steer = steer as AssistProfile.Steer
	p.auto_level = level
	p.auto_throttle = throttle
	p.cruise = cruise
	p.bomb_release = bomb
	p.auto_dock = true
	return p


func test_invalid_context_writes_no_axis_or_thrust_but_gates_buttons() -> void:
	var raw: PilotInput = AssistKit.raw(0.3, 0.2, 0.1, 0.7, PilotInput.FIRE2 | PilotInput.DOCK | PilotInput.FIRE1)
	var p: AssistProfile = _profile(true, true, true, true, AssistProfile.Steer.ARCADE)
	p.auto_dock = false
	var out: PilotInput = AssistStack.apply(raw, AssistContext.new(), p, _st, DT)
	assert_object(out).is_same(raw)
	assert_float(out.pitch).is_equal(0.3)
	assert_float(out.yaw).is_equal(0.2)
	assert_float(out.roll).is_equal(0.1)
	assert_float(out.thrust).is_equal(0.7)
	assert_int(out.buttons).is_equal(PilotInput.FIRE1)   # FIRE2 fails closed, DOCK stripped


func test_invalid_context_keeps_buttons_when_gates_are_off() -> void:
	var p: AssistProfile = _profile(false, false, false, false)
	var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2 | PilotInput.DOCK), AssistContext.new(), p, _st, DT)
	assert_int(out.buttons).is_equal(PilotInput.FIRE2 | PilotInput.DOCK)


func test_rocket_secondary_passes_at_full_tier() -> void:
	var c: AssistContext = AssistKit.ctx()
	c.secondary_is_bomb = false
	var p: AssistProfile = _profile(false, false, false, true)
	for i: int in 5:
		c.bomb_hit_predicted = (i % 2) == 0
		var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2), c, p, _st, DT)
		assert_int(out.buttons & PilotInput.FIRE2).is_equal(PilotInput.FIRE2)


func test_mouse_aim_off_aim_is_not_neutral_so_auto_level_waits() -> void:
	var c: AssistContext = AssistKit.ctx()
	var p: AssistProfile = _profile(true, false, false, false, AssistProfile.Steer.MOUSE_AIM)
	_st.aim = Vector3(sin(deg_to_rad(-40.0)), 0.0, -cos(deg_to_rad(40.0)))   # 40 deg left of the nose
	var aim: Vector3 = _st.aim
	var out: PilotInput = null
	for i: int in 30:   # 1 s, mouse still
		out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_vector(_st.aim).is_equal_approx(aim, Vector3(0.001, 0.001, 0.001))
	assert_float(out.yaw).is_greater(0.0)   # still turning left toward the aim
	_st.aim = Vector3(sin(deg_to_rad(-5.0)), 0.0, -cos(deg_to_rad(5.0)))   # within 8 deg: on aim
	for i: int in 9:
		out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_vector(_st.aim).is_equal(Vector3.ZERO)   # auto-level engaged and re-captured the nose
	assert_float(out.roll).is_equal(0.0)


func test_only_auto_throttle_and_cruise_touch_thrust() -> void:
	var c: AssistContext = AssistKit.ctx(deg_to_rad(50.0))
	var p: AssistProfile = _profile(true, false, false, true, AssistProfile.Steer.ARCADE)
	p.aim_assist_deg = 6.0
	p.aim_assist_k = 0.4
	c.targets_pos = PackedVector3Array([c.pos + Vector3(30.0, 0.0, -400.0)])
	c.targets_vel = PackedVector3Array([Vector3.ZERO])
	for i: int in 20:
		var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.7, PilotInput.FIRE1 | PilotInput.FIRE2), c, p, _st, DT)
		assert_float(out.thrust).is_equal(0.7)


func test_auto_throttle_owns_thrust_when_on() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 100.0)
	var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 1.0), c, _profile(false, true, false, false), _st, DT)
	assert_float(out.thrust).is_equal_approx(10.0 / 15.0, 0.0001)


func test_auto_level_waits_025_s_and_releases_instantly() -> void:
	var c: AssistContext = AssistKit.ctx(deg_to_rad(30.0))
	var p: AssistProfile = _profile(true, false, false, false)
	var out: PilotInput = null
	for i: int in 7:   # 7 / 30 = 0.233 s: not yet
		out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
		assert_float(out.roll).is_equal(0.0)
	out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)   # 0.267 s
	assert_float(out.roll).is_less(0.0)
	out = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.5), c, p, _st, DT)
	assert_float(out.roll).is_equal(0.5)
	out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)   # the delay starts over
	assert_float(out.roll).is_equal(0.0)


func test_auto_level_off_never_engages() -> void:
	var c: AssistContext = AssistKit.ctx(deg_to_rad(30.0))
	var p: AssistProfile = _profile(false, false, false, false)
	for i: int in 30:
		assert_float(AssistStack.apply(AssistKit.raw(), c, p, _st, DT).roll).is_equal(0.0)


func test_bomb_release_fires_on_first_predicted_tick_and_never_otherwise() -> void:
	var c: AssistContext = AssistKit.ctx()
	c.secondary_is_bomb = true
	var p: AssistProfile = _profile(false, false, false, true)
	for i: int in 10:   # FIRE2 held, no predicted hit: never leaves
		c.bomb_hit_predicted = false
		var held: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2), c, p, _st, DT)
		assert_int(held.buttons & PilotInput.FIRE2).is_equal(0)
	c.bomb_hit_predicted = true
	var fired: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2), c, p, _st, DT)
	assert_int(fired.buttons & PilotInput.FIRE2).is_equal(PilotInput.FIRE2)
	var idle: PilotInput = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)   # predicted but not held
	assert_int(idle.buttons & PilotInput.FIRE2).is_equal(0)
	c.bomb_hit_predicted = false
	var after: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2), c, p, _st, DT)
	assert_int(after.buttons & PilotInput.FIRE2).is_equal(0)


func test_bomb_release_off_passes_fire2_through() -> void:
	var c: AssistContext = AssistKit.ctx()
	var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2), c, _profile(false, false, false, false), _st, DT)
	assert_int(out.buttons & PilotInput.FIRE2).is_equal(PilotInput.FIRE2)


func test_bomb_release_changes_nothing_else() -> void:
	var c: AssistContext = AssistKit.ctx()
	c.secondary_is_bomb = true
	var p: AssistProfile = _profile(false, false, false, true)
	var raw: PilotInput = AssistKit.raw(0.2, -0.1, 0.3, 0.4, PilotInput.FIRE2 | PilotInput.BOOST | PilotInput.FIRE1)
	var out: PilotInput = AssistStack.apply(raw, c, p, _st, DT)
	assert_float(out.pitch).is_equal(0.2)
	assert_float(out.yaw).is_equal(-0.1)
	assert_float(out.roll).is_equal(0.3)
	assert_float(out.thrust).is_equal(0.4)
	assert_int(out.buttons).is_equal(PilotInput.BOOST | PilotInput.FIRE1)


func test_dock_bit_needs_auto_dock() -> void:
	var c: AssistContext = AssistKit.ctx()
	var p: AssistProfile = _profile(false, false, false, false)
	assert_int(AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.DOCK), c, p, _st, DT).buttons).is_equal(PilotInput.DOCK)
	p.auto_dock = false
	assert_int(AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.DOCK), c, p, _st, DT).buttons).is_equal(0)


func test_arcade_runs_through_the_stack() -> void:
	var c: AssistContext = AssistKit.ctx()
	var p: AssistProfile = _profile(false, false, false, false, AssistProfile.Steer.ARCADE)
	var out: PilotInput = AssistStack.apply(AssistKit.raw(0.0, 0.0, 1.0), c, p, _st, DT)
	assert_float(out.roll).is_equal(1.0)
	assert_float(out.yaw).is_equal_approx(-0.3, 0.0001)


func test_mouse_aim_runs_through_the_stack() -> void:
	var c: AssistContext = AssistKit.ctx()
	var p: AssistProfile = _profile(false, false, false, false, AssistProfile.Steer.MOUSE_AIM)
	_st.mouse_px = Vector2(100.0, 0.0)
	var out: PilotInput = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_float(out.yaw).is_less(0.0)   # aim moved right of the nose
	_st.mouse_px = Vector2.ZERO
	_st.roll_key = 1.0
	out = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_float(out.roll).is_equal(1.0)


func test_cruise_engages_after_delay_and_drops_on_input() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 100.0)
	var p: AssistProfile = _profile(false, false, true, false)
	for i: int in 9:
		var _o: PilotInput = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_bool(_st.cruise_on).is_true()
	var out: PilotInput = AssistStack.apply(AssistKit.raw(0.5), c, p, _st, DT)
	assert_bool(_st.cruise_on).is_false()
	assert_float(out.pitch).is_equal(0.5)


func test_cruise_holds_captured_speed_when_auto_throttle_is_off() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 100.0)
	var p: AssistProfile = _profile(false, false, true, false)
	for i: int in 9:
		var _o: PilotInput = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	c.vel = -c.basis.z * 85.0   # fell 15 m/s below the captured speed
	var out: PilotInput = AssistStack.apply(AssistKit.raw(), c, p, _st, DT)
	assert_float(out.thrust).is_equal(1.0)


func test_peek_neutral_input_levels_on_full_and_flies_straight_on_raw() -> void:
	var c: AssistContext = AssistKit.ctx(deg_to_rad(40.0))
	var full: AssistProfile = AssistKit.profile(AssistProfile.Tier.FULL)
	var raw_p: AssistProfile = AssistKit.profile(AssistProfile.Tier.RAW)
	var st2: AssistState = AssistState.new()
	var lv: PilotInput = null
	var fl: PilotInput = null
	for i: int in 10:
		lv = AssistStack.apply(AssistKit.raw(), c, full, _st, DT)
		fl = AssistStack.apply(AssistKit.raw(), c, raw_p, st2, DT)
	assert_float(lv.roll).is_less(0.0)
	assert_float(fl.roll).is_equal(0.0)


func test_dock_bit_kept_by_hook_available_on_a_raw_profile() -> void:
	var c: AssistContext = AssistKit.ctx()
	var p: AssistProfile = _profile(false, false, false, false)
	p.auto_dock = false
	c.hook_available = true
	assert_int(AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.DOCK), c, p, _st, DT).buttons).is_equal(PilotInput.DOCK)
	c.hook_available = false
	assert_int(AssistStack.apply(AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.DOCK), c, p, _st, DT).buttons).is_equal(0)
