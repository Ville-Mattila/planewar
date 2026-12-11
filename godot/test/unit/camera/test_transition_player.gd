extends GdUnitTestSuite
## UX-14 TransitionPlayer (06 s5.4, R0 A-177): durations per table within one frame, the turn-rate floor on every
## kind but possess, possess fixed 0.5 s (flag: floor, capped), reduced motion 0.2 s with a fade and no floor,
## exact endpoints, the combined orientation rate cap, rejected possess reverse, continuous near plane.

const DT: float = 1.0 / 60.0

var _tuning: CameraTuning
var _tp: TransitionPlayer


func before_test() -> void:
	_tuning = CameraTuning.load_file()
	_tp = TransitionPlayer.new(_tuning)


func _pose(dir: Vector3, heading: Vector3, alt: float, theta_deg: float = 45.0) -> Transform3D:
	return OrbitMath.pose(dir, heading, Sphere.PLANET_RADIUS, alt, deg_to_rad(theta_deg))


func _dir(lat: float, lon: float) -> Vector3:
	return Sphere.from_lat_lon(deg_to_rad(lat), deg_to_rad(lon), 1.0)


## A pair at the same altitude whose focus moved `arc_deg` with the heading transported (a small turn).
func _pair(arc_deg: float, alt0: float = 900.0, alt1: float = 900.0) -> Array[Transform3D]:
	var a_dir: Vector3 = _dir(10.0, 5.0)
	var h: Vector3 = OrbitMath.north_heading(a_dir)
	var b_dir: Vector3 = a_dir.rotated(Sphere.tangent_frame(a_dir).y, deg_to_rad(arc_deg))
	var b_h: Vector3 = OrbitMath.transport_heading(h, a_dir, b_dir)
	return [_pose(a_dir, h, alt0), _pose(b_dir, b_h, alt1)]


func _run(from: Transform3D, to: Transform3D) -> int:
	var n: int = 0
	while _tp.is_active() and n < 900:
		_tp.step(DT, from, to, 70.0, 70.0)
		n += 1
	return n


func _frames_for(s: float) -> int:
	return roundi(s / DT)


func test_table_durations_within_one_frame() -> void:
	var p: Array[Transform3D] = _pair(0.0, 900.0, 5000.0)
	var cases: Dictionary = {
		TransitionPlayer.Kind.POSSESS: 0.5, TransitionPlayer.Kind.RELEASE: 0.6, TransitionPlayer.Kind.PEEK_ON: 0.3,
		TransitionPlayer.Kind.PEEK_OFF: 0.3, TransitionPlayer.Kind.SNAP: 0.35,
	}
	for k: TransitionPlayer.Kind in cases:
		var want: float = cases[k]
		_tp.start(k, p[0], p[1])
		assert_float(_tp.duration).is_equal_approx(want, 1e-4)
		assert_int(absi(_run(p[0], p[1]) - _frames_for(want))).override_failure_message(str(k)).is_less_equal(1)


func test_jump_duration_follows_the_focus_arc_and_caps_at_one_second() -> void:
	for arc: float in [10.0, 60.0, 90.0, 180.0]:
		var p: Array[Transform3D] = _pair(arc)
		_tp.start(TransitionPlayer.Kind.JUMP, p[0], p[1], deg_to_rad(arc))
		var want: float = minf(0.4 + 0.3 * arc / 90.0, 1.0)
		assert_float(_tp.duration).override_failure_message("arc %f" % arc).is_equal_approx(want, 1e-4)
		assert_int(absi(_run(p[0], p[1]) - _frames_for(want))).is_less_equal(1)
		assert_float(_tp.xform.origin.distance_to(p[1].origin)).is_less(1e-2)


func _reversed_pair() -> Array[Transform3D]:
	var a_dir: Vector3 = _dir(10.0, 5.0)
	var h: Vector3 = OrbitMath.north_heading(a_dir)
	return [_pose(a_dir, h, 900.0), _pose(a_dir, -h, 900.0)]


