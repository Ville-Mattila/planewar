extends GdUnitTestSuite
## UX-28 touch layout maths: the s4.3 table, editor limits, mirror, right-half budget, spacing.


func test_default_centres_match_the_s4_3_table_within_1_du() -> void:
	var l: Dictionary = TouchLayout.default_layout()
	var ref: Vector2 = TouchLayout.ref_size()
	assert_vector(ref).is_equal(Vector2(720.0, 340.0))
	# FIRE centre (-76, -76) from the bottom-right corner, BOMB (-184, -44), RELEASE (-76, -236), stick zone centre x 172.
	assert_vector(TouchLayout.center_of(l, &"fire")).is_equal_approx(Vector2(644.0, 264.0), Vector2(1.0, 1.0))
	assert_vector(TouchLayout.center_of(l, &"bomb")).is_equal_approx(Vector2(536.0, 296.0), Vector2(1.0, 1.0))
	assert_vector(TouchLayout.center_of(l, &"release")).is_equal_approx(Vector2(644.0, 104.0), Vector2(1.0, 1.0))
	assert_vector(TouchLayout.center_of(l, &"brake")).is_equal_approx(Vector2(544.0, 156.0), Vector2(1.0, 1.0))
	assert_vector(TouchLayout.center_of(l, &"stick")).is_equal_approx(Vector2(172.0, 220.0), Vector2(1.0, 1.0))
	# Thrust slider: x 8, y -260, 56 x 244 -> rect from (8, 80).
	var slider: Rect2 = TouchLayout.rect_of(l, &"throttle")
	assert_vector(slider.position).is_equal_approx(Vector2(8.0, 80.0), Vector2(1.0, 1.0))
	assert_vector(slider.size).is_equal(Vector2(56.0, 244.0))


func test_default_layout_meets_the_right_half_budget_and_spacing() -> void:
	var l: Dictionary = TouchLayout.default_layout()
	assert_int(TouchLayout.right_half_count(l)).is_equal(6)
	assert_int(TouchLayout.right_half_count(l)).is_less_equal(int(TouchLayout.param("max_right_half")))
	assert_array(TouchLayout.spacing_violations(l)).is_empty()


func test_scale_and_opacity_clamp_to_the_editor_limits() -> void:
	var l: Dictionary = TouchLayout.with_scale(TouchLayout.default_layout(), &"fire", 9.0)
	assert_float(TouchLayout.scale_of(l, &"fire")).is_equal(1.5)
	l = TouchLayout.with_scale(l, &"fire", 0.1)
	assert_float(TouchLayout.scale_of(l, &"fire")).is_equal(0.75)
	l = TouchLayout.with_opacity(l, &"fire", 0.0)
	assert_float(TouchLayout.opacity_of(l, &"fire")).is_equal(0.3)
	l = TouchLayout.with_opacity(l, &"fire", 5.0)
	assert_float(TouchLayout.opacity_of(l, &"fire")).is_equal(1.0)


func test_size_never_drops_below_the_touch_target_floors() -> void:
	var l: Dictionary = TouchLayout.default_layout()
	for id: StringName in TouchLayout.control_ids():
		l = TouchLayout.with_scale(l, id, 0.75)
	# 56 du buttons stay at 44 or more, primary controls (FIRE, BOMB, stick) at 64 or more (A11Y-05).
	assert_float(TouchLayout.size_of(l, &"boost").x).is_greater_equal(44.0)
	assert_float(TouchLayout.size_of(l, &"throttle").x).is_greater_equal(44.0)
	assert_float(TouchLayout.size_of(l, &"bomb").x).is_greater_equal(64.0)
	assert_float(TouchLayout.size_of(l, &"fire").x).is_greater_equal(64.0)
	assert_float(TouchLayout.size_of(l, &"fire").x).is_equal(72.0)
	l = TouchLayout.with_scale(l, &"fire", 1.5)
	assert_float(TouchLayout.size_of(l, &"fire").x).is_equal(144.0)


func test_mirror_flips_every_centre_about_the_middle() -> void:
	var l: Dictionary = TouchLayout.with_mirror(TouchLayout.default_layout(), true)
	assert_vector(TouchLayout.center_of(l, &"fire")).is_equal_approx(Vector2(76.0, 264.0), Vector2(1.0, 1.0))
	assert_int(TouchLayout.right_half_count(l)).is_equal(2)
	# A drag to the right in the mirrored layout moves the box right on screen.
	var m: Dictionary = TouchLayout.moved(l, &"fire", Vector2(20.0, 0.0))
	assert_float(TouchLayout.center_of(m, &"fire").x).is_equal_approx(96.0, 0.01)


func test_move_stays_inside_the_safe_rect() -> void:
	var l: Dictionary = TouchLayout.moved(TouchLayout.default_layout(), &"fire", Vector2(900.0, 900.0))
	var r: Rect2 = TouchLayout.rect_of(l, &"fire")
	assert_float(r.end.x).is_less_equal(720.0 + 0.01)
	assert_float(r.end.y).is_less_equal(340.0 + 0.01)
	l = TouchLayout.moved(l, &"fire", Vector2(-2000.0, -2000.0))
	assert_float(TouchLayout.rect_of(l, &"fire").position.x).is_greater_equal(-0.01)
	assert_float(TouchLayout.rect_of(l, &"fire").position.y).is_greater_equal(-0.01)


func test_a_move_that_exceeds_the_right_half_budget_is_refused() -> void:
	var base: Dictionary = TouchLayout.default_layout()
	var l: Dictionary = TouchLayout.moved(base, &"stick", Vector2(300.0, 0.0))   # 7th control on the right: allowed
	assert_int(TouchLayout.right_half_count(l)).is_equal(7)
	var refused: Dictionary = TouchLayout.moved(l, &"throttle", Vector2(500.0, 0.0))   # an 8th: refused
	assert_dict(refused).is_equal(l)


func test_close_controls_are_flagged() -> void:
	var l: Dictionary = TouchLayout.moved(TouchLayout.default_layout(), &"boost", Vector2(0.0, 40.0))
	assert_array(TouchLayout.spacing_violations(l)).is_not_empty()


func test_sanitize_drops_unknown_ids_and_bad_values() -> void:
	var bad: Dictionary = {"mirror": "yes", "controls": {"fire": {"dx": "x", "scale": 99}, "nope": {"dx": 1}}}
	var s: Dictionary = TouchLayout.sanitize(bad)
	assert_bool(TouchLayout.is_mirrored(s)).is_false()
	var cs: Dictionary = s["controls"]
	assert_bool(cs.has("nope")).is_false()
	assert_float(TouchLayout.scale_of(s, &"fire")).is_equal(1.5)
	assert_dict(TouchLayout.sanitize(7)).is_equal(TouchLayout.default_layout())
