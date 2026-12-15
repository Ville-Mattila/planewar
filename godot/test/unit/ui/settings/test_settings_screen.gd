extends GdUnitTestSuite
## UX-28 settings screen: every tab builds, rows write through the store, ranked locks show disabled with a reason,
## pad-only navigation, 9 du / 44 du floors, the touch layout editor.

const TMP: String = "user://test_settings_screen/settings.cfg"
const SCENE: String = "res://scenes/ui/screens/settings.tscn"


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	var _l: String = LocaleSelect.apply("en")


func after_test() -> void:
	if FileAccess.file_exists(TMP):
		var _e: Error = DirAccess.remove_absolute(TMP)


func _screen(ranked: bool = false, signed_in: bool = false) -> SettingsScreen:
	var store: SettingsStore = SettingsStore.new(TMP)
	store.ranked = ranked
	var s: SettingsScreen = (load(SCENE) as PackedScene).instantiate() as SettingsScreen
	add_child(s)
	s.enter({"store": store, "signed_in": signed_in, "version": "1.2.3"})
	return s


func _walk(node: Node, out: Array[Control]) -> void:
	for c: Node in node.get_children():
		if c is Control:
			out.append(c as Control)
		_walk(c, out)


func test_scene_instantiates_with_an_initial_focus_and_every_tab() -> void:
	var s: SettingsScreen = _screen()
	assert_object(s.initial_focus()).is_not_null()
	for id: StringName in SettingsDefs.tabs():
		assert_object(s.tab_button(id)).is_not_null()
		s.show_tab(id)
		assert_bool(s.tab_button(id).button_pressed).is_true()
		var all: Array[Control] = []
		_walk(s, all)
		for c: Control in all:
			if c is Button and c.is_visible_in_tree():
				assert_float(c.custom_minimum_size.y).is_greater_equal(ScreenParams.param("button_h_du"))
			if c is Label and c.is_visible_in_tree():
				assert_int(c.get_theme_font_size(&"font_size")).is_greater_equal(int(HudMath.param("font_du_min")))
	s.free()


func test_every_row_is_reachable_by_focus_and_writes_through() -> void:
	var s: SettingsScreen = _screen()
	for id: StringName in SettingsDefs.tabs():
		s.show_tab(id)
		for k: StringName in SettingsDefs.keys_of(id):
			if SettingsDefs.kind(k) == SettingsDefs.KIND_LAYOUT:
				continue
			var c: Control = s.control_of(k)
			if str(SettingsDefs.entry(k).get("platform", "")) == "desktop" and Config.is_mobile():
				continue
			assert_object(c).override_failure_message("no control for " + String(k)).is_not_null()
			assert_int(c.focus_mode).is_equal(Control.FOCUS_ALL)
	s.show_tab(&"audio")
	var slider: HSlider = s.control_of(&"vol_music") as HSlider
	slider.value = 0.4
	assert_float(s.store.get_float(&"vol_music")).is_equal_approx(0.4, 0.001)
	s.show_tab(&"graphics")
	var tier: OptionButton = s.control_of(&"quality_tier") as OptionButton
	tier.select(3)
	tier.item_selected.emit(3)
	assert_str(s.store.get_str(&"quality_tier")).is_equal("high")
	var reloaded: SettingsStore = SettingsStore.new(TMP)
	assert_int(reloaded.load_file()).is_equal(OK)
	assert_str(reloaded.get_str(&"quality_tier")).is_equal("high")
	assert_float(reloaded.get_float(&"vol_music")).is_equal_approx(0.4, 0.001)
	s.free()


func test_pad_only_focus_walk_reaches_every_enabled_control_of_each_tab() -> void:
	var s: SettingsScreen = _screen(true, true)
	for id: StringName in SettingsDefs.tabs():
		s.show_tab(id)
		var all: Array[Control] = []
		_walk(s.get_child(1), all)    # the margin container with the tabs and rows
		var want: Array[Control] = []
		for c: Control in all:
			var off: bool = (c is BaseButton and (c as BaseButton).disabled) or (c is Slider and not (c as Slider).editable)
			if c.focus_mode == Control.FOCUS_ALL and c.is_visible_in_tree() and not off:
				want.append(c)
		var seen: Dictionary = {}
		var cur: Control = s.initial_focus()
		cur.grab_focus()
		for _i: int in all.size() + 4:
			seen[cur] = true
			var nxt: Control = cur.find_next_valid_focus()
			if nxt == null or seen.has(nxt):
				break
			cur = nxt
		for c: Control in want:
			assert_bool(seen.has(c)).override_failure_message("unreachable on %s: %s" % [id, c.name]).is_true()
	s.free()


func test_ranked_locks_are_disabled_with_a_reason() -> void:
	var s: SettingsScreen = _screen(true)
	s.show_tab(&"gameplay")
	for k: StringName in [&"assist_tier", &"auto_level", &"adjutant"]:
		var c: Control = s.control_of(k)
		assert_bool((c as BaseButton).disabled).is_true()
	var slider: HSlider = s.control_of(&"aim_assist_strength") as HSlider
	assert_bool(slider.editable).is_false()
	var reasons: int = 0
	var all: Array[Control] = []
	_walk(s, all)
	for c: Control in all:
		if c is Label and (c as Label).text == "Locked in ranked matches":
			reasons += 1
	assert_int(reasons).is_equal(8)
	assert_bool((s.control_of(&"invert_pitch") as BaseButton).disabled).is_false()
	s.free()


