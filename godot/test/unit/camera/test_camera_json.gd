extends GdUnitTestSuite
## UX-02: godot/content/ui/camera.json is the recorded S-UX-2 tuning (R0 A-43). It stays provisional with a
## _doc naming UX-59 until the devices are re-checked, and every value that is also a spec-default `const` in
## CamMath / OrbitMath / OrbitController equals it, so the consts are the file's documented defaults.

var _t: Sux2Tuning


func before() -> void:
	_t = Sux2Tuning.load_file()


func test_file_is_provisional_and_names_ux59() -> void:
	assert_bool(_t.data.get("provisional", false) == true).is_true()
	assert_str(str(_t.data.get("_doc", ""))).contains("UX-59")
	for sec: String in ["chase", "orbit", "transitions", "near_far", "comfort"]:
		assert_bool(_t.section(sec).is_empty()).override_failure_message(sec).is_false()
		assert_str(str(_t.section(sec).get("_doc", ""))).is_not_empty()


func test_near_far_matches_the_default_policy() -> void:
	assert_str(str(_t.section("near_far").get("policy", ""))).is_equal("default")
	assert_float(_t.num("near_far", "near_base_m")).is_equal(CamMath.NEAR_BASE)
	assert_float(_t.num("near_far", "near_per_m")).is_equal(CamMath.NEAR_PER_M)
	assert_float(_t.num("near_far", "near_max_m")).is_equal(CamMath.NEAR_MAX)
	assert_float(_t.num("near_far", "far_m")).is_equal(CamMath.FAR_PLANE)
	var alt: Dictionary = _t.section("near_far").get("orbit_alt", {})
	assert_float(Sux2Tuning.as_num(alt, "near_min_m")).is_equal(CamMath.NEAR_ALT_MIN)
	assert_float(Sux2Tuning.as_num(alt, "a0_m")).is_equal(CamMath.NEAR_ALT_A0)
	assert_float(Sux2Tuning.as_num(alt, "span_m")).is_equal(CamMath.NEAR_ALT_SPAN)
	assert_float(Sux2Tuning.as_num(alt, "rise_m")).is_equal(CamMath.NEAR_ALT_RISE)


func test_chase_and_transition_values_match_cam_math() -> void:
	assert_float(_t.num("transitions", "hop_k")).is_equal(CamMath.HOP_K)
	assert_float(_t.num("transitions", "hop_floor_m")).is_equal(CamMath.HOP_FLOOR_M)
	assert_float(_t.num("chase", "roll_clamp_deg")).is_equal(30.0)
	assert_float(_t.num("chase", "roll_fade_lo_deg")).is_equal(90.0)
	assert_float(_t.num("chase", "roll_fade_hi_deg")).is_equal(150.0)
	assert_float(cos(deg_to_rad(_t.num("chase", "vertical_lo_deg")))).is_equal_approx(0.8191520442889918, 1e-9)
	assert_float(cos(deg_to_rad(_t.num("chase", "vertical_hi_deg")))).is_equal_approx(0.9659258262890683, 1e-9)
	# The recorded roll clamp and fades are what CamMath.roll_target applies.
	assert_float(CamMath.roll_target(deg_to_rad(80.0), 1.0)).is_equal_approx(deg_to_rad(_t.num("chase", "roll_clamp_deg")), 1e-6)
	assert_float(CamMath.roll_target(deg_to_rad(_t.num("chase", "roll_fade_hi_deg")), 1.0)).is_equal_approx(0.0, 1e-6)


func test_orbit_values_match_orbit_math_and_controller() -> void:
	var pairs: Dictionary = {
		"a_floor_m": OrbitMath.A_FLOOR, "a_clearance_m": OrbitMath.A_CLEARANCE, "a_max_m": OrbitMath.A_MAX,
		"tactical_a_max_m": OrbitMath.TACTICAL_A_MAX, "theta_base_deg": OrbitMath.THETA_BASE_DEG,
		"theta_rise_deg": OrbitMath.THETA_RISE_DEG, "theta_min_deg": OrbitMath.THETA_MIN_DEG,
		"theta_max_deg": OrbitMath.THETA_MAX_DEG, "z_rise_lo": OrbitMath.Z_RISE_LO, "z_rise_hi": OrbitMath.Z_RISE_HI,
		"z_delta_fade_hi": OrbitMath.Z_DELTA_FADE_HI, "delta_min_deg": OrbitMath.DELTA_MIN_DEG,
		"delta_max_deg": OrbitMath.DELTA_MAX_DEG, "pan_speed_per_m": OrbitMath.PAN_SPEED_PER_M,
		"tau_zoom_s": OrbitController.TAU_ZOOM, "tau_fling_s": OrbitController.TAU_FLING,
		"fling_stop_rad_s": OrbitController.FLING_STOP, "tau_north_s": OrbitController.TAU_NORTH,
		"polar_cap_deg": OrbitController.POLAR_CAP_DEG, "resume_err_deg": OrbitController.RESUME_ERR_DEG,
		"compass_time_s": OrbitController.COMPASS_TIME, "tau_follow_s": OrbitController.TAU_FOLLOW,
		"home_altitude_m": OrbitController.HOME_ALTITUDE, "dive_altitude_m": OrbitController.DIVE_ALTITUDE,
		"dive_time_s": OrbitController.DIVE_TIME,
	}
	for key: String in pairs:
		var want: float = pairs[key]
		assert_float(_t.num("orbit", key)).override_failure_message(key).is_equal(want)


func test_transition_durations_follow_06() -> void:
	var tr: Dictionary = _t.section("transitions")
	assert_float(Sux2Tuning.as_num(tr, "possess_s")).is_equal(0.5)
	assert_float(Sux2Tuning.as_num(tr, "release_s")).is_equal(0.6)
	assert_float(Sux2Tuning.as_num(tr, "peek_s")).is_equal(0.3)
	assert_float(Sux2Tuning.as_num(tr, "snap_s")).is_equal(0.35)
	assert_float(Sux2Tuning.as_num(tr, "jump_max_s")).is_equal(1.0)
	assert_float(Sux2Tuning.as_num(tr, "reduced_motion_s")).is_equal(0.2)
	assert_float(Sux2Tuning.as_num(tr, "reduced_motion_black")).is_equal(0.6)
