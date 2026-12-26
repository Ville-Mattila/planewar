extends GdUnitTestSuite
## UX-42 (06 s7.7): the spectator overlay's model, buttons, keys and pad.

var _overlay: SpectatorOverlay
var _got: Array = []


func before_test() -> void:
	_got = []
	_overlay = (load("res://scenes/ui/spectator_overlay.tscn") as PackedScene).instantiate() as SpectatorOverlay
	_overlay.replay = true
	add_child(_overlay)
	_overlay.step_requested.connect(func(d: int) -> void: _got.append(["step", d]))
	_overlay.free_requested.connect(func() -> void: _got.append(["free"]))
	_overlay.players_requested.connect(func() -> void: _got.append(["players"]))
	_overlay.player_picked.connect(func(s: int) -> void: _got.append(["pick", s]))
	_overlay.play_requested.connect(func() -> void: _got.append(["play"]))
	_overlay.seek_requested.connect(func(d: int) -> void: _got.append(["seek", d]))
	_overlay.speed_requested.connect(func(d: int) -> void: _got.append(["speed", d]))


func after_test() -> void:
	_overlay.queue_free()


func _key(code: Key) -> bool:
	var e: InputEventKey = InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return _overlay.handle(e)


func _pad(button: JoyButton) -> bool:
	var e: InputEventJoypadButton = InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = true
	return _overlay.handle(e)


func test_stepping_wraps_and_recovers_from_a_gone_target() -> void:
	var list: PackedInt32Array = PackedInt32Array([4, 7, 9])
	assert_int(SpectatorModel.stepped(list, 4, 1)).is_equal(7)
	assert_int(SpectatorModel.stepped(list, 9, 1)).is_equal(4)
	assert_int(SpectatorModel.stepped(list, 4, -1)).is_equal(9)
	assert_int(SpectatorModel.stepped(list, 100, 1)).is_equal(4)
	assert_int(SpectatorModel.stepped(list, 0, -1)).is_equal(9)
	assert_int(SpectatorModel.stepped(PackedInt32Array(), 4, 1)).is_equal(0)


func test_kinds_and_speeds() -> void:
	assert_int(SpectatorModel.K_SHIP).is_equal(EntityStore.K_SHIP)
	assert_int(SpectatorModel.K_GROUND).is_equal(EntityStore.K_GROUND)
	assert_float(SpectatorModel.next_speed(1.0)).is_equal(2.0)
	assert_float(SpectatorModel.next_speed(4.0)).is_equal(0.5)
	assert_str(SpectatorModel.speed_text(0.5)).is_equal("0.5x")
	assert_str(SpectatorModel.speed_text(2.0)).is_equal("2x")


func test_buttons_keys_and_pad_raise_the_same_signals() -> void:
	for id: StringName in [&"prev", &"next", &"free", &"players", &"back", &"play", &"forward", &"speed"]:
		var b: Button = _overlay.button_of(id)
		b.pressed.emit()
		assert_float(b.custom_minimum_size.y).is_greater_equal(44.0)
	assert_array(_got).is_equal([["step", -1], ["step", 1], ["free"], ["players"], ["seek", -1], ["play"], ["seek", 1],
			["speed", 1]])
	_got.clear()
	for code: Key in [KEY_COMMA, KEY_PERIOD, KEY_F, KEY_SPACE, KEY_J, KEY_L, KEY_BRACKETRIGHT]:
		assert_bool(_key(code)).is_true()
	for b: JoyButton in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_Y, JOY_BUTTON_X, JOY_BUTTON_A,
			JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP]:
		assert_bool(_pad(b)).is_true()
	assert_int(_got.size()).is_equal(15)
	assert_bool(_key(KEY_P)).is_false()        # the roster intent, not the overlay's
	assert_bool(_pad(JOY_BUTTON_START)).is_false()


func test_a_live_match_has_no_replay_controls() -> void:
	_overlay.set_replay(false)
	assert_bool(_overlay.button_of(&"play").is_visible_in_tree()).is_false()
	assert_bool(_key(KEY_SPACE)).is_false()
	assert_bool(_pad(JOY_BUTTON_A)).is_false()
	_overlay.set_status(75)
	assert_str(_overlay.status.text).contains("1:15")


func test_the_player_list_follows_the_picked_row_and_takes_the_pad() -> void:
	var row: RosterRow = RosterRow.new()
	row.slot = 3
	row.team = 1
	row.name = "Vega"
	var rows: Array[RosterRow] = [row]
	_overlay.set_rows(rows, {})
	_overlay.open_list()
	assert_bool(_overlay.row_button(0).has_focus()).is_true()
	assert_str(_overlay.row_button(0).text).contains("Vega")
	assert_bool(_pad(JOY_BUTTON_A)).is_false()          # A presses the focused row, not play
	_overlay.row_button(0).pressed.emit()
	assert_array(_got).is_equal([["pick", 3]])
	assert_bool(_overlay.list_open).is_false()
	assert_bool(_overlay.close_list()).is_false()
