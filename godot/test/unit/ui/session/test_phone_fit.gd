extends GdUnitTestSuite
## UX-42: on a phone's canvas (844x390 du, 06 s4.1: 1 du = 1 pt) every control of Save/Load, Pause and the main menu
## can be reached, and Back is on screen.

const PHONE: Vector2 = Vector2(844.0, 390.0)


func _on_phone(path: String) -> Control:
	var frame: Control = auto_free(Control.new()) as Control
	frame.size = PHONE
	add_child(frame)
	var s: Control = (load(path) as PackedScene).instantiate() as Control
	frame.add_child(s)
	return s


func _frames() -> void:
	for _i: int in 4:
		await get_tree().process_frame


## Inside the canvas, or inside a scroll list that is.
func _assert_reachable(s: Control) -> void:
	var canvas: Rect2 = Rect2(Vector2.ZERO, PHONE)
	for n: Node in s.find_children("*", "Button", true, false):
		var b: Button = n as Button
		if not b.is_visible_in_tree():
			continue
		var held: Control = b
		var p: Node = b.get_parent()
		while p != s:
			if p is ScrollContainer:
				held = p as Control
			p = p.get_parent()
		assert_bool(canvas.encloses(held.get_global_rect())).override_failure_message(
				"%s at %s" % [b.text, held.get_global_rect()]).is_true()


func test_save_load_scrolls_its_list_and_keeps_back_and_the_notice_on_screen() -> void:
	var s: SaveLoadScreen = _on_phone("res://scenes/ui/screens/save_load.tscn") as SaveLoadScreen
	var rows: Array[Dictionary] = []
	for id: StringName in [&"autosave", &"slot1", &"slot2", &"slot3", &"quick"]:
		rows.append({"id": id, "state": SaveLoadModel.RowState.DAMAGED})
	s.enter({"mode": "save", "rows": rows})
	s.show_notice(&"ui.save.mission_changed")
	await _frames()
	_assert_reachable(s)
	assert_bool(Rect2(Vector2.ZERO, PHONE).encloses(s.notice.get_global_rect())).is_true()


func test_pause_shows_every_item() -> void:
	var s: PauseScreen = _on_phone("res://scenes/ui/screens/pause.tscn") as PauseScreen
	s.configure(PauseModel.items(false, true, PauseModel.SCOPE_IN_PROCESS, false))
	await _frames()
	_assert_reachable(s)


func test_the_main_menu_shows_every_item_with_load_game() -> void:
	var s: MainMenuScreen = _on_phone("res://scenes/ui/screens/main_menu.tscn") as MainMenuScreen
	s.enter({"continue_available": true, "saves_available": true, "native": true, "version": "1.0",
			"content_hash": "abcdef012345", "git_sha": "abc1234"})
	await _frames()
	assert_object(s.button_of(MenuModel.LOAD)).is_not_null()
	_assert_reachable(s)