func test_turn_floor_stretches_every_kind_but_possess() -> void:
	var p: Array[Transform3D] = _reversed_pair()
	for k: TransitionPlayer.Kind in [TransitionPlayer.Kind.RELEASE, TransitionPlayer.Kind.PEEK_ON, TransitionPlayer.Kind.SNAP, TransitionPlayer.Kind.JUMP]:
		_tp.start(k, p[0], p[1])
		assert_float(rad_to_deg(_tp.turn)).is_greater(170.0)
		assert_float(_tp.duration).is_equal_approx(_tp.turn_floor(k, _tp.turn), 1e-4)
		assert_float(_tp.duration).is_greater(_tp.duration_for(k, 0.0))
	_tp.start(TransitionPlayer.Kind.POSSESS, p[0], p[1])
	assert_float(_tp.duration).is_equal_approx(0.5, 1e-6)


func test_possess_turn_floor_flag_stretches_within_possess_max() -> void:
	var p: Array[Transform3D] = _reversed_pair()
	_tp.possess_turn_floor = true
	_tp.start(TransitionPlayer.Kind.POSSESS, p[0], p[1])
	assert_float(_tp.duration).is_greater(0.5)
	assert_float(_tp.duration).is_less_equal(0.8 + 1e-6)
	var small: Array[Transform3D] = _pair(0.0, 900.0, 950.0)
	_tp.start(TransitionPlayer.Kind.POSSESS, small[0], small[1])
	assert_float(_tp.duration).is_equal_approx(0.5, 1e-4)


func test_reduced_motion_is_0_2_s_with_a_fade_and_no_floor() -> void:
	_tp.reduced = true
	var p: Array[Transform3D] = _reversed_pair()
	for k: TransitionPlayer.Kind in [TransitionPlayer.Kind.POSSESS, TransitionPlayer.Kind.RELEASE, TransitionPlayer.Kind.JUMP,
			TransitionPlayer.Kind.SNAP, TransitionPlayer.Kind.PEEK_ON, TransitionPlayer.Kind.PEEK_OFF]:
		_tp.start(k, p[0], p[1])
		assert_float(_tp.duration).is_equal_approx(0.2, 1e-6)
		var n: int = 0
		var max_fade: float = 0.0
		while _tp.is_active() and n < 100:
			_tp.step(DT, p[0], p[1], 70.0, 60.0)
			max_fade = maxf(max_fade, _tp.fade)
			n += 1
		assert_int(absi(n - _frames_for(0.2))).is_less_equal(1)
		assert_float(max_fade).is_between(0.6 - 0.07, 0.6 + 1e-6)
		assert_float(_tp.fade).is_equal(0.0)
		assert_float(_tp.xform.basis.get_rotation_quaternion().angle_to(p[1].basis.get_rotation_quaternion())).is_less(2e-3)
		assert_float(_tp.fov).is_equal_approx(60.0, 1e-4)


func test_endpoints_are_exact_for_every_kind() -> void:
	var a: Transform3D = _pose(_dir(10.0, 5.0), OrbitMath.north_heading(_dir(10.0, 5.0)), 900.0, 45.0)
	var b: Transform3D = _pose(_dir(-20.0, 70.0), Sphere.tangent_frame(_dir(-20.0, 70.0)).x, 40.0, 30.0)
	for k: int in TransitionPlayer.Kind.size() - 1:   # REVERSE has its own test
		var tp: TransitionPlayer = TransitionPlayer.new(_tuning)
		tp.start(k as TransitionPlayer.Kind, a, b)
		tp.step(0.0, a, b, 70.0, 60.0)
		assert_float(tp.xform.origin.distance_to(a.origin)).is_less(1e-2)
		assert_float(tp.fov).is_equal_approx(70.0, 1e-4)
		tp.step(tp.duration, a, b, 70.0, 60.0)
		assert_bool(tp.is_active()).is_false()
		assert_float(tp.xform.origin.distance_to(b.origin)).is_less(1e-2)
		assert_float(tp.xform.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion())).is_less(2e-3)
		assert_float(tp.near).is_equal_approx(CamMath.near_plane(40.0), 1e-3)


