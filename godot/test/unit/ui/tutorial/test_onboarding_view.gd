extends GdUnitTestSuite
## UX-36: the prompt scene: layout at the three sizes, escalation display, touch and pad skip.

const SIZES: Array[Vector2] = [Vector2(800, 360), Vector2(1280, 720), Vector2(1280, 800)]


func before() -> void:
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	TranslationServer.set_locale("en")


func _make(kind: int) -> Array:
	var view: OnboardingPromptView = auto_free((load("res://scenes/ui/onboarding_prompt.tscn") as PackedScene).instantiate())
	add_child(view)
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.size = Vector2(800, 360)
	var p: OnboardingPrompter = OnboardingPrompter.new(&"m01_landfall", FunnelSink.new(), kind)
	view.bind(p)
	p.start()
	return [view, p]


func test_layout_stays_inside_and_skip_left_of_centre() -> void:
	for s: Vector2 in SIZES:
		var card: Rect2 = OnboardingPromptView.card_rect(s)
		var skip: Rect2 = OnboardingPromptView.skip_rect(s)
		assert_bool(Rect2(Vector2.ZERO, s).encloses(card)).is_true()
		assert_bool(Rect2(Vector2.ZERO, s).encloses(skip)).is_true()
		assert_float(skip.get_center().x).is_less(s.x * 0.5)
		assert_float(skip.size.y).is_greater_equal(44.0)
	assert_int(OnboardingPromptView.font_size()).is_greater_equal(9)


func test_text_fits_the_card_in_every_class() -> void:
	var font: Font = ThemeDB.get_project_theme().default_font
	var width: float = OnboardingBeats.num("card_w_du") - OnboardingBeats.num("pad_du") * 3.0 - OnboardingBeats.num("icon_du")
	for m: StringName in OnboardingBeats.mission_ids():
		for s: OnboardingStep in OnboardingBeats.steps(m):
			for kind: int in 3:
				var t: String = OnboardingText.prompt(m, s, s.total, kind, &"ps", null)
				var h: float = font.get_multiline_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, width, OnboardingPromptView.font_size()).y
				assert_float(h).override_failure_message(t).is_less_equal(OnboardingBeats.num("card_h_du"))


func test_skip_appears_at_90_seconds_and_clicks() -> void:
	var made: Array = _make(InputClass.Kind.POINTER)
	var view: OnboardingPromptView = made[0]
	var p: OnboardingPrompter = made[1]
	assert_bool(view.visible).is_true()
	assert_str(view.text()).contains("take off")
	assert_bool(view.skip_button().visible).is_false()
	p.advance(90.0)
	assert_bool(view.skip_button().visible).is_true()
	view.skip_button().pressed.emit()
	assert_str(String(p.current().id)).is_equal("climb")


func test_touch_skip_with_two_other_fingers_down() -> void:
	var made: Array = _make(InputClass.Kind.TOUCH)
	var view: OnboardingPromptView = made[0]
	var p: OnboardingPrompter = made[1]
	p.advance(90.0)
	var centre: Vector2 = view.skip_button().get_global_rect().get_center()
	_touch(view, 0, true, Vector2(100, 300))          # stick
	_touch(view, 1, true, Vector2(700, 300))          # FIRE
	_touch(view, 2, true, centre)
	_touch(view, 0, false, Vector2(100, 300))
	assert_str(String(p.current().id)).is_equal("take_off")
	_touch(view, 2, false, centre)
	assert_str(String(p.current().id)).is_equal("climb")


func test_pad_hold_skips_and_anchor_override() -> void:
	var made: Array = _make(InputClass.Kind.GAMEPAD)
	var view: OnboardingPromptView = made[0]
	var p: OnboardingPrompter = made[1]
	p.advance(90.0)
	var b: InputEventJoypadButton = InputEventJoypadButton.new()
	b.button_index = OnboardingText.skip_button() as JoyButton
	b.pressed = true
	view._input(b)
	p.advance(1.0)
	assert_str(String(p.current().id)).is_equal("climb")
	assert_vector(view.anchor_point(&"centre")).is_equal(view.size * 0.5)
	view.set_anchor_point(&"centre", Vector2(10, 20))
	assert_vector(view.anchor_point(&"centre")).is_equal(Vector2(10, 20))


func test_reduced_motion_holds_the_pulse_still() -> void:
	var view: OnboardingPromptView = _make(InputClass.Kind.TOUCH)[0]
	var moving: float = view.pulse_alpha(0.5, OnboardingPrompter.Level.ARROW)
	assert_float(moving).is_less(1.0)
	view.reduced_motion = true
	assert_float(view.pulse_alpha(0.5, OnboardingPrompter.Level.ARROW)).is_equal(1.0)


func test_invert_note_shows_and_fits() -> void:
	var made: Array = _make(InputClass.Kind.GAMEPAD)
	var view: OnboardingPromptView = made[0]
	var p: OnboardingPrompter = made[1]
	p.objective_done(&"o_take_off")
	assert_str(view.note_text()).is_equal("")
	var _inv: bool = p.on_pitch(-1.0)
	assert_str(view.note_text()).contains("Invert pitch is on")
	var font: Font = ThemeDB.get_project_theme().default_font
	var w: float = font.get_string_size(view.note_text(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, OnboardingPromptView.font_size()).x
	assert_float(w).is_less_equal(OnboardingBeats.num("card_w_du") - OnboardingBeats.num("pad_du") * 2.0)


func test_changing_the_glyph_set_updates_the_skip_text() -> void:
	var view: OnboardingPromptView = _make(InputClass.Kind.GAMEPAD)[0]
	view.glyph_set = &"ps"
	assert_str(view.skip_button().text).starts_with("[R3]")


func test_hides_when_the_mission_ends() -> void:
	var made: Array = _make(InputClass.Kind.TOUCH)
	var view: OnboardingPromptView = made[0]
	(made[1] as OnboardingPrompter).finish("quit")
	assert_bool(view.visible).is_false()
	assert_str(view.text()).is_equal("")


func _touch(view: OnboardingPromptView, index: int, pressed: bool, at: Vector2) -> void:
	var t: InputEventScreenTouch = InputEventScreenTouch.new()
	t.index = index
	t.pressed = pressed
	t.position = at
	view._input(t)
