extends GdUnitTestSuite
## UX-70: the Roster panel scene instantiates headless, takes focus without a pointer, refreshes at 1 Hz and a pick of a
## friendly flying row emits the possess request; every text is >= the 9 du floor.

const SCENE: String = "res://scenes/ui/roster_panel.tscn"
const DART: int = 1000


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()


func _view() -> RosterMockView:
	var v: RosterMockView = RosterMockView.new()
	v.add_player(0, 0, RosterModel.KIND_HUMAN, &"raider")
	v.add_player(1, 0, RosterModel.KIND_HUMAN, &"warden", 77, true, false, 2)
	v.add_player(2, 1, RosterModel.KIND_BOT, &"raider")
	v.units[77] = DART
	return v


func _panel(v: RosterMockView) -> RosterPanel:
	var p: RosterPanel = auto_free((load(SCENE) as PackedScene).instantiate()) as RosterPanel
	add_child(p)
	p.open(v, 0, {1: "Aino"}, {DART: "Dart"})
	return p


func test_scene_renders_one_button_per_row() -> void:
	var p: RosterPanel = _panel(_view())
	assert_bool(p.visible).is_true()
	assert_int(p.rows.size()).is_equal(3)
	assert_str(p.button_of(1).text).contains("Aino")
	assert_str(p.button_of(1).text).contains("Dart")
	assert_bool(p.button_of(1).disabled).is_false()
	assert_bool(p.button_of(0).disabled).is_true()   # the local row cannot be picked


func test_focus_starts_on_the_pickable_row_and_back_closes() -> void:
	var p: RosterPanel = _panel(_view())
	assert_object(p.initial_focus()).is_same(p.button_of(1))
	var closed: Array[int] = [0]
	p.closed.connect(func() -> void: closed[0] += 1)
	assert_bool(p.handle_back()).is_true()
	assert_bool(p.visible).is_false()
	assert_int(closed[0]).is_equal(1)
	assert_bool(p.handle_back()).is_false()


func test_picking_a_friendly_unit_emits_it_and_closes() -> void:
	var p: RosterPanel = _panel(_view())
	var got: Array[int] = []
	p.unit_picked.connect(func(id: int) -> void: got.append(id))
	p.button_of(1).pressed.emit()
	assert_array(got).is_equal([77])
	assert_bool(p.visible).is_false()


func test_unpickable_rows_do_nothing() -> void:
	var p: RosterPanel = _panel(_view())
	var got: Array[int] = []
	p.unit_picked.connect(func(id: int) -> void: got.append(id))
	assert_bool(p.pick(p.rows[0])).is_false()
	assert_bool(p.pick(p.rows[2])).is_false()
	assert_array(got).is_empty()
	assert_bool(p.visible).is_true()


func test_refresh_runs_at_one_hertz() -> void:
	var v: RosterMockView = _view()
	var p: RosterPanel = _panel(v)
	v.scores[1] = Vector2i(40, 0)
	p._process(RtsParams.param("roster_refresh_s") * 0.5)
	assert_str(p.button_of(1).text).not_contains("40")
	p._process(RtsParams.param("roster_refresh_s") * 0.6)
	assert_str(p.button_of(1).text).contains("40")


func test_text_floor() -> void:
	assert_int(ScreenKit.font_px()).is_greater_equal(int(HudMath.param("font_du_min")))
