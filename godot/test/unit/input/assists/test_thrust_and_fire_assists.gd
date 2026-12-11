extends GdUnitTestSuite
## Unit tests for AutoThrottle, BombRelease, AimAssist, AutoLevel, CruiseAssist (06 s3.6).


func test_auto_throttle_closes_the_speed_gap() -> void:
	var out: PilotInput = PilotInput.new()
	AutoThrottle.apply(1.0, 100.0, 110.0, 15.0, 25.0, out)   # v* 110, v 100: 10 / 15
	assert_float(out.thrust).is_equal_approx(10.0 / 15.0, 0.0001)
	AutoThrottle.apply(1.0, 60.0, 110.0, 15.0, 25.0, out)
	assert_float(out.thrust).is_equal(1.0)
	AutoThrottle.apply(0.5, 80.0, 110.0, 15.0, 25.0, out)   # v* 55, overspeed 25: not > 25
	assert_float(out.thrust).is_equal(0.0)
	assert_int(out.buttons & PilotInput.BRAKE).is_equal(0)


func test_auto_throttle_brakes_on_large_overspeed() -> void:
	var out: PilotInput = PilotInput.new()
	AutoThrottle.apply(0.0, 30.0, 110.0, 15.0, 25.0, out)
	assert_int(out.buttons & PilotInput.BRAKE).is_equal(PilotInput.BRAKE)


func test_auto_throttle_held_brake_overrides_thrust() -> void:
	var out: PilotInput = PilotInput.new()
	out.buttons = PilotInput.BRAKE
	AutoThrottle.apply(1.0, 10.0, 110.0, 15.0, 25.0, out)
	assert_float(out.thrust).is_equal(0.0)
	assert_int(out.buttons & PilotInput.BRAKE).is_equal(PilotInput.BRAKE)


func test_bomb_release_withholds_fire2_until_predicted() -> void:
	var out: PilotInput = AssistKit.raw(0.0, 0.0, 0.0, 0.0, PilotInput.FIRE2 | PilotInput.FIRE1)
	BombRelease.apply(false, out)
	assert_int(out.buttons).is_equal(PilotInput.FIRE1)
	out.buttons = PilotInput.FIRE2
	BombRelease.apply(true, out)
	assert_int(out.buttons).is_equal(PilotInput.FIRE2)


func test_bomb_release_never_adds_fire2() -> void:
	var out: PilotInput = AssistKit.raw()
	BombRelease.apply(true, out)
	assert_int(out.buttons).is_equal(0)


func _aim(deg: float, k: float) -> AssistProfile:
	var p: AssistProfile = AssistProfile.build(-1, InputClass.Kind.GAMEPAD, false, {})
	p.aim_assist_deg = deg
	p.aim_assist_k = k
	return p


func _trim0() -> AssistProfile:
	var p: AssistProfile = AssistProfile.build(-1, InputClass.Kind.GAMEPAD, false, {})
	p.theta_trim_deg = 0.0
	return p


func _ctx_with_target(pos: Vector3, vel: Vector3 = Vector3.ZERO) -> AssistContext:
	var c: AssistContext = AssistKit.ctx(0.0, 0.0)
	c.targets_pos = PackedVector3Array([c.pos + pos])
	c.targets_vel = PackedVector3Array([vel])
	return c


func test_aim_assist_pulls_toward_a_target_inside_the_cone() -> void:
	var c: AssistContext = _ctx_with_target(Vector3(30.0, 0.0, -400.0))   # 4.3 deg right
	var out: PilotInput = PilotInput.new()
	AimAssist.apply(c, _aim(6.0, 0.4), 0.0, out)
	assert_float(out.yaw).is_less(0.0)
	assert_float(out.pitch).is_equal_approx(0.0, 0.0001)
	assert_float(out.yaw).is_equal_approx(-0.4 * atan(30.0 / 400.0) / deg_to_rad(6.0), 0.002)
	assert_float(out.thrust).is_equal(0.0)
	assert_int(out.buttons).is_equal(0)


func test_aim_assist_ignores_outside_cone_and_range() -> void:
	var out: PilotInput = PilotInput.new()
	AimAssist.apply(_ctx_with_target(Vector3(100.0, 0.0, -400.0)), _aim(6.0, 0.4), 0.0, out)   # 14 deg
	assert_float(out.yaw).is_equal(0.0)
	AimAssist.apply(_ctx_with_target(Vector3(0.0, 0.0, -900.0)), _aim(6.0, 0.4), 0.0, out)   # > 800 m
	assert_float(out.pitch).is_equal(0.0)


func test_aim_assist_window_is_fire_plus_half_a_second() -> void:
	var c: AssistContext = _ctx_with_target(Vector3(30.0, 0.0, -400.0))
	var out: PilotInput = PilotInput.new()
	AimAssist.apply(c, _aim(6.0, 0.4), 0.5, out)
	assert_float(out.yaw).is_less(0.0)
	out = PilotInput.new()
	AimAssist.apply(c, _aim(6.0, 0.4), 0.51, out)
	assert_float(out.yaw).is_equal(0.0)