func test_near_plane_is_continuous_and_policy_driven() -> void:
	var p: Array[Transform3D] = _pair(0.0, 600.0, 14000.0)
	_tp.start(TransitionPlayer.Kind.SNAP, p[0], p[1])
	var n0: float = CamMath.near_plane(p[0].origin.length() - Sphere.PLANET_RADIUS)
	var prev: float = n0
	var worst: float = 1.0
	for i: int in 100:
		_tp.step(DT, p[0], p[1], 70.0, 70.0)
		worst = maxf(worst, maxf(_tp.near / prev, prev / _tp.near))
		prev = _tp.near
	assert_float(worst).is_less(1.45)
	assert_float(prev).is_equal_approx(CamMath.near_plane(p[1].origin.length() - Sphere.PLANET_RADIUS), 1e-3)
	var alt: NearFarPolicy = NearFarPolicy.new()
	alt.kind = NearFarPolicy.Kind.ORBIT_ALT
	_tp.near_far = alt
	_tp.start(TransitionPlayer.Kind.SNAP, p[0], p[1])
	_tp.step(DT * 1000.0, p[0], p[1], 70.0, 70.0)
	assert_float(_tp.near).is_equal_approx(CamMath.near_plane_orbit_alt(p[1].origin.length() - Sphere.PLANET_RADIUS), 1e-3)


## An endpoint whose heading spins at 450 deg/s (a compass slew) under a snap: the combined rate stays <= 600.
func _spin_run(limit_on: bool) -> float:
	_tp.rate_limit_on = limit_on
	var dir: Vector3 = _dir(30.0, 20.0)
	var h: Vector3 = OrbitMath.north_heading(dir)
	var from: Transform3D = _pose(dir, -h, 900.0, 45.0)
	_tp.start(TransitionPlayer.Kind.SNAP, from, _pose(dir, -h, 6000.0, 60.0))
	var worst: float = 0.0
	var prev: Quaternion = from.basis.get_rotation_quaternion()
	var t: float = 0.0
	var n: int = 0
	var to: Transform3D = from
	while _tp.is_active() and n < 300:
		t += DT
		var hh: Vector3 = (-h).rotated(dir, minf(deg_to_rad(450.0) * t, PI))
		to = _pose(dir, hh, 6000.0, 60.0)
		_tp.step(DT, from, to, 70.0, 70.0)
		var q: Quaternion = _tp.xform.basis.get_rotation_quaternion()
		worst = maxf(worst, rad_to_deg(prev.angle_to(q)) / DT)
		prev = q
		n += 1
	assert_bool(_tp.is_active()).is_false()
	assert_float(_tp.xform.basis.get_rotation_quaternion().angle_to(to.basis.get_rotation_quaternion())).is_less(1e-3)
	return worst


func test_combined_orientation_rate_never_over_600_dps() -> void:
	assert_float(_spin_run(true)).is_less(600.0 + 0.5)
	assert_float(_spin_run(false)).is_greater(600.0)   # control: without the cap the snap whip-pans


