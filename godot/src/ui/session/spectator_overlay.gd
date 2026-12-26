class_name SpectatorOverlay extends Control
## The spectator overlay (06 s7.7, UX-42), live and over a replay: a status line with the match clock, a bar to pick
## what the camera follows (previous / next, free camera, players), the player list with scores, and in the replay
## viewer play / pause, seek and speed. No consumables, drawer or flight controls. It only raises signals and shows
## what the host gives it. Keys: , . previous / next, F free camera, P players (the roster intent), Space play / pause,
## J L seek, - + speed (keys a Finnish and a German keyboard have). The overlay takes nothing while a menu is over the
## match (`listening`) or its player list is open: those keys and buttons are the menu's. Pad: LB RB previous / next, Y free camera, X players, A play / pause, D-pad left / right seek,
## up speed; in the list the D-pad and A move and B closes it. scenes/ui/spectator_overlay.tscn.

signal step_requested(step: int)
signal free_requested
signal players_requested
signal player_picked(slot: int)
signal play_requested
signal seek_requested(direction: int)
signal speed_requested(direction: int)

const MARGIN: float = 8.0

var replay: bool = false
var status: Label
var target: Label
var hint: Label
var playback: Label
var list_open: bool = false
var listening: bool = true            ## false while Pause, Settings or Save/Load is the current screen
var rows: Array[RosterRow] = []
var _buttons: Dictionary[StringName, Button] = {}
var _row_buttons: Array[Button] = []
var _panel: PanelContainer
var _list: VBoxContainer
var _replay_row: HBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	status = ScreenKit.label("")
	status.autowrap_mode = TextServer.AUTOWRAP_OFF
	status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, int(MARGIN))
	status.grow_horizontal = Control.GROW_DIRECTION_BOTH
	add_child(status)
	_build_bar()
	_build_list()
	set_replay(replay)


func _build_bar() -> void:
	var box: VBoxContainer = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, int(MARGIN))
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.alignment = BoxContainer.ALIGNMENT_END
	add_child(box)
	hint = _centred(box)
	target = _centred(box)
	_replay_row = _row(box)
	_add(_replay_row, &"back", "", func() -> void: seek_requested.emit(-1))
	_add(_replay_row, &"play", tr(&"ui.replay.pause"), func() -> void: play_requested.emit())
	_add(_replay_row, &"forward", "", func() -> void: seek_requested.emit(1))
	_add(_replay_row, &"speed", "1x", func() -> void: speed_requested.emit(1))
	playback = ScreenKit.label("")
	playback.autowrap_mode = TextServer.AUTOWRAP_OFF
	_replay_row.add_child(playback)
	var bar: HBoxContainer = _row(box)
	_add(bar, &"prev", tr(&"ui.spectator.prev"), func() -> void: step_requested.emit(-1))
	_add(bar, &"next", tr(&"ui.spectator.next"), func() -> void: step_requested.emit(1))
	_add(bar, &"free", tr(&"ui.spectator.free"), func() -> void: free_requested.emit())
	_add(bar, &"players", tr(&"ui.spectator.players"), func() -> void: players_requested.emit())
	var step_s: int = int(ScreenParams.param("spectate_seek_s"))
	_buttons[&"back"].text = tr(&"ui.replay.back").format({"n": step_s})
	_buttons[&"forward"].text = tr(&"ui.replay.forward").format({"n": step_s})


func _row(parent: VBoxContainer) -> HBoxContainer:
	var r: HBoxContainer = HBoxContainer.new()
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	r.add_theme_constant_override(&"separation", int(MARGIN))
	parent.add_child(r)
	return r


func _centred(parent: VBoxContainer) -> Label:
	var l: Label = ScreenKit.label("")
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l


func _add(row: HBoxContainer, id: StringName, text: String, cb: Callable) -> void:
	var b: Button = ScreenKit.button(text)
	b.focus_mode = Control.FOCUS_NONE   # the pad has its own buttons; the list takes focus while open
	b.custom_minimum_size = Vector2(ScreenParams.param("button_h_du") * 2.0, ScreenParams.param("button_h_du"))
	ScreenKit.on(b.pressed, cb)
	row.add_child(b)
	_buttons[id] = b


func _build_list() -> void:
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.visible = false
	add_child(_panel)
	var box: VBoxContainer = VBoxContainer.new()
	_panel.add_child(box)
	box.add_child(ScreenKit.label(tr(&"ui.roster.title")))
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(ScreenParams.param("spectate_list_w_du"), ScreenParams.param("spectate_list_h_du"))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(ScreenKit.padded_for_focus(scroll, _list))
	var close: Button = ScreenKit.button(tr(&"ui.roster.close"))
	ScreenKit.on(close.pressed, func() -> void: var _c: bool = close_list())
	box.add_child(close)
	_buttons[&"close"] = close


func set_replay(on: bool) -> void:
	replay = on
	if _replay_row != null:
		_replay_row.visible = on


