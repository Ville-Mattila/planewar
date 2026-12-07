extends GdUnitTestSuite
## UX-11 ChaseController unit tests (06 s5.2): spring arm, dive stretch, user distance, head-up roll and its
## options (roll follow, FREE_ROLL, reduced motion), FOV, free look (+-150 / +-60 deg, return tau 0.2 s),
## MOUSE_AIM, turret and ground cams, clearance, hard cuts and degenerate input. Flat moon unless stated.

const DT: float = 1.0 / 60.0
const R: float = Sphere.PLANET_RADIUS

var _n: Vector3 = Vector3.UP
var _f: Vector3 = Vector3.FORWARD
var _c: ChaseController


func before_test() -> void:
	_c = ChaseController.new(CameraTuning.load_file())
	_c.set_ship(110.0, 190.0)


func _run(seconds: float, p: Vector3, fwd: Vector3, up: Vector3, v: Vector3, boost: bool = false) -> void:
	for i: int in roundi(seconds / DT):
		_c.follow(p, fwd, up, v, boost)
		_c.update(DT)


func _level(seconds: float, alt: float = 500.0, speed: float = 110.0, boost: bool = false) -> Vector3:
	var p: Vector3 = _n * (R + alt)
	_run(seconds, p, _f, _n, _f * speed, boost)
	return p


## Camera roll (deg) about its view axis against the local head-up reference.
func _roll_deg() -> float:
	var d: Vector3 = -_c.xform.basis.z
	var ref: Vector3 = CamMath.perp(_c.xform.origin.normalized(), d).normalized()
	return rad_to_deg(atan2(d.dot(ref.cross(_c.xform.basis.y)), ref.dot(_c.xform.basis.y)))


func _bank(seconds: float, bank_deg: float) -> void:
	var up: Vector3 = _n.rotated(_f, deg_to_rad(bank_deg))
	_run(seconds, _n * (R + 500.0), _f, up, _f * 110.0)


func _assert_ortho() -> void:
	var b: Basis = _c.xform.basis
	assert_float(absf(b.determinant() - 1.0)).is_less(1e-4)
	assert_float(absf(b.x.dot(b.y)) + absf(b.y.dot(b.z)) + absf(b.x.dot(b.z))).is_less(1e-4)


func test_level_cruise_settles_behind_and_above() -> void:
	var p: Vector3 = _level(2.0)
	var want: Vector3 = p - _f * 35.0 + _n * 7.0
	assert_float(_c.xform.origin.distance_to(want)).is_less(0.01)
	assert_float((-_c.xform.basis.z).angle_to(_f)).is_less(1e-3)
	assert_float(_c.fov).is_equal_approx(70.0, 1e-3)
	_assert_ortho()


func test_first_update_is_a_hard_cut_and_reset_snaps_again() -> void:
	var p: Vector3 = _n * (R + 500.0)
	_c.follow(p, _f, _n, _f * 110.0)
	_c.update(DT)
	assert_float(_c.xform.origin.distance_to(p - _f * 35.0 + _n * 7.0)).is_less(1e-3)
	var p2: Vector3 = p + Vector3(300.0, 0.0, 0.0)
	_c.reset()
	_c.follow(p2, _f, p2.normalized(), _f * 110.0)
	_c.update(DT)
	assert_float(_c.xform.origin.distance_to(p2 - _f * 35.0 + p2.normalized() * 7.0)).is_less(1e-3)


func test_dive_stretch_user_scale_and_clamp() -> void:
	var p: Vector3 = _level(3.0, 500.0, 190.0)
	assert_float(_c.xform.origin.distance_to(p - _f * 40.25 + _n * 8.05)).is_less(0.01)
	_c.s_user = 2.0   # clamped to distance_user_max 1.3
	p = _level(3.0)
	assert_float(_c.xform.origin.distance_to(p - _f * 45.5 + _n * 9.1)).is_less(0.01)
	_c.s_user = 0.1   # clamped to 0.8
	p = _level(3.0)
	assert_float(_c.xform.origin.distance_to(p - _f * 28.0 + _n * 5.6)).is_less(0.01)


