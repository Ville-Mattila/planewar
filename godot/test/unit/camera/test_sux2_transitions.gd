extends GdUnitTestSuite
## UX-02 (S-UX-2) acceptance "all transitions" (06 s5.4, s13) on the spike rig with a flying Dart: possess,
## release, peek on/off, alert jumps (short, 90 deg, across the pole, near-antipodal, antipodal), home, the
## Tactical <-> Commander snap, reduced motion. Each: duration per camera.json within one frame, exact live
## endpoints, no NaN, no flip, >= 2 m above ground, |P| <= R + a_max. Long hops: the transported-frame
## orientation keeps the horizon level where the 06 world-space slerp tilts it.

const FPS: float = 60.0
const DT: float = 1.0 / FPS

var _flight: Sux2Flight
var _rig: Sux2Rig
var _t: Sux2Tuning


func before_test() -> void:
	_t = Sux2Tuning.load_file()
	_flight = Sux2Flight.new()
	_flight.setup(Terrain.new())
	_rig = Sux2Rig.new()
	_rig.setup(_t, _flight.def.v_cruise, _flight.def.v_dive_max, _flight.ground_radius)
	var dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(30.0), deg_to_rad(20.0), 1.0)
	_flight.spawn(dir, 400.0, Sphere.tangent_frame(dir).x, 110.0)
	_flight.input.thrust = 0.8
	_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, false)
	_rig.start_orbit(dir, 1800.0)
	_frames(30, null)


func _frames(n: int, m: Sux2Metrics) -> void:
	for i: int in n:
		_flight.advance(DT)
		_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, _flight.boosting())
		_rig.update(DT)
		if m != null:
			m.add(_rig.xform, _flight.ground_radius(_rig.xform.origin), DT)


## Runs the active transition to its end; returns frames taken.
func _play(m: Sux2Metrics, _from_pose: Transform3D) -> int:
	var n: int = 0
	while _rig.tr.is_active() and n < 600:
		_frames(1, m)
		n += 1
	return n


## `table_s` is the 06 s5.4 duration; every kind but possess is stretched to the UX-02 turn-rate floor.
func _assert_transition(m: Sux2Metrics, frames: int, table_s: float, label: String) -> void:
	var want: float = table_s
	if _rig.tr.kind != TransitionPlayer.Kind.POSSESS and not _rig.tr.reduced:
		want = maxf(table_s, _rig.tr.turn_floor(_rig.tr.kind, _rig.tr.turn))
	print(m.summary(label) + " frames=%d want_s=%.3f table_s=%.3f turn_deg=%.0f" % [frames, want, table_s, rad_to_deg(_rig.tr.turn)])
	assert_bool(m.ok()).override_failure_message(m.summary(label)).is_true()
	assert_float(_rig.tr.duration).is_equal_approx(want, 1e-4)
	assert_int(absi(frames - roundi(want * FPS))).override_failure_message(label + " duration").is_less_equal(1)
	assert_float(m.min_agl).is_greater_equal(2.0 - 1e-3)
	assert_float(m.max_radius).is_less_equal(Sphere.PLANET_RADIUS + _t.num("orbit", "a_max_m") + 1.0)


func test_possess_release_peek_cycle() -> void:
	var m: Sux2Metrics = Sux2Metrics.new()
	var before: Transform3D = _rig.xform
	_rig.possess()
	_assert_transition(m, _play(m, before), _t.num("transitions", "possess_s"), "possess_from_1800")
	assert_float(_rig.xform.origin.distance_to(_rig.chase.xform.origin)).is_less(0.05)
	_frames(60, m)
	before = _rig.xform
	_rig.peek(true)
	_assert_transition(m, _play(m, before), _t.num("transitions", "peek_s"), "peek_on")
	assert_float(_rig.xform.origin.distance_to(_rig.orbit.pose().origin)).is_less(0.05)
	_frames(60, m)
	before = _rig.xform
	_rig.peek(false)
	_assert_transition(m, _play(m, before), _t.num("transitions", "peek_s"), "peek_off")
	_frames(30, m)
	before = _rig.xform
	_rig.release()
	_assert_transition(m, _play(m, before), _t.num("transitions", "release_s"), "release")
	assert_float(_rig.orbit.altitude()).is_equal_approx(_t.num("orbit", "release_agl_m"), 1.0)
	assert_int(_rig.tier).is_equal(Sux2Rig.Tier.TACTICAL)


