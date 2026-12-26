extends GdUnitTestSuite
## UX-42: Save/Load list rules and the screen: confirm on overwrite, reasons under unusable slots, pad focus.


func _rows() -> Array[Dictionary]:
	return [
		{"id": &"autosave", "state": SaveLoadModel.RowState.OK, "map": &"cradle", "players": 2, "tick": 2700, "tick_hz": 30, "unix": 0},
		{"id": &"slot1", "state": SaveLoadModel.RowState.INCOMPATIBLE},
		{"id": &"slot2", "state": SaveLoadModel.RowState.DAMAGED},
		{"id": &"slot3", "state": SaveLoadModel.RowState.EMPTY},
	]


func _screen(mode: String) -> SaveLoadScreen:
	var s: SaveLoadScreen = auto_free((load("res://scenes/ui/screens/save_load.tscn") as PackedScene).instantiate()) as SaveLoadScreen
	add_child(s)
	s.enter({"mode": mode, "rows": _rows(), "in_match": true})
	return s


func test_row_states_mirror_the_store() -> void:
	assert_int(SaveLoadModel.RowState.OK).is_equal(MatchSaves.State.OK)
	assert_int(SaveLoadModel.RowState.DAMAGED).is_equal(MatchSaves.State.DAMAGED)
	assert_int(SaveLoadModel.RowState.INCOMPATIBLE).is_equal(MatchSaves.State.INCOMPATIBLE)
	assert_int(SaveLoadModel.RowState.EMPTY).is_equal(MatchSaves.State.EMPTY)
	assert_int(SaveLoadModel.match_seconds(_rows()[0])).is_equal(90)


func test_only_a_usable_slot_loads_and_the_others_say_why() -> void:
	var s: SaveLoadScreen = _screen("load")
	assert_bool(s.button_of(&"autosave").disabled).is_false()
	assert_bool(s.button_of(&"slot1").disabled).is_true()
	assert_bool(s.button_of(&"slot3").disabled).is_true()
	var lines: PackedStringArray = PackedStringArray()
	for l: Node in s.find_children("*", "Label", true, false):
		var _a: bool = lines.append((l as Label).text)
	assert_array(Array(lines)).contains([tr(&"ui.save.incompatible"), tr(&"ui.save.damaged")])
	assert_str(tr(&"ui.save.incompatible")).is_not_equal("ui.save.incompatible")
	assert_str(tr(&"ui.save.damaged")).is_not_equal("ui.save.damaged")
	assert_str(s.button_of(&"autosave").text).contains("1:30")
	assert_object(s.initial_focus()).is_same(s.button_of(&"autosave"))


func test_overwriting_takes_two_presses_and_an_empty_slot_one() -> void:
	var s: SaveLoadScreen = _screen("save")
	var got: Array[StringName] = []
	ScreenKit.on(s.slot_chosen, func(id: StringName) -> void: got.append(id))
	s.button_of(&"slot3").pressed.emit()
	assert_array(got).is_equal([&"slot3"])
	var before: String = s.button_of(&"slot2").text
	s.button_of(&"slot2").pressed.emit()
	assert_str(s.button_of(&"slot2").text).is_not_equal(before)
	s.button_of(&"slot1").pressed.emit()                        # another row disarms the first
	assert_str(s.button_of(&"slot2").text).is_equal(before)
	s.button_of(&"slot1").pressed.emit()
	assert_array(got).is_equal([&"slot3", &"slot1"])


func test_back_and_button_sizes() -> void:
	var s: SaveLoadScreen = _screen("save")
	var back: Array[bool] = [false]
	ScreenKit.on(s.back_requested, func() -> void: back[0] = true)
	assert_bool(s.handle_back()).is_true()
	assert_bool(back[0]).is_true()
	for b: Node in s.find_children("*", "Button", true, false):
		assert_float((b as Button).custom_minimum_size.y).is_greater_equal(ScreenParams.param("button_h_du"))
		assert_int((b as Button).focus_mode).is_equal(Control.FOCUS_ALL)


func test_a_row_with_its_own_reason_shows_that_line() -> void:
	var s: SaveLoadScreen = _screen("load")
	var rows: Array[Dictionary] = [{"id": &"slot1", "state": SaveLoadModel.RowState.INCOMPATIBLE, "reason": &"ui.save.mission_changed"}]
	s.set_rows(rows)
	var lines: PackedStringArray = PackedStringArray()
	for l: Node in s.find_children("*", "Label", true, false):
		var _a: bool = lines.append((l as Label).text)
	assert_array(Array(lines)).contains([tr(&"ui.save.mission_changed")])
	assert_array(Array(lines)).not_contains([tr(&"ui.save.incompatible")])
	assert_bool(s.button_of(&"slot1").disabled).is_true()