func test_aim_assist_does_not_fight_strong_opposing_input() -> void:
	var c: AssistContext = _ctx_with_target(Vector3(30.0, 0.0, -400.0))
	var out: PilotInput = AssistKit.raw(0.0, 0.8)   # stick says nose left; assist wants right
	AimAssist.apply(c, _aim(6.0, 0.4), 0.0, out)
	assert_float(out.yaw).is_equal(0.8)
	out = AssistKit.raw(0.0, 0.4)   # weak opposing input is still corrected
	AimAssist.apply(c, _aim(6.0, 0.4), 0.0, out)
	assert_float(out.yaw).is_less(0.4)


func test_aim_assist_picks_the_smallest_error() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 0.0)
	c.targets_pos = PackedVector3Array([c.pos + Vector3(30.0, 0.0, -400.0), c.pos + Vector3(-10.0, 0.0, -400.0)])
	c.targets_vel = PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
	var p: Vector3 = AimAssist.pick(c, deg_to_rad(6.0), 800.0)
	assert_float(p.y).is_greater(0.0)   # the left one wins: yaw + is nose left


func test_aim_assist_off_below_standard() -> void:
	var out: PilotInput = PilotInput.new()
	AimAssist.apply(_ctx_with_target(Vector3(30.0, 0.0, -400.0)), _aim(0.0, 0.0), 0.0, out)
	assert_float(out.yaw).is_equal(0.0)


func test_auto_level_from_60_degree_bank_within_3_seconds() -> void:
	var b: Basis = Basis(Vector3(0.0, 0.0, -1.0), deg_to_rad(60.0))
	var rate: float = deg_to_rad(180.0)   # roll_rate_dps of the Dart class
	var dt: float = 1.0 / 30.0
	var trim: float = deg_to_rad(4.0)
	var settled: int = -1
	for i: int in 90:
		var phi: float = AssistMath.bank_angle(b, Vector3.UP)
		var out: PilotInput = PilotInput.new()
		AutoLevel.apply(phi, AssistMath.pitch_angle(b, Vector3.UP), 0.0, trim, out)
		b = Basis(-b.z, out.roll * rate * dt) * b
		if settled < 0 and absf(AssistMath.bank_angle(b, Vector3.UP)) < deg_to_rad(2.0):
			settled = i
	assert_int(settled).is_greater_equal(0)
	assert_float(float(settled) * dt).is_less(3.0)


func test_auto_level_pitch_law() -> void:
	var out: PilotInput = PilotInput.new()
	AutoLevel.apply(0.0, 0.0, 0.0, deg_to_rad(4.0), out)
	assert_float(out.pitch).is_equal_approx(deg_to_rad(4.0) / deg_to_rad(30.0), 0.0001)
	AutoLevel.apply(0.0, 0.0, 100.0, 0.0, out)   # climbing hard: clamp -0.6
	assert_float(out.pitch).is_equal(-0.6)
	AutoLevel.apply(deg_to_rad(15.0), 0.0, 0.0, 0.0, out)
	assert_float(out.roll).is_equal_approx(-0.5, 0.0001)


func test_cruise_captures_and_holds_heading_and_altitude() -> void:
	var st: AssistState = AssistState.new()
	var c: AssistContext = AssistKit.ctx()
	CruiseAssist.capture(st, c)
	assert_bool(st.cruise_on).is_true()
	assert_bool(st.cruise_use_agl).is_true()   # 100 m AGL < 300
	assert_float(st.cruise_speed_hold).is_equal_approx(100.0, 0.001)
	var out: PilotInput = PilotInput.new()
	CruiseAssist.apply(st, c, _trim0(), out)
	assert_float(out.roll).is_equal_approx(0.0, 0.0001)
	assert_float(out.yaw).is_equal_approx(0.0, 0.0001)
	assert_float(out.pitch).is_equal_approx(0.0, 0.0001)


func test_cruise_turns_back_toward_the_captured_heading() -> void:
	var st: AssistState = AssistState.new()
	CruiseAssist.capture(st, AssistKit.ctx())
	var c: AssistContext = AssistKit.ctx()
	c.basis = Basis(Vector3.UP, deg_to_rad(-10.0)) * c.basis   # nose now 10 deg right of the target
	var out: PilotInput = PilotInput.new()
	CruiseAssist.apply(st, c, _trim0(), out)
	assert_float(out.roll).is_less(0.0)   # bank left
	assert_float(out.yaw).is_greater(0.0)


func test_cruise_climbs_when_below_the_captured_altitude() -> void:
	var st: AssistState = AssistState.new()
	CruiseAssist.capture(st, AssistKit.ctx())
	var c: AssistContext = AssistKit.ctx()
	c.agl = 60.0
	var out: PilotInput = PilotInput.new()
	CruiseAssist.apply(st, c, _trim0(), out)
	assert_float(out.pitch).is_greater(0.0)


func test_cruise_datum_mode_above_300_m_agl() -> void:
	var st: AssistState = AssistState.new()
	var c: AssistContext = AssistKit.ctx()
	c.agl = 500.0
	CruiseAssist.capture(st, c)
	assert_bool(st.cruise_use_agl).is_false()
	assert_float(st.cruise_alt).is_equal_approx(AssistKit.R, 0.001)