func test_possess_from_commander_while_boosting() -> void:
	_rig.snap(6000.0)
	var _p: int = _play(Sux2Metrics.new(), _rig.xform)
	_flight.input.buttons = PilotInput.BOOST
	_frames(5, null)
	var m: Sux2Metrics = Sux2Metrics.new()
	var before: Transform3D = _rig.xform
	_rig.possess()
	_assert_transition(m, _play(m, before), _t.num("transitions", "possess_s"), "possess_from_6000_boost")
	assert_bool(_flight.boosting()).is_true()
	assert_float(_rig.xform.origin.distance_to(_rig.chase.xform.origin)).is_less(0.05)


func test_tactical_commander_snap_both_ways() -> void:
	for alt: float in [6000.0, 900.0, 14000.0, 600.0]:
		var m: Sux2Metrics = Sux2Metrics.new()
		var before: Transform3D = _rig.xform
		_rig.snap(alt)
		_assert_transition(m, _play(m, before), _t.num("transitions", "snap_s"), "snap_to_%d" % int(alt))
		assert_float(_rig.xform.origin.distance_to(_rig.orbit.pose().origin)).is_less(0.05)


func _jump_s(gamma: float) -> float:
	var tr: Dictionary = _t.section("transitions")
	var s: float = Sux2Tuning.as_num(tr, "jump_base_s") + Sux2Tuning.as_num(tr, "jump_per_90deg_s") * gamma / (PI * 0.5)
	return minf(s, Sux2Tuning.as_num(tr, "jump_max_s"))


func _jump_case(target: Vector3, label: String, world: bool) -> Sux2Metrics:
	var m: Sux2Metrics = Sux2Metrics.new()
	_rig.tr.world_slerp = world
	_rig.jump(target)
	var gamma: float = _rig.tr.duration_arc
	var frames: int = 0
	while _rig.tr.is_active() and frames < 600:
		_frames(1, m)
		m.add_horizon(_rig.xform)
		frames += 1
	_assert_transition(m, frames, _jump_s(gamma), label)
	assert_float(_rig.xform.origin.distance_to(_rig.orbit.pose().origin)).is_less(0.05)
	return m


func test_alert_jumps_short_long_polar_and_antipodal() -> void:
	var here: Vector3 = _rig.orbit.d_f
	var east: Vector3 = Sphere.tangent_frame(here).x
	var cases: Dictionary = {
		"jump_10deg": here.rotated(here.cross(east).normalized(), deg_to_rad(10.0)),
		"jump_90deg": here.rotated(here.cross(east).normalized(), deg_to_rad(90.0)),
		"jump_over_pole": Sphere.from_lat_lon(deg_to_rad(80.0), deg_to_rad(200.0), 1.0),
		"jump_179deg": here.rotated(here.cross(east).normalized(), deg_to_rad(179.0)),
		"jump_antipodal": -here,
	}
	for label: String in cases:
		before_test()
		var target: Vector3 = cases[label]
		var _m: Sux2Metrics = _jump_case(target, label, false)


func test_transported_orientation_keeps_the_horizon_level_on_long_hops() -> void:
	var here: Vector3 = _rig.orbit.d_f
	var target: Vector3 = here.rotated(Sphere.tangent_frame(here).y, deg_to_rad(100.0))
	var carried: Sux2Metrics = _jump_case(target, "hop_100deg_transported", false)
	before_test()
	var world: Sux2Metrics = _jump_case(target, "hop_100deg_world_slerp", true)
	assert_float(carried.max_horizon_roll_deg).is_less(3.0)
	assert_float(world.max_horizon_roll_deg).is_greater(carried.max_horizon_roll_deg)


