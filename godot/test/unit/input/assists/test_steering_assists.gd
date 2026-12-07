extends GdUnitTestSuite
## Unit tests for ArcadeSteer and MouseAim (06 s3.5): pure steering mappings, PilotInput signs.

const F: Vector3 = Vector3(0.0, 0.0, -1.0)


func test_arcade_stick_right_banks_right_and_yaws_right() -> void:
	var out: PilotInput = PilotInput.new()
	ArcadeSteer.apply(Vector2(1.0, 0.0), 0.0, out)
	assert_float(out.roll).is_equal(1.0)            # (70 deg - 0) / 35 deg clamps to 1
	assert_float(out.yaw).is_equal_approx(-0.3, 0.0001)   # + is nose left, so a right turn is negative
	assert_float(out.pitch).is_equal(0.0)           # no pull while level


func test_arcade_roll_settles_at_target_bank() -> void:
	var out: PilotInput = PilotInput.new()
	ArcadeSteer.apply(Vector2(0.5, 0.0), deg_to_rad(35.0), out)   # target 35 deg, already there
	assert_float(out.roll).is_equal_approx(0.0, 0.0001)


func test_arcade_pulls_into_the_turn_once_banked() -> void:
	var out: PilotInput = PilotInput.new()
	ArcadeSteer.apply(Vector2(1.0, 0.0), deg_to_rad(45.0), out)
	assert_float(out.pitch).is_equal_approx(0.6, 0.0001)
	ArcadeSteer.apply(Vector2(-1.0, 0.2), deg_to_rad(-90.0), out)
	assert_float(out.pitch).is_equal_approx(0.8, 0.0001)   # 0.2 + 0.6 * 1 * clamp(2)
	ArcadeSteer.apply(Vector2(0.0, 1.0), deg_to_rad(45.0), out)
	assert_float(out.pitch).is_equal(1.0)


func test_mouse_aim_target_ahead_gives_zero_axes() -> void:
	var out: PilotInput = PilotInput.new()
	MouseAim.steer(F, Basis.IDENTITY, 0.0, 0.0, 0.0, out)
	assert_float(out.pitch).is_equal_approx(0.0, 0.0001)
	assert_float(out.yaw).is_equal_approx(0.0, 0.0001)
	assert_float(out.roll).is_equal_approx(0.0, 0.0001)


func test_mouse_aim_target_right_yaws_right_and_rolls_right() -> void:
	var out: PilotInput = PilotInput.new()
	var a: Vector3 = Vector3(0.5, 0.0, -1.0).normalized()
	MouseAim.steer(a, Basis.IDENTITY, 0.0, 0.0, 0.0, out)
	assert_float(out.yaw).is_less(0.0)
	assert_float(out.roll).is_equal(0.0)   # ay = 0: not above the wing plane, so it levels
	var up_right: Vector3 = Vector3(0.5, 0.5, -1.0).normalized()
	MouseAim.steer(up_right, Basis.IDENTITY, 0.0, 0.0, 0.0, out)
	assert_float(out.roll).is_greater(0.0)
	assert_float(out.pitch).is_greater(0.0)


func test_mouse_aim_levels_when_aim_is_close() -> void:
	var out: PilotInput = PilotInput.new()
	MouseAim.steer(F, Basis.IDENTITY, deg_to_rad(20.0), 0.0, 0.0, out)
	assert_float(out.roll).is_equal_approx(-0.5, 0.0001)   # -phi / 40 deg


func test_mouse_aim_roll_key_overrides_and_yaw_key_adds() -> void:
	var out: PilotInput = PilotInput.new()
	MouseAim.steer(F, Basis.IDENTITY, 0.0, -1.0, 0.5, out)
	assert_float(out.roll).is_equal(-1.0)
	assert_float(out.yaw).is_equal_approx(0.5, 0.0001)


func test_rotate_aim_mouse_right_turns_right_at_012_deg_per_px() -> void:
	var a: Vector3 = MouseAim.rotate_aim(F, Vector3.UP, Vector2(100.0, 0.0), false)
	assert_float(a.x).is_equal_approx(sin(deg_to_rad(12.0)), 0.0001)
	assert_float(a.dot(F)).is_equal_approx(cos(deg_to_rad(12.0)), 0.0001)


func test_rotate_aim_mouse_up_raises_and_invert_flips() -> void:
	assert_float(MouseAim.rotate_aim(F, Vector3.UP, Vector2(0.0, -50.0), false).y).is_greater(0.0)
	assert_float(MouseAim.rotate_aim(F, Vector3.UP, Vector2(0.0, -50.0), true).y).is_less(0.0)


func test_rotate_aim_pitch_clamps_at_85_degrees() -> void:
	var a: Vector3 = MouseAim.rotate_aim(F, Vector3.UP, Vector2(0.0, -5000.0), false)
	assert_float(a.y).is_equal_approx(sin(deg_to_rad(85.0)), 0.0001)
	var b: Vector3 = MouseAim.rotate_aim(F, Vector3.UP, Vector2(0.0, 5000.0), false)
	assert_float(b.y).is_equal_approx(-sin(deg_to_rad(85.0)), 0.0001)
	assert_float(a.length()).is_equal_approx(1.0, 0.0001)
