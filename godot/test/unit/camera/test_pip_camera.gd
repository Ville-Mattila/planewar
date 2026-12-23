extends GdUnitTestSuite
## UX-15 PipCamera (06 s5.6): targets HOME / LAST_ALERT (10 s then back) / PINNED, Chase-tap cycling, the 2 Hz border flash
## for 3 s on a P0/P1 alert in the focus cell (steady in reduced motion), and the orbit pose at A 700 m / theta 55 deg.

const R: float = Sphere.PLANET_RADIUS


func _cam() -> PipCamera:
	var c: PipCamera = PipCamera.new(CameraTuning.load_file())
	c.set_home(Vector3(1.0, 0.0, 0.0) * R)
	return c


func test_spec_values_come_from_camera_json() -> void:
	var c: PipCamera = _cam()
	assert_float(c.altitude_m).is_equal(700.0)
	assert_float(c.theta_deg).is_equal(55.0)
	assert_float(c.alert_s).is_equal(10.0)
	assert_float(c.flash_hz).is_equal(2.0)
	assert_float(c.flash_s).is_equal(3.0)
	assert_int(c.flash_priority_max).is_equal(1)
	for k: String in PipCamera.SPEC_DEFAULTS:
		assert_float(CameraTuning.load_file().num("pip", k, -1.0)).is_equal(PipCamera.SPEC_DEFAULTS[k])


func test_home_is_the_default_target() -> void:
	var c: PipCamera = _cam()
	assert_int(c.target).is_equal(PipCamera.Target.HOME)
	assert_vector(c.focus_dir()).is_equal_approx(Vector3.RIGHT, Vector3.ONE * 1e-6)
	c.set_home(Vector3.ZERO)   # ignored
	assert_vector(c.focus_dir()).is_equal_approx(Vector3.RIGHT, Vector3.ONE * 1e-6)


func test_alert_target_lasts_ten_seconds_then_returns() -> void:
	var c: PipCamera = _cam()
	c.show_alert(Vector3(0.0, 1.0, 0.0) * R, 0.0)
	assert_int(c.target).is_equal(PipCamera.Target.LAST_ALERT)
	assert_vector(c.focus_dir()).is_equal_approx(Vector3.UP, Vector3.ONE * 1e-6)
	c.update(9.9)
	assert_int(c.target).is_equal(PipCamera.Target.LAST_ALERT)
	assert_float(c.alert_remaining()).is_equal_approx(0.1, 1e-4)
	c.update(0.2)
	assert_int(c.target).is_equal(PipCamera.Target.HOME)
	assert_float(c.alert_remaining()).is_equal(0.0)


func test_alert_returns_to_the_pinned_target_it_interrupted() -> void:
	var c: PipCamera = _cam()
	c.pin(Vector3(0.0, 0.0, 1.0) * R)
	c.show_alert(Vector3(0.0, 1.0, 0.0) * R, 2.0)
	c.update(2.5)
	assert_int(c.target).is_equal(PipCamera.Target.PINNED)


func test_a_second_alert_restarts_the_clock_and_keeps_the_return_target() -> void:
	var c: PipCamera = _cam()
	c.show_alert(Vector3.UP * R, 4.0)
	c.update(3.0)
	c.show_alert(Vector3.BACK * R, 4.0)
	c.update(3.0)
	assert_int(c.target).is_equal(PipCamera.Target.LAST_ALERT)
	c.update(1.5)
	assert_int(c.target).is_equal(PipCamera.Target.HOME)


func test_a_zero_alert_position_is_ignored() -> void:
	var c: PipCamera = _cam()
	c.show_alert(Vector3.ZERO, 5.0)
	assert_int(c.target).is_equal(PipCamera.Target.HOME)


