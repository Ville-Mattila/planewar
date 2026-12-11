extends GdUnitTestSuite
## UX-14 TransitionPlayer driven by the spike rig with a flying Dart (R0 A-177): a compass tap during a snap at a
## 180 deg heading error keeps the combined orientation rate <= 600 deg/s; a rejected possess plays the reverse
## back to the orbit pose; input is never gated on the end of a transition (01 s4.4).

const DT: float = 1.0 / 60.0

var _flight: Sux2Flight
var _rig: Sux2Rig
var _t: Sux2Tuning
var _dir: Vector3


func before_test() -> void:
	_t = Sux2Tuning.load_file()
	_flight = Sux2Flight.new()
	_flight.setup(Terrain.new())
	_rig = Sux2Rig.new()
	_rig.setup(_t, _flight.def.v_cruise, _flight.def.v_dive_max, _flight.ground_radius)
	_dir = Sphere.from_lat_lon(deg_to_rad(30.0), deg_to_rad(20.0), 1.0)
	_flight.spawn(_dir, 400.0, Sphere.tangent_frame(_dir).x, 110.0)
	_flight.input.thrust = 0.8
	_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, false)
	_rig.start_orbit(_dir, 1800.0)
	_frames(30, null)


func _frames(n: int, m: Sux2Metrics) -> void:
	for i: int in n:
		_flight.advance(DT)
		_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, _flight.boosting())
		_rig.update(DT)
		if m != null:
			m.add(_rig.xform, _flight.ground_radius(_rig.xform.origin), DT)


func _play(m: Sux2Metrics) -> int:
	var n: int = 0
	while _rig.tr.is_active() and n < 600:
		_frames(1, m)
		n += 1
	return n


func _compass_during_snap(limit_on: bool, delay: int, alt: float) -> Sux2Metrics:
	before_test()
	_rig.tr.rate_limit_on = limit_on
	_rig.orbit.set_focus(_dir, -OrbitMath.north_heading(_dir), 1800.0)
	_frames(20, null)
	assert_float(rad_to_deg(OrbitMath.heading_error(_rig.orbit.h, OrbitMath.north_heading(_dir), _dir))).is_greater(170.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	_rig.snap(alt)
	_frames(delay, m)
	_rig.orbit.compass_tap(_dir)
	var frames: int = _play(m)
	assert_int(frames).is_less(46)   # snap 0.35 s + the rest of the 0.4 s compass slew
	_frames(40, m)   # the 0.4 s compass slew outlasts the 0.35 s snap
	assert_float(_rig.xform.basis.get_rotation_quaternion().angle_to(_rig.orbit.pose().basis.get_rotation_quaternion())).is_less(1e-3)
	assert_float(_rig.orbit.h.distance_to(OrbitMath.north_heading(_dir))).is_less(1e-2)
	return m


func _worst_compass_rate(limit_on: bool) -> float:
	var worst: float = 0.0
	for delay: int in [0, 2, 5, 9, 14]:
		for alt: float in [6000.0, 12000.0, 600.0]:
			var m: Sux2Metrics = _compass_during_snap(limit_on, delay, alt)
			assert_int(m.nan_frames).is_equal(0)
			worst = maxf(worst, m.max_rot_dps)
	return worst


func test_compass_tap_during_a_snap_never_takes_the_rate_over_600_dps() -> void:
	var worst: float = _worst_compass_rate(true)
	print("SUX2 compass_during_snap worst_dps=%.1f" % worst)
	assert_float(worst).is_less(600.0 + 0.5)


func test_control_compass_tap_during_a_snap_without_the_cap_whip_pans() -> void:
	var worst: float = _worst_compass_rate(false)
	print("SUX2 compass_during_snap_uncapped worst_dps=%.1f" % worst)
	assert_float(worst).is_greater(600.0)


func test_rejected_possess_plays_the_reverse_back_to_the_orbit_pose() -> void:
	var m: Sux2Metrics = Sux2Metrics.new()
	_rig.possess()
	_frames(15, m)
	assert_bool(_rig.tr.is_active()).is_true()
	var mid: Transform3D = _rig.xform
	_rig.reject_possess()
	assert_int(_rig.tr.kind).is_equal(TransitionPlayer.Kind.REVERSE)
	_frames(1, m)
	assert_float(_rig.xform.origin.distance_to(mid.origin)).is_less(40.0)   # continues from where it is, no jump
	var frames: int = _play(m) + 1
	assert_int(absi(frames - 15)).is_less_equal(2)
	assert_bool(m.ok()).override_failure_message(m.summary("reject")).is_true()
	assert_float(_rig.xform.origin.distance_to(_rig.orbit.pose().origin)).is_less(0.05)
	assert_int(_rig.tier).is_not_equal(Sux2Rig.Tier.CHASE)


func test_input_is_not_gated_on_the_end_of_a_transition() -> void:
	_rig.possess()
	_frames(3, null)
	assert_bool(_rig.tr.is_active()).is_true()
	_rig.chase.set_free_look(0.8, 0.0)
	_frames(5, null)
	assert_bool(_rig.tr.is_active()).is_true()
	assert_float(_rig.chase.free_look_offset().length()).is_greater(0.0)
	_rig.orbit.zoom(0.5)
	var a0: float = _rig.orbit.altitude()
	_frames(5, null)
	assert_float(_rig.orbit.altitude()).is_not_equal(a0)
