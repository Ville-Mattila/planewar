extends GdUnitTestSuite
## UX-14 DeathCam (06 s5.2): freeze on the wreck, orbit at 40 m at 10 deg/s for 1.5 s, then the chooser (is_done).

const DT: float = 1.0 / 60.0

var _wreck: Vector3
var _cam: Transform3D


func before_test() -> void:
	_wreck = Sphere.from_lat_lon(deg_to_rad(20.0), deg_to_rad(40.0), Sphere.PLANET_RADIUS + 30.0)
	var n: Vector3 = _wreck.normalized()
	var east: Vector3 = Sphere.tangent_frame(n).x
	var pos: Vector3 = _wreck - east * 34.0 + n * 7.0
	_cam = Transform3D(CamMath.view_basis((_wreck - pos).normalized(), n), pos)


func _azimuth(dc: DeathCam, n: Vector3, ref: Vector3) -> float:
	var off: Vector3 = CamMath.perp(dc.xform.origin - _wreck, n)
	return atan2(n.dot(ref.cross(off)), ref.dot(off))


func test_orbit_radius_rate_hold_and_wreck_framing() -> void:
	var dc: DeathCam = DeathCam.new(CameraTuning.load_file())
	dc.begin(_wreck, _cam)
	var n: Vector3 = _wreck.normalized()
	var ref: Vector3 = CamMath.perp(_cam.origin - _wreck, n).normalized()
	for i: int in 92:   # 1.5 s plus rounding
		dc.update(DT)
		assert_float((-dc.xform.basis.z).angle_to((_wreck - dc.xform.origin).normalized())).is_equal_approx(0.0, 1e-4)
	assert_bool(dc.is_done()).is_true()
	assert_float(dc.xform.origin.distance_to(_wreck)).is_equal_approx(40.0, 1.0)
	assert_float(rad_to_deg(_azimuth(dc, n, ref))).is_equal_approx(15.3, 1.5)   # 10 deg/s x 1.53 s


func test_not_done_before_the_hold_and_continuous_at_the_start() -> void:
	var dc: DeathCam = DeathCam.new(CameraTuning.load_file())
	dc.begin(_wreck, _cam)
	dc.update(DT)
	assert_bool(dc.is_done()).is_false()
	assert_float(dc.xform.origin.distance_to(_cam.origin)).is_less(2.0)
	assert_float(dc.xform.basis.get_rotation_quaternion().angle_to(_cam.basis.get_rotation_quaternion())).is_less(deg_to_rad(6.0))
	for i: int in 80:
		dc.update(DT)
	assert_bool(dc.is_done()).is_false()
	dc.update(0.2)
	assert_bool(dc.is_done()).is_true()
	dc.end()
	assert_bool(dc.is_active()).is_false()
	assert_bool(dc.is_done()).is_false()


func test_reduced_motion_holds_still_and_clearance_holds() -> void:
	var dc: DeathCam = DeathCam.new(CameraTuning.load_file())
	dc.reduced_motion = true
	dc.ground_radius = func(_d: Vector3) -> float: return Sphere.PLANET_RADIUS + 20.0
	dc.begin(_wreck, _cam)
	var n: Vector3 = _wreck.normalized()
	for i: int in 120:
		dc.update(DT)
		assert_float(dc.xform.origin.length()).is_greater_equal(Sphere.PLANET_RADIUS + 20.0 + 2.5 - 1e-3)
	var ref: Vector3 = CamMath.perp(_cam.origin - _wreck, n).normalized()
	assert_float(absf(_azimuth(dc, n, ref))).is_less(deg_to_rad(1.0))


func test_no_nan_or_flip_through_the_whole_cam() -> void:
	var dc: DeathCam = DeathCam.new(CameraTuning.load_file())
	dc.begin(_wreck, _cam)
	var prev: Basis = _cam.basis
	for i: int in 300:
		dc.update(DT)
		var b: Basis = dc.xform.basis
		assert_bool(is_nan(b.x.x) or is_nan(dc.xform.origin.x)).is_false()
		assert_float(prev.y.angle_to(b.y)).is_less(deg_to_rad(10.0))
		prev = b