func test_reverse_plays_back_in_the_time_it_had_run() -> void:
	var p: Array[Transform3D] = _reversed_pair()
	_tp.start(TransitionPlayer.Kind.POSSESS, p[0], p[1])
	for i: int in 15:
		_tp.step(DT, p[0], p[1], 70.0, 70.0)
	var here: Transform3D = _tp.xform
	_tp.reverse(here, p[0])
	assert_int(_tp.kind).is_equal(TransitionPlayer.Kind.REVERSE)
	assert_float(_tp.duration).is_equal_approx(15.0 * DT, 1e-4)
	assert_int(absi(_run(here, p[0]) - 15)).is_less_equal(1)
	assert_float(_tp.xform.origin.distance_to(p[0].origin)).is_less(1e-2)
	assert_float(_tp.xform.basis.get_rotation_quaternion().angle_to(p[0].basis.get_rotation_quaternion())).is_less(2e-3)
	_tp.start(TransitionPlayer.Kind.POSSESS, p[0], p[1])
	_tp.reverse(p[0], p[0])
	assert_float(_tp.duration).is_equal_approx(0.1, 1e-6)


func test_inactive_player_ignores_steps() -> void:
	var p: Array[Transform3D] = _pair(10.0)
	var before: Transform3D = _tp.xform
	_tp.step(DT, p[0], p[1], 70.0, 70.0)
	assert_bool(_tp.is_active()).is_false()
	assert_bool(_tp.xform == before).is_true()


## K19 across the Chase <-> orbit tiers: near goes between the Chase value (0.3 m at the ground) and the orbit value.
func _near_run(k: TransitionPlayer.Kind, from: Transform3D, to: Transform3D) -> float:
	var n0: float = CamMath.near_plane(from.origin.length() - Sphere.PLANET_RADIUS)
	var n1: float = CamMath.near_plane(to.origin.length() - Sphere.PLANET_RADIUS)
	_tp.start(k, from, to)
	_tp.step(0.0, from, to, 70.0, 70.0)
	assert_float(_tp.near).is_equal_approx(n0, 1e-4)
	var prev: float = n0
	var worst: float = 1.0
	var n: int = 0
	while _tp.is_active() and n < 300:
		_tp.step(DT, from, to, 70.0, 70.0)
		worst = maxf(worst, maxf(_tp.near / prev, prev / _tp.near))
		prev = _tp.near
		n += 1
	assert_float(_tp.near).is_equal_approx(n1, 1e-3)
	return worst


func test_near_plane_is_continuous_for_possess_and_release() -> void:
	var dir: Vector3 = _dir(10.0, 5.0)
	var h: Vector3 = OrbitMath.north_heading(dir)
	var chase: Transform3D = Transform3D(CamMath.view_basis(h, dir), dir * Sphere.PLANET_RADIUS)   # 0 m AGL: near 0.3
	var orbit_hi: Transform3D = _pose(dir, h, 1800.0)
	var orbit_lo: Transform3D = _pose(dir, h, 600.0)
	assert_float(_near_run(TransitionPlayer.Kind.POSSESS, orbit_hi, chase)).is_less(1.25)
	assert_float(_near_run(TransitionPlayer.Kind.RELEASE, chase, orbit_lo)).is_less(1.25)


func test_reverse_acts_only_on_an_active_possess_and_clamps_to_its_own_duration() -> void:
	var p: Array[Transform3D] = _reversed_pair()
	_tp.reverse(p[0], p[1])   # nothing running
	assert_bool(_tp.is_active()).is_false()
	_tp.start(TransitionPlayer.Kind.RELEASE, p[0], p[1])
	_tp.reverse(p[0], p[1])   # not a possess
	assert_int(_tp.kind).is_equal(TransitionPlayer.Kind.RELEASE)
	_tp.possess_turn_floor = true
	_tp.start(TransitionPlayer.Kind.POSSESS, p[0], p[1])
	var long_s: float = _tp.duration
	assert_float(long_s).is_greater(0.5)
	_tp.step(long_s - DT, p[0], p[1], 70.0, 70.0)
	_tp.reverse(_tp.xform, p[0])
	assert_float(_tp.duration).is_equal_approx(long_s - DT, 1e-4)   # not cut at possess_s
	_tp.reverse(_tp.xform, p[0])   # already REVERSE: ignored
	assert_float(_tp.duration).is_equal_approx(long_s - DT, 1e-4)