func test_home_from_far_away() -> void:
	var core: Vector3 = Sphere.from_lat_lon(deg_to_rad(-40.0), deg_to_rad(150.0), 1.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var before: Transform3D = _rig.xform
	_rig.home(core)
	var frames: int = _play(m, before)
	_assert_transition(m, frames, _jump_s(_rig.tr.duration_arc), "home")
	assert_float(_rig.orbit.altitude()).is_equal_approx(_t.num("orbit", "home_altitude_m"), 1.0)
	assert_float(_rig.orbit.h.distance_to(OrbitMath.north_heading(core))).is_less(1e-3)


func test_reduced_motion_cuts_at_the_midpoint_under_a_fade() -> void:
	_rig.set_reduced_motion(true)
	var want: float = _t.num("transitions", "reduced_motion_s")
	var black: float = _t.num("transitions", "reduced_motion_black")
	for step: int in 4:
		var before: Transform3D = _rig.xform
		match step:
			0: _rig.possess()
			1: _rig.peek(true)
			2: _rig.peek(false)
			3: _rig.release()
		var frames: int = 0
		var max_fade: float = 0.0
		var cuts: int = 0
		var prev: Vector3 = before.origin
		while _rig.tr.is_active() and frames < 600:
			_frames(1, null)
			max_fade = maxf(max_fade, _rig.fade)
			if _rig.xform.origin.distance_to(prev) > 20.0:
				cuts += 1
			prev = _rig.xform.origin
			frames += 1
		assert_int(absi(frames - roundi(want * FPS))).is_less_equal(1)
		assert_float(max_fade).is_between(black - 0.07, black + 1e-6)
		assert_int(cuts).is_less_equal(1)
		assert_float(_rig.fade).is_equal(0.0)


func test_transition_endpoints_are_exact_for_every_kind() -> void:
	var a_dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(10.0), deg_to_rad(5.0), 1.0)
	var b_dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(-20.0), deg_to_rad(70.0), 1.0)
	var a: Transform3D = OrbitMath.pose(a_dir, OrbitMath.north_heading(a_dir), Sphere.PLANET_RADIUS, 900.0, deg_to_rad(45.0))
	var b: Transform3D = OrbitMath.pose(b_dir, Sphere.tangent_frame(b_dir).x, Sphere.PLANET_RADIUS, 40.0, deg_to_rad(30.0))
	for k: TransitionPlayer.Kind in [TransitionPlayer.Kind.POSSESS, TransitionPlayer.Kind.RELEASE, TransitionPlayer.Kind.PEEK_ON,
			TransitionPlayer.Kind.PEEK_OFF, TransitionPlayer.Kind.JUMP, TransitionPlayer.Kind.SNAP]:
		var tr: TransitionPlayer = TransitionPlayer.new(CameraTuning.from_dict(_t.data))
		tr.start(k, a, b)
		tr.step(0.0, a, b, 70.0, 60.0)
		assert_float(tr.xform.origin.distance_to(a.origin)).is_less(1e-2)
		assert_float(tr.xform.basis.get_rotation_quaternion().angle_to(a.basis.get_rotation_quaternion())).is_less(1e-4)
		assert_float(tr.fov).is_equal_approx(70.0, 1e-4)
		tr.step(tr.duration, a, b, 70.0, 60.0)
		assert_bool(tr.is_active()).is_false()
		assert_float(tr.xform.origin.distance_to(b.origin)).is_less(1e-2)
		assert_float(tr.xform.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion())).is_less(1e-4)
		assert_float(tr.near).is_equal_approx(CamMath.near_plane(40.0), 1e-3)


func test_possess_against_the_view_heading_is_the_01_fixed_case() -> void:
	# The orbit looks opposite the ship's heading: possess must turn ~180 deg in 01's fixed 0.5 s. No flip and
	# no NaN; the fast-frame count is reported for the owner / Architect (PR question), not asserted.
	_rig.orbit.set_focus(_rig.orbit.d_f, -CamMath.perp(_flight.fwd, _rig.orbit.d_f).normalized(), 900.0)
	_frames(20, null)
	var m: Sux2Metrics = Sux2Metrics.new()
	_rig.possess()
	var frames: int = _play(m, _rig.xform)
	print(m.summary("possess_reversed_heading") + " frames=%d turn_deg=%.0f" % [frames, rad_to_deg(_rig.tr.turn)])
	assert_int(m.nan_frames).is_equal(0)
	assert_int(m.flips).is_equal(0)
	assert_int(absi(frames - roundi(_t.num("transitions", "possess_s") * FPS))).is_less_equal(1)


