extends GdUnitTestSuite
## Contract tests for the UX-02 (S-UX-2) CamMath appends: look_target (06 s5.2 d*), roll_toward (the anti-flip
## up slew, K12), hop_height and geodesic_axis (06 s5.4 transitions, K13).

const EPS: float = 1e-4


func _nan(v: Vector3) -> bool:
	return is_nan(v.x) or is_nan(v.y) or is_nan(v.z)


# --- look_target -----------------------------------------------------------------

func test_look_target_blends_toward_velocity_above_min_speed() -> void:
	var f: Vector3 = Vector3(0, 0, -1)
	var v: Vector3 = Vector3(0, -1, -1).normalized() * 110.0
	var d: Vector3 = CamMath.look_target(f, v, 20.0, 0.25)
	var want: Vector3 = (f + (v.normalized() - f) * 0.25).normalized()
	assert_float(d.distance_to(want)).is_less(EPS)
	assert_float(d.length()).is_equal_approx(1.0, EPS)


func test_look_target_is_forward_at_low_speed() -> void:
	var f: Vector3 = Vector3(0.6, 0, -0.8)
	assert_float(CamMath.look_target(f, Vector3(0, 15, 0), 20.0, 0.25).distance_to(f)).is_less(EPS)
	assert_float(CamMath.look_target(f, Vector3.ZERO, 20.0, 0.25).distance_to(f)).is_less(EPS)


func test_look_target_degenerate_blend_returns_forward() -> void:
	var f: Vector3 = Vector3(1, 0, 0)
	var d: Vector3 = CamMath.look_target(f, -f * 100.0, 20.0, 0.5)
	assert_bool(_nan(d)).is_false()
	assert_float(d.distance_to(f)).is_less(EPS)


# --- roll_toward (K12) -------------------------------------------------------------

func test_roll_toward_reaches_a_near_target_exactly() -> void:
	var d: Vector3 = Vector3(0, 0, -1)
	var u: Vector3 = Vector3.UP
	var t: Vector3 = Vector3.UP.rotated(d, deg_to_rad(3.0))
	var r: Vector3 = CamMath.roll_toward(u, t, d, deg_to_rad(5.0), 1.0)
	assert_float(r.distance_to(t)).is_less(EPS)


func test_roll_toward_caps_the_step() -> void:
	var d: Vector3 = Vector3(0, 0, -1)
	var u: Vector3 = Vector3.UP
	var t: Vector3 = Vector3.UP.rotated(d, deg_to_rad(60.0))
	var r: Vector3 = CamMath.roll_toward(u, t, d, deg_to_rad(5.0), 1.0)
	assert_float(rad_to_deg(u.angle_to(r))).is_equal_approx(5.0, 1e-3)
	assert_float(r.length()).is_equal_approx(1.0, EPS)
	assert_float(r.dot(d)).is_equal_approx(0.0, EPS)


func test_roll_toward_reversed_target_rolls_in_the_preferred_direction() -> void:
	var d: Vector3 = Vector3(0, 0, -1)
	for prefer: float in [1.0, -1.0]:
		var u: Vector3 = Vector3.UP
		var t: Vector3 = Vector3.DOWN
		var steps: int = 0
		while u.distance_to(t) > EPS and steps < 100:
			var nu: Vector3 = CamMath.roll_toward(u, t, d, deg_to_rad(5.0), prefer)
			var signed: float = atan2(d.dot(u.cross(nu)), u.dot(nu))
			assert_float(signed * prefer).is_greater(0.0)
			assert_float(absf(rad_to_deg(signed))).is_less_equal(5.0 + 1e-3)
			u = nu
			steps += 1
		assert_int(steps).is_between(36, 37)


func test_roll_toward_degenerate_inputs_do_not_nan() -> void:
	var d: Vector3 = Vector3(0, 1, 0)
	var r: Vector3 = CamMath.roll_toward(d, d, d, 0.1, 0.0)
	assert_bool(_nan(r)).is_false()
	assert_float(r.length()).is_equal_approx(1.0, EPS)
	assert_float(r.dot(d)).is_equal_approx(0.0, EPS)
	var r2: Vector3 = CamMath.roll_toward(Vector3.RIGHT, d, d, 0.1, 1.0)
	assert_float(r2.distance_to(Vector3.RIGHT)).is_less(EPS)


# --- hop_height and geodesic_axis (K13) ----------------------------------------------

func test_hop_height_endpoints_and_log_midpoint() -> void:
	assert_float(CamMath.hop_height(10.0, 1000.0, 0.0, 0.0)).is_equal_approx(10.0, 1e-3)
	assert_float(CamMath.hop_height(10.0, 1000.0, 0.0, 1.0)).is_equal_approx(1000.0, 1e-2)
	assert_float(CamMath.hop_height(10.0, 1000.0, 0.0, 0.5)).is_equal_approx(100.0, 1e-2)


func test_hop_height_hops_over_long_arcs() -> void:
	var gamma: float = deg_to_rad(90.0)
	var arc: float = CamMath.HOP_K * Sphere.PLANET_RADIUS * gamma
	var mid: float = CamMath.hop_height(600.0, 600.0, gamma, 0.5)
	assert_float(mid).is_equal_approx(600.0 + (arc - 600.0), 1e-2)
	assert_float(CamMath.hop_height(600.0, 600.0, deg_to_rad(1.0), 0.5)).is_equal_approx(600.0, 1e-3)


func test_hop_height_never_below_floor() -> void:
	assert_float(CamMath.hop_height(-5.0, 0.0, 0.0, 0.3)).is_greater_equal(CamMath.HOP_FLOOR_M)


func test_geodesic_axis_carries_c0_to_c1() -> void:
	var c0: Vector3 = Vector3(1, 0.2, 0.1).normalized()
	var c1: Vector3 = Vector3(-0.3, 0.9, 0.4).normalized()
	var axis: Vector3 = CamMath.geodesic_axis(c0, c1, Vector3.ZERO)
	assert_float(axis.length()).is_equal_approx(1.0, EPS)
	assert_float(c0.rotated(axis, c0.angle_to(c1)).distance_to(c1)).is_less(EPS)


func test_geodesic_axis_antipodal_uses_the_hint() -> void:
	var c0: Vector3 = Vector3(0, 0, 1)
	var hint: Vector3 = Vector3(1, 0, 0)
	var axis: Vector3 = CamMath.geodesic_axis(c0, -c0, hint)
	assert_bool(_nan(axis)).is_false()
	assert_float(axis.dot(c0)).is_equal_approx(0.0, EPS)
	# The first step of the path leaves c0 toward the hint.
	assert_float(c0.rotated(axis, 0.1).dot(hint)).is_greater(0.0)
	assert_float(c0.rotated(axis, PI).distance_to(-c0)).is_less(EPS)


func test_geodesic_axis_degenerate_hint_still_unit() -> void:
	var c0: Vector3 = Vector3(0, 1, 0)
	for hint: Vector3 in [Vector3.ZERO, c0, -c0]:
		var axis: Vector3 = CamMath.geodesic_axis(c0, -c0, hint)
		assert_bool(_nan(axis)).is_false()
		assert_float(axis.length()).is_equal_approx(1.0, EPS)
		assert_float(axis.dot(c0)).is_equal_approx(0.0, EPS)
	var same: Vector3 = CamMath.geodesic_axis(c0, c0, Vector3.ZERO)
	assert_float(same.length()).is_equal_approx(1.0, EPS)
