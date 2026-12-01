extends GdUnitTestSuite
## UX-55 (A11Y-13 follow-up to UX-53): side-by-side button rows keep a separation >= focus_gap_factor x the focus
## expand_margin (ScreenKit.focus_pad), so a focused button's offset ring does not touch its neighbour's fill.

const THEME_PATH: String = "res://assets/ui/theme_pw.tres"


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	var _l: String = LocaleSelect.apply("en")


func _focus_expand() -> int:
	var sb: StyleBoxFlat = (load(THEME_PATH) as Theme).get_stylebox("focus", "Button") as StyleBoxFlat
	assert_object(sb).is_not_null()
	return int(sb.expand_margin_left)


func _remap() -> RemapScreen:
	var s: RemapScreen = (load("res://scenes/ui/screens/remap.tscn") as PackedScene).instantiate() as RemapScreen
	s.model = RemapModel.new(BindingStore.new("user://test_tab_row_gap/input_map.cfg"))
	add_child(s)
	return s


func test_factor_is_read_from_screens_json() -> void:
	assert_int(int(ScreenParams.param("focus_gap_factor"))).is_equal(2)


func test_row_gap_is_factor_times_focus_pad() -> void:
	var host: Control = Control.new()
	add_child(host)
	assert_int(ScreenKit.row_gap(host)).is_equal(2 * ScreenKit.focus_pad(host))
	assert_int(ScreenKit.row_gap(host)).is_greater_equal(2 * _focus_expand())


func test_gap_row_sets_separation_to_the_row_gap() -> void:
	var host: Control = Control.new()
	add_child(host)
	var row: HBoxContainer = ScreenKit.gap_row(host, HBoxContainer.new())
	add_child(row)
	assert_int(row.get_theme_constant(&"separation")).is_equal(ScreenKit.row_gap(host))


func test_remap_tab_row_separation_clears_the_focus_ring() -> void:
	var s: RemapScreen = _remap()
	var tabs: HBoxContainer = s.tab_row()
	assert_object(tabs).is_not_null()
	assert_int(tabs.get_child_count()).is_equal(2)
	var pad: int = ScreenKit.focus_pad(s)
	assert_int(pad).is_greater_equal(_focus_expand())
	assert_int(tabs.get_theme_constant(&"separation")).is_greater_equal(2 * pad)