func test_possess_turn_floor_flag_stretches_a_reversed_possess_within_the_cap() -> void:
	# R0 A-177 A/B switch (camera.json transitions.possess_turn_floor): with the flag on, a ~180 deg possess takes
	# the turn-rate floor clamped to possess_max_s, has no frame over 600 deg/s and ends exactly on the chase pose.
	_rig.tr.possess_turn_floor = true
	_rig.orbit.set_focus(_rig.orbit.d_f, -CamMath.perp(_flight.fwd, _rig.orbit.d_f).normalized(), 900.0)
	_frames(20, null)
	var m: Sux2Metrics = Sux2Metrics.new()
	var before: Transform3D = _rig.xform
	_rig.possess()
	var cap: float = _t.num("transitions", "possess_max_s")
	assert_float(rad_to_deg(_rig.tr.turn)).is_greater(170.0)
	assert_float(_rig.tr.duration).is_equal_approx(minf(_rig.tr.turn_floor(TransitionPlayer.Kind.POSSESS, _rig.tr.turn), cap), 1e-4)
	assert_float(_rig.tr.duration).is_less_equal(cap)
	assert_float(_rig.tr.duration).is_greater(_t.num("transitions", "possess_s"))
	var frames: int = _play(m, before)
	print(m.summary("possess_reversed_turn_floor") + " frames=%d T=%.3f turn_deg=%.0f" % [frames, _rig.tr.duration, rad_to_deg(_rig.tr.turn)])
	assert_int(frames).is_less_equal(roundi(cap * FPS) + 1)
	assert_bool(m.ok()).override_failure_message(m.summary("possess_reversed_turn_floor")).is_true()
	assert_int(m.fast_frames).is_equal(0)
	assert_float(_rig.xform.origin.distance_to(_rig.chase.xform.origin)).is_less(0.05)
	assert_float(_rig.xform.basis.get_rotation_quaternion().angle_to(_rig.chase.xform.basis.get_rotation_quaternion())).is_less(1e-3)


## NORTH_UP sweep over the Noon Pole (1 deg per frame, NORTH_UP suspended after it, heading ~south), then home
## to a point 10 deg further on: north up is a ~180 deg turn of the view. Returns the home move's metrics.
func _home_after_pole(floor_on: bool) -> Sux2Metrics:
	_rig.tr.turn_floor_on = floor_on
	var lon: float = deg_to_rad(20.0)
	var start: Vector3 = Sphere.from_lat_lon(deg_to_rad(80.0), lon, 1.0)
	_rig.start_orbit(start, 1800.0)
	_rig.orbit.set_heading_mode(OrbitController.HeadingMode.NORTH_UP)
	var axis: Vector3 = start.cross(Sphere.POLE_AXIS).normalized()
	var d: Vector3 = start
	for i: int in 20:
		var nd: Vector3 = d.rotated(axis, deg_to_rad(1.0)).normalized()
		_rig.orbit.set_focus(nd, OrbitMath.transport_heading(_rig.orbit.h, d, nd), 1800.0)
		_frames(1, null)
		d = nd
	assert_bool(_rig.orbit.is_north_suspended()).is_true()
	var m: Sux2Metrics = Sux2Metrics.new()
	_rig.home(d.rotated(axis, deg_to_rad(10.0)).normalized())
	var frames: int = _play(m, _rig.xform)
	print(m.summary("home_after_pole floor=%s" % floor_on) + " frames=%d T=%.3f turn_deg=%.0f" % [
		frames, _rig.tr.duration, rad_to_deg(_rig.tr.turn)])
	return m


func test_turn_rate_floor_stretches_home_after_a_pole_crossing() -> void:
	# camera.json transitions.turn_rate_max_dps: the 06 s5.4 table times this jump by its 10 deg arc (0.43 s); the
	# floor stretches it so the peak orientation rate stays near 540 deg/s (moving endpoints add a few deg/s).
	var m: Sux2Metrics = _home_after_pole(true)
	assert_float(rad_to_deg(_rig.tr.turn)).is_greater(170.0)
	assert_float(_rig.tr.duration).is_greater(_jump_s(_rig.tr.duration_arc) + 0.2)
	assert_bool(m.ok()).override_failure_message(m.summary("home_after_pole")).is_true()
	assert_float(m.max_rot_dps).is_less(600.0)


func test_control_table_duration_whip_pans_home_after_a_pole_crossing() -> void:
	# Control: with the floor off the same home takes the table duration and whip-pans past 600 deg/s.
	var m: Sux2Metrics = _home_after_pole(false)
	assert_float(_rig.tr.duration).is_equal_approx(_jump_s(_rig.tr.duration_arc), 1e-4)
	assert_int(m.flips).is_equal(0)
	assert_int(m.fast_frames).is_greater(0)