func test_fov_boost_dive_user_and_reduced_motion() -> void:
	var _p: Vector3 = _level(3.0, 500.0, 110.0, true)
	assert_float(_c.fov).is_equal_approx(76.0, 0.01)
	_p = _level(3.0, 500.0, 190.0, true)
	assert_float(_c.fov).is_equal_approx(80.0, 0.01)
	_c.fov_user_deg = 120.0
	_p = _level(3.0, 500.0, 110.0)
	assert_float(_c.fov).is_equal_approx(90.0, 0.01)
	_c.fov_user_deg = 80.0
	_c.reduced_motion = true
	_p = _level(0.5, 500.0, 190.0, true)
	assert_float(_c.fov).is_equal(80.0)


func test_no_dive_stretch_until_set_ship() -> void:
	# No ship speeds are baked into the camera: before set_ship() a 190 m/s pose keeps D0 and the base FOV.
	_c = ChaseController.new(CameraTuning.load_file())
	var p: Vector3 = _level(3.0, 500.0, 190.0)
	assert_float(_c.xform.origin.distance_to(p - _f * 35.0 + _n * 7.0)).is_less(0.01)
	assert_float(_c.fov).is_equal_approx(70.0, 1e-3)
	_c.set_ship(110.0, 190.0)
	p = _level(3.0, 500.0, 190.0)
	assert_float(_c.xform.origin.distance_to(p - _f * 40.25 + _n * 8.05)).is_less(0.01)
	assert_float(_c.fov).is_equal_approx(74.0, 0.01)


func test_fov_eases_with_tau() -> void:
	var _p: Vector3 = _level(1.0)
	_p = _level(0.3, 500.0, 110.0, true)    # one tau: 1 - e^-1 of the 6 deg boost
	assert_float(_c.fov).is_equal_approx(70.0 + 6.0 * (1.0 - exp(-1.0)), 0.01)


func test_bank_rolls_the_camera_by_k_roll() -> void:
	_bank(2.5, 40.0)
	assert_float(absf(_roll_deg())).is_equal_approx(0.35 * 40.0, 0.2)
	_assert_ortho()


func test_bank_roll_is_clamped_and_faded_when_inverted() -> void:
	_bank(2.5, 89.0)
	assert_float(absf(_roll_deg())).is_equal_approx(30.0, 0.3)
	_bank(3.0, 175.0)
	assert_float(absf(_roll_deg())).is_less(0.5)
	assert_float(_c.xform.basis.y.dot(_n)).is_greater(0.99)


func test_reduced_motion_and_zero_roll_follow_keep_the_horizon_level() -> void:
	_c.reduced_motion = true
	_bank(2.5, 60.0)
	assert_float(absf(_roll_deg())).is_less(0.05)
	before_test()
	_c.roll_follow = 0.0
	_bank(2.5, 60.0)
	assert_float(absf(_roll_deg())).is_less(0.05)
	before_test()
	_c.roll_follow = 0.5
	_bank(2.5, 40.0)
	assert_float(absf(_roll_deg())).is_equal_approx(0.5 * 0.35 * 40.0, 0.2)


func test_free_roll_follows_the_bank_unclamped() -> void:
	_c.free_roll = true
	_bank(3.0, 60.0)
	assert_float(absf(_roll_deg())).is_equal_approx(60.0, 0.5)
	_c.reduced_motion = true    # reduced motion wins over FREE_ROLL
	_bank(3.0, 60.0)
	assert_float(absf(_roll_deg())).is_less(0.1)


func test_free_look_yaw_and_pitch_limits() -> void:
	_c.set_free_look(1.0, 0.0)
	var p: Vector3 = _level(3.0)
	var d: Vector3 = -_c.xform.basis.z
	assert_float(rad_to_deg(d.angle_to(_f))).is_equal_approx(150.0, 0.2)
	assert_float(d.dot(_f.cross(_n))).is_greater(0.0)     # + = look right
	assert_float(_c.xform.origin.distance_to(p - d * 35.0 + _c.xform.basis.y * 7.0)).is_less(0.05)
	_c.set_free_look(0.0, 3.0)                             # clamped to +1 = 60 deg up
	var _q: Vector3 = _level(3.0)
	d = -_c.xform.basis.z
	assert_float(rad_to_deg(asin(d.dot(_n)))).is_equal_approx(60.0, 0.3)
	_assert_ortho()