func test_chase_tap_cycles_the_available_targets_in_order() -> void:
	var c: PipCamera = _cam()
	assert_int(c.cycle()).is_equal(PipCamera.Target.HOME)   # nothing else to show
	c.pin(Vector3.UP * R)
	c.show_alert(Vector3.BACK * R, 10.0)
	c.target = PipCamera.Target.HOME
	assert_int(c.cycle()).is_equal(PipCamera.Target.LAST_ALERT)
	assert_int(c.cycle()).is_equal(PipCamera.Target.PINNED)
	assert_int(c.cycle()).is_equal(PipCamera.Target.HOME)
	c.pin(Vector3.ZERO)
	assert_bool(c.has_pinned()).is_false()
	assert_int(c.cycle()).is_equal(PipCamera.Target.LAST_ALERT)
	assert_int(c.cycle()).is_equal(PipCamera.Target.HOME)


func test_p0_and_p1_alerts_in_the_focus_cell_flash_the_border_at_2_hz_for_3_s() -> void:
	var c: PipCamera = _cam()
	assert_bool(c.on_alert(Vector3.RIGHT * R, 1)).is_true()
	assert_bool(c.is_flashing()).is_true()
	var lit: int = 0
	var changes: int = 0
	var prev: bool = c.flash_lit()
	for i: int in 305:   # 3 s at 100 Hz (+ float slack)
		c.update(0.01)
		if c.flash_lit():
			lit += 1
		if c.flash_lit() != prev:
			changes += 1
			prev = c.flash_lit()
	assert_bool(c.is_flashing()).is_false()
	assert_bool(c.flash_lit()).is_false()
	assert_int(lit).is_between(145, 156)           # half of the 3 s
	assert_int(changes).is_between(10, 12)         # 6 periods of 0.5 s
	assert_bool(c.on_alert(Vector3.RIGHT * R, 0)).is_true()


func test_p2_and_alerts_outside_the_cell_do_not_flash() -> void:
	var c: PipCamera = _cam()
	assert_bool(c.on_alert(Vector3.RIGHT * R, 2)).is_false()
	assert_bool(c.on_alert(Vector3.UP * R, 0)).is_false()
	assert_bool(c.on_alert(Vector3.ZERO, 0)).is_false()
	assert_bool(c.is_flashing()).is_false()
	var near: Vector3 = (Vector3.RIGHT * R + Vector3.UP * (c.cell_radius_m * 0.9)).normalized() * R
	assert_bool(c.covers(near)).is_true()
	var far: Vector3 = (Vector3.RIGHT * R + Vector3.UP * (c.cell_radius_m * 1.2)).normalized() * R
	assert_bool(c.covers(far)).is_false()


func test_reduced_motion_lights_the_border_steadily() -> void:
	var c: PipCamera = _cam()
	c.reduced_motion = true
	var _f: bool = c.on_alert(Vector3.RIGHT * R, 0)
	for i: int in 20:
		c.update(0.07)
		if c.is_flashing():
			assert_bool(c.flash_lit()).is_true()


func test_pose_is_the_orbit_pose_at_700_m_and_55_deg() -> void:
	var c: PipCamera = _cam()
	var p: Transform3D = c.pose()
	assert_float(p.origin.length()).is_equal_approx(R + 700.0, 0.01)
	assert_float(p.basis.determinant()).is_equal_approx(1.0, 1e-4)
	var focus: Vector3 = c.focus_dir() * R
	var look: Vector3 = (focus - p.origin).normalized()
	assert_float(rad_to_deg(acos(look.dot(-p.basis.z)))).is_less(30.0)   # the focus is in view
	assert_float(c.pose(100.0).origin.length()).is_equal_approx(R + 700.0, 0.01)    # low ground: still 700 m
	assert_float(c.pose(900.0).origin.length()).is_equal_approx(R + 1100.0, 0.01)   # high ground: ground + 200 m


func test_pose_follows_the_target() -> void:
	var c: PipCamera = _cam()
	c.pin(Vector3.UP * R)
	assert_float(c.pose().origin.normalized().distance_to(Vector3.UP)).is_less(0.2)