func button_of(id: StringName) -> Button:
	return _buttons.get(id)


func row_button(index: int) -> Button:
	return _row_buttons[index] if index >= 0 and index < _row_buttons.size() else null


## "SPECTATING  12:34" or "REPLAY  1:02 / 20:00".
func set_status(at_s: int, length_s: int = -1) -> void:
	var title: String = tr(&"ui.replay.title" if replay else &"ui.spectator.title")
	var time: String = Fmt.duration(at_s) if length_s < 0 else "%s / %s" % [Fmt.duration(at_s), Fmt.duration(length_s)]
	status.text = "%s  %s" % [title, time]


func set_target(text: String) -> void:
	target.text = text


## `glyphs` is "kbm", "pad" or "" (touch: the buttons say it all).
func set_hint(glyphs: String) -> void:
	hint.visible = not glyphs.is_empty()
	if hint.visible:
		hint.text = tr(StringName("ui.spectator.hint." + glyphs + ("_replay" if replay else "")))


func set_playback(playing: bool, speed: float, ended: bool) -> void:
	_buttons[&"play"].text = tr(&"ui.replay.pause" if playing and not ended else &"ui.replay.play")
	_buttons[&"speed"].text = SpectatorModel.speed_text(speed)
	playback.text = tr(&"ui.replay.ended") if ended else ""


## One line per player (`RosterText`); a row follows that player's unit. Buttons are kept while the rows are the same.
func set_rows(p_rows: Array[RosterRow], def_names: Dictionary) -> void:
	rows = p_rows
	if _row_buttons.size() != rows.size():
		for b: Button in _row_buttons:
			_list.remove_child(b)
			b.queue_free()
		_row_buttons.clear()
		for i: int in rows.size():
			var b: Button = ScreenKit.button("")
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			ScreenKit.on(b.pressed, _pick.bind(i))
			_list.add_child(b)
			_row_buttons.append(b)
	for i: int in rows.size():
		_row_buttons[i].text = RosterText.line(rows[i], def_names)
		_row_buttons[i].add_theme_color_override(&"font_color", UiTokens.team_color(rows[i].team))


func open_list() -> void:
	list_open = true
	_panel.visible = true
	if is_inside_tree():
		(_row_buttons[0] if not _row_buttons.is_empty() else _buttons[&"close"]).grab_focus()


## True when the list was open (so Back / B stops here).
func close_list() -> bool:
	if not list_open:
		return false
	list_open = false
	_panel.visible = false
	var held: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if held != null and _panel.is_ancestor_of(held):
		held.release_focus()
	return true


func _pick(index: int) -> void:
	if index < rows.size():
		var slot: int = rows[index].slot
		var _c: bool = close_list()
		player_picked.emit(slot)


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and handle(event):
		get_viewport().set_input_as_handled()


## The key / pad map of the header; true when consumed. Public for tests.
func handle(event: InputEvent) -> bool:
	if not listening or list_open:
		return false
	var key: InputEventKey = event as InputEventKey
	if key != null:
		return key.pressed and _handle_key(key.keycode)
	var pad: InputEventJoypadButton = event as InputEventJoypadButton
	return pad != null and pad.pressed and _handle_pad(pad.button_index)


func _handle_key(code: Key) -> bool:
	match code:
		KEY_COMMA:
			step_requested.emit(-1)
		KEY_PERIOD:
			step_requested.emit(1)
		KEY_F:
			free_requested.emit()
		_:
			return replay and _handle_replay_key(code)
	return true


func _handle_replay_key(code: Key) -> bool:
	match code:
		KEY_SPACE:
			play_requested.emit()
		KEY_J:
			seek_requested.emit(-1)
		KEY_L:
			seek_requested.emit(1)
		KEY_MINUS, KEY_KP_SUBTRACT:
			speed_requested.emit(-1)
		KEY_PLUS, KEY_EQUAL, KEY_KP_ADD:
			speed_requested.emit(1)
		_:
			return false
	return true


func _handle_pad(button: JoyButton) -> bool:
	match button:
		JOY_BUTTON_LEFT_SHOULDER:
			step_requested.emit(-1)
		JOY_BUTTON_RIGHT_SHOULDER:
			step_requested.emit(1)
		JOY_BUTTON_Y:
			free_requested.emit()
		JOY_BUTTON_X:
			players_requested.emit()
		_:
			return replay and _handle_replay_pad(button)
	return true


func _handle_replay_pad(button: JoyButton) -> bool:
	match button:
		JOY_BUTTON_A:
			play_requested.emit()
		JOY_BUTTON_DPAD_LEFT:
			seek_requested.emit(-1)
		JOY_BUTTON_DPAD_RIGHT:
			seek_requested.emit(1)
		JOY_BUTTON_DPAD_UP:
			speed_requested.emit(1)
		_:
			return false
	return true
