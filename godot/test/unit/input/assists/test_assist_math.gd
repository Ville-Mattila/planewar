extends GdUnitTestSuite
## Unit tests for assists/assist_math.gd (06 s5.2 bank, s6.3 lead).


func test_bank_is_zero_when_level() -> void:
	assert_float(AssistMath.bank_angle(Basis.IDENTITY, Vector3.UP)).is_equal_approx(0.0, 0.0001)


func test_bank_positive_is_right_wing_down() -> void:
	var b: Basis = Basis(Vector3(0.0, 0.0, -1.0), deg_to_rad(40.0))
	assert_float(AssistMath.bank_angle(b, Vector3.UP)).is_equal_approx(deg_to_rad(40.0), 0.0001)


func test_pitch_angle_nose_up_is_positive() -> void:
	var b: Basis = Basis(Vector3.RIGHT, deg_to_rad(10.0))   # about right: nose up
	assert_float(AssistMath.pitch_angle(b, Vector3.UP)).is_equal_approx(deg_to_rad(10.0), 0.0001)


func test_signed_angle_left_is_positive() -> void:
	var h: Vector3 = Vector3(0.0, 0.0, -1.0)
	var left: Vector3 = Vector3(-1.0, 0.0, 0.0)
	assert_float(AssistMath.signed_angle(h, left, Vector3.UP)).is_equal_approx(PI * 0.5, 0.0001)


func test_lead_dir_for_stationary_target_points_at_it() -> void:
	var d: Vector3 = AssistMath.lead_dir(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -400.0), Vector3.ZERO, 700.0)
	assert_float(d.dot(Vector3(0.0, 0.0, -1.0))).is_equal_approx(1.0, 0.0001)


func test_lead_dir_leads_a_crossing_target() -> void:
	var d: Vector3 = AssistMath.lead_dir(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -400.0), Vector3(50.0, 0.0, 0.0), 700.0)
	assert_float(d.x).is_greater(0.0)


func test_lead_dir_zero_speed_is_zero() -> void:
	assert_vector(AssistMath.lead_dir(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -400.0), Vector3.ZERO, 0.0)).is_equal(Vector3.ZERO)