func test_free_look_returns_with_tau() -> void:
	_c.set_free_look(-1.0, 0.0)
	var _p: Vector3 = _level(3.0)
	assert_float(_c.free_look_offset().x).is_equal_approx(-deg_to_rad(150.0), 1e-4)
	_c.set_free_look(0.0, 0.0)
	_p = _level(0.2)
	assert_float(_c.free_look_offset().x).is_equal_approx(-deg_to_rad(150.0) * exp(-1.0), 1e-3)
	_p = _level(2.0)
	assert_float(rad_to_deg((-_c.xform.basis.z).angle_to(_f))).is_less(0.1)


func test_mouse_aim_sets_the_look_direction() -> void:
	var a: Vector3 = _f.rotated(_n, deg_to_rad(30.0))
	_c.set_aim(a)
	var _p: Vector3 = _level(1.0)
	assert_float(rad_to_deg((-_c.xform.basis.z).angle_to(a))).is_less(0.05)
	_c.set_aim(Vector3.ZERO)
	_p = _level(1.0)
	assert_float(rad_to_deg((-_c.xform.basis.z).angle_to(_f))).is_less(0.05)


func test_turret_cam_pivot_back_up_and_fast_aim() -> void:
	_c.set_mode(ChaseController.Mode.TURRET)
	var p: Vector3 = _n * R
	var aim: Vector3 = _f.rotated(_n, deg_to_rad(70.0))
	_run(1.0, p, aim, _n, Vector3.ZERO)
	var want: Vector3 = p + _n * 8.0 - aim * 12.0 + _n * 3.0
	assert_float(_c.xform.origin.distance_to(want)).is_less(0.01)
	assert_float(rad_to_deg((-_c.xform.basis.z).angle_to(aim))).is_less(0.01)
	assert_float(absf(_roll_deg())).is_less(0.01)
	# tau_dir 0.05 s: after 0.05 s a new aim is 1 - e^-1 of the way there.
	var aim2: Vector3 = _f.rotated(_n, deg_to_rad(80.0))
	_run(0.05, p, aim2, _n, Vector3.ZERO)
	var moved: float = rad_to_deg((-_c.xform.basis.z).angle_to(aim))
	assert_float(moved).is_equal_approx(10.0 * (1.0 - exp(-1.0)), 0.05)


func test_ground_cam_distance_height_and_no_roll() -> void:
	_c.set_mode(ChaseController.Mode.GROUND)
	var p: Vector3 = _n * (R + 1.0)
	var up: Vector3 = _n.rotated(_f, deg_to_rad(20.0))     # ground unit on a side slope
	_run(3.0, p, _f, up, _f * 12.0, true)
	assert_float(_c.xform.origin.distance_to(p - _f * 18.0 + _n * 6.0)).is_less(0.05)
	assert_float(absf(_roll_deg())).is_less(0.05)
	assert_float(_c.fov).is_equal_approx(70.0, 0.01)       # no boost / dive FOV on the ground


func test_clearance_lifts_and_shortens_the_arm() -> void:
	var ground: float = R + 100.0
	_c.ground_radius = func(_dir: Vector3) -> float: return ground
	var p: Vector3 = _n * (ground + 3.0)
	var nose_up: Vector3 = (_f * cos(deg_to_rad(35.0)) + _n * sin(deg_to_rad(35.0))).normalized()
	_run(1.0, p, nose_up, CamMath.perp(_n, nose_up).normalized(), nose_up * 110.0)
	assert_float(_c.xform.origin.length() - ground).is_greater_equal(2.5 - 1e-4)
	assert_float(_c.xform.origin.distance_to(p)).is_less(35.0)
	_assert_ortho()


func test_degenerate_input_never_nans() -> void:
	_c.follow(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	_c.update(DT)
	_c.update(0.0)
	_assert_finite()
	var p: Vector3 = _n * (R + 300.0)
	for mode: int in [ChaseController.Mode.FLIGHT, ChaseController.Mode.GROUND, ChaseController.Mode.TURRET]:
		_c.set_mode(mode as ChaseController.Mode)
		_c.set_free_look(1.0, 1.0)
		_run(0.5, p, _n, _f, _n * 50.0)             # straight up
		_assert_finite()
		_run(0.5, p, -_n, _f, -_n * 200.0)          # straight down
		_assert_finite()
		_assert_ortho()


func _assert_finite() -> void:
	var x: Transform3D = _c.xform
	for v: Vector3 in [x.origin, x.basis.x, x.basis.y, x.basis.z]:
		assert_bool(v.is_finite()).is_true()
	assert_bool(is_finite(_c.fov)).is_true()