func test_tab_step_and_back_signals() -> void:
	var s: SettingsScreen = _screen()
	var backs: Array[int] = [0]
	s.back_requested.connect(func() -> void: backs[0] += 1)
	var rb: InputEventJoypadButton = InputEventJoypadButton.new()
	rb.pressed = true
	rb.button_index = JOY_BUTTON_RIGHT_SHOULDER
	s._input(rb)
	assert_str(String(s.tab)).is_equal("controls")
	assert_bool(s.handle_back()).is_true()
	assert_int(backs[0]).is_equal(1)
	s.free()


func test_remap_button_requests_the_remap_screen() -> void:
	var s: SettingsScreen = _screen()
	s.show_tab(&"controls")
	var hits: Array[int] = [0]
	s.remap_requested.connect(func() -> void: hits[0] += 1)
	(s.control_of(&"remap") as Button).pressed.emit()
	assert_int(hits[0]).is_equal(1)
	s.free()


func test_account_tab_guest_and_signed_in() -> void:
	var s: SettingsScreen = _screen(false, false)
	s.show_tab(&"account")
	var sign_ins: Array[int] = [0]
	s.sign_in_requested.connect(func() -> void: sign_ins[0] += 1)
	var all: Array[Control] = []
	_walk(s, all)
	var buttons: Array[Button] = []
	for c: Control in all:
		if c is Button and c.get_parent() is VBoxContainer and (c as Button).text == "Sign in":
			buttons.append(c as Button)
	assert_int(buttons.size()).is_equal(1)
	buttons[0].pressed.emit()
	assert_int(sign_ins[0]).is_equal(1)
	s.free()
	var t: SettingsScreen = _screen(false, true)
	t.show_tab(&"account")
	var deletes: Array[int] = [0]
	t.delete_account_requested.connect(func() -> void: deletes[0] += 1)
	var all2: Array[Control] = []
	_walk(t, all2)
	for c: Control in all2:
		if c is Button and (c as Button).text == "Delete account":
			(c as Button).pressed.emit()
	assert_bool(t.handle_back()).is_true()    # back closes the confirmation first
	assert_int(deletes[0]).is_equal(0)
	t.free()


func test_touch_editor_moves_resizes_and_persists() -> void:
	var s: SettingsScreen = _screen()
	s.show_tab(&"touch")
	var ed: TouchLayoutEditor = s.editor()
	assert_object(ed).is_not_null()
	ed.select(&"fire")
	ed.nudge_selected(&"left")
	assert_float(TouchLayout.offset_of(ed.layout, &"fire").x).is_equal(-TouchLayout.param("nudge_du"))
	var stored: Dictionary = TouchLayout.sanitize(s.store.get_value(&"touch_layout"))
	assert_float(TouchLayout.offset_of(stored, &"fire").x).is_equal(-8.0)
	# Dragging with the pointer on the preview picks the box under it and moves it.
	var p: TouchLayoutPreview = ed.preview()
	var at: Vector2 = TouchLayout.center_of(ed.layout, &"bomb") * p.zoom
	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = at
	p._gui_input(press)
	assert_str(String(ed.selected)).is_equal("bomb")
	var drag: InputEventMouseMotion = InputEventMouseMotion.new()
	drag.relative = Vector2(0.0, -12.0 * p.zoom)
	p._gui_input(drag)
	assert_float(TouchLayout.offset_of(ed.layout, &"bomb").y).is_equal_approx(-12.0, 0.01)
	# A second finger does not steal the drag.
	var second: InputEventScreenTouch = InputEventScreenTouch.new()
	second.pressed = true
	second.index = 1
	second.position = TouchLayout.center_of(ed.layout, &"dock") * p.zoom
	p._gui_input(second)
	assert_str(String(ed.selected)).is_equal("bomb")
	var up: InputEventMouseButton = InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	p._gui_input(up)
	ed._mirror.button_pressed = true
	assert_bool(TouchLayout.is_mirrored(TouchLayout.sanitize(s.store.get_value(&"touch_layout")))).is_true()
	s.free()


func test_locale_change_retranslates_the_screen() -> void:
	var s: SettingsScreen = _screen()
	s.show_tab(&"language")
	assert_str(s.tab_button(&"language").text).is_equal("Language")
	var tr_fi: Translation = Translation.new()
	tr_fi.locale = "fi"
	tr_fi.add_message(&"ui.settings.tab.gameplay", "Pelaaminen")
	TranslationServer.add_translation(tr_fi)
	var _l: String = LocaleSelect.apply("fi")
	var _ok: bool = s.store.set_value(&"locale", "fi")
	await await_idle_frame()
	assert_str(s.tab_button(&"gameplay").text).is_equal("Pelaaminen")
	var _back: String = LocaleSelect.apply("en")
	TranslationServer.remove_translation(tr_fi)
	s.free()


func test_slider_value_labels_never_wrap() -> void:
	var s: SettingsScreen = _screen()
	s.show_tab(&"audio")
	var slider: Control = s.control_of(&"vol_music")
	var shown: Label = slider.get_parent().get_child(1) as Label
	assert_int(shown.autowrap_mode).is_equal(TextServer.AUTOWRAP_OFF)
	assert_str(shown.text).is_equal("100%")
	s.free()
