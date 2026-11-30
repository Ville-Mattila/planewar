extends GdUnitTestSuite
## UX-53 (A11Y-13 follow-up to UX-50): scroll-hosted focusable rows get inner padding >= the focus stylebox's
## expand_margin, read from the theme, so the offset focus ring is not clipped by the ScrollContainer.

const THEME_PATH: String = "res://assets/ui/theme_pw.tres"


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	var _l: String = LocaleSelect.apply("en")


func _focus_expand() -> int:
	var sb: StyleBoxFlat = (load(THEME_PATH) as Theme).get_stylebox("focus", "Button") as StyleBoxFlat
	assert_object(sb).is_not_null()
	return int(sb.expand_margin_left)


func test_pad_of_focus_style_is_its_expand_margin() -> void:
	var sb: StyleBoxFlat = (load(THEME_PATH) as Theme).get_stylebox("focus", "Button") as StyleBoxFlat
	assert_int(ScreenKit.focus_pad_of(sb)).is_greater(0)
	assert_int(ScreenKit.focus_pad_of(sb)).is_equal(_focus_expand())


func test_pad_is_zero_without_a_focus_style() -> void:
	assert_int(ScreenKit.focus_pad_of(null)).is_equal(0)
	assert_int(ScreenKit.focus_pad_of(StyleBoxEmpty.new())).is_equal(0)


func test_padded_wrapper_sets_every_side_to_the_pad() -> void:
	var host: Control = Control.new()
	add_child(host)
	var content: VBoxContainer = VBoxContainer.new()
	var m: MarginContainer = ScreenKit.padded_for_focus(host, content)
	add_child(m)
	var pad: int = ScreenKit.focus_pad(host)
	for side: StringName in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		assert_int(m.get_theme_constant(side)).is_equal(pad)
	assert_object(m.get_child(0)).is_same(content)


func test_remap_rows_are_padded_by_the_focus_expand_margin() -> void:
	var s: RemapScreen = (load("res://scenes/ui/screens/remap.tscn") as PackedScene).instantiate() as RemapScreen
	s.model = RemapModel.new(BindingStore.new("user://test_scroll_pad/input_map.cfg"))
	add_child(s)
	var scroll: ScrollContainer = _find_scroll(s)
	assert_object(scroll).is_not_null()
	var m: MarginContainer = scroll.get_child(0) as MarginContainer
	assert_object(m).is_not_null()
	var need: int = _focus_expand()
	assert_int(m.get_theme_constant(&"margin_left")).is_greater_equal(need)
	assert_int(m.get_theme_constant(&"margin_right")).is_greater_equal(need)
	assert_int(m.get_theme_constant(&"margin_top")).is_greater_equal(need)
	assert_int(m.get_theme_constant(&"margin_bottom")).is_greater_equal(need)


func _find_scroll(root: Node) -> ScrollContainer:
	for c: Node in root.get_children():
		if c is ScrollContainer:
			return c as ScrollContainer
		var found: ScrollContainer = _find_scroll(c)
		if found != null:
			return found
	return null
