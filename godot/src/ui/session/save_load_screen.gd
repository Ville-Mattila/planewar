class_name SaveLoadScreen extends ScreenBase
## Save / Load (06 s8 Pause, UX-42): one button per slot with what it holds, a line under a slot that cannot be opened,
## Back. Thin: SaveLoadModel decides; the host writes and loads on `slot_chosen`. enter({mode, rows, in_match}).
## scenes/ui/screens/save_load.tscn.

signal slot_chosen(id: StringName)
signal back_requested

var model: SaveLoadModel = SaveLoadModel.new()
var rows: Array[Dictionary] = []
var notice: Label = null
var _title: Label
var _list: VBoxContainer
var _back: Button
var _box: VBoxContainer
var _scroll: ScrollContainer
var _buttons: Dictionary[StringName, Button] = {}


func _ready() -> void:
	var box: VBoxContainer = ScreenKit.shell(self, 440.0)
	_box = box
	_title = ScreenKit.label("", int(ScreenParams.param("title_font_du")))
	box.add_child(_title)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0.0, ScreenParams.param("save_list_h_du"))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	box.add_child(scroll)
	_scroll = scroll
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(ScreenKit.padded_for_focus(scroll, _list))
	notice = ScreenKit.label("", 0, UiTokens.UI_WARN)
	box.add_child(notice)
	_back = ScreenKit.button(tr(&"ui.save.back"))
	ScreenKit.on(_back.pressed, func() -> void: back_requested.emit())
	box.add_child(_back)
	ScreenKit.on(resized, _fit)
	ScreenKit.on((box.get_parent().get_parent() as Control).minimum_size_changed, _fit)
	set_rows(rows)


## The list shrinks on a low canvas (a phone) and scrolls; the line under it and Back stay visible.
func _fit() -> void:
	ScreenKit.fit_list(self, _box, _scroll, ScreenParams.param("save_list_h_du"))


func enter(args: Dictionary) -> void:
	model.mode = SaveLoadModel.mode_of(str(args.get("mode", "save")))
	model.in_match = StaticParams.bool_of(args, "in_match", false)
	var given: Variant = args.get("rows", [])
	var list: Array[Dictionary] = []
	if given is Array:
		var arr: Array = given
		for e: Variant in arr:
			if e is Dictionary:
				var d: Dictionary = e
				list.append(d)
	set_rows(list)


func set_rows(p_rows: Array[Dictionary]) -> void:
	rows = p_rows
	model.armed = &""
	if _list == null:
		return
	_title.text = tr(&"ui.save.title_load" if model.mode == SaveLoadModel.Mode.LOAD else &"ui.save.title_save")
	for c: Node in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_buttons.clear()
	notice.text = ""
	for row: Dictionary in rows:
		_add_row(row)


func _add_row(row: Dictionary) -> void:
	var id: StringName = row["id"]
	var state: int = row["state"]
	var b: Button = ScreenKit.button(row_text(row))
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.disabled = not SaveLoadModel.selectable(model.mode, state)
	b.focus_mode = Control.FOCUS_ALL
	ScreenKit.on(b.pressed, _press.bind(id, state))
	_list.add_child(b)
	_buttons[id] = b
	var reason: StringName = row.get("reason", SaveLoadModel.reason_key(state))
	if reason != &"":
		var l: Label = ScreenKit.label(tr(reason), 0, UiTokens.UI_WARN)
		_list.add_child(l)


func slot_name(id: StringName) -> String:
	if id == &"autosave":
		return tr(&"ui.save.autosave")
	if id == &"quick":
		return tr(&"ui.save.quick")
	return tr(&"ui.save.slot").format({"n": SaveLoadModel.slot_number(id)})


## "Slot 1: Cradle, 2 players, 12:34 played, saved 2026-12-26 14:05", or "Slot 2: empty".
func row_text(row: Dictionary) -> String:
	var id: StringName = row["id"]
	var name_text: String = slot_name(id)
	var state: int = row["state"]
	if state == SaveLoadModel.RowState.EMPTY:
		return tr(&"ui.save.empty").format({"slot": name_text})
	if not row.has("map"):
		return name_text
	var minutes: int = Time.get_time_zone_from_system()["bias"]
	var unix: int = StaticParams.int_of(row, "unix", 0) + minutes * 60
	var when: String = Time.get_datetime_string_from_unix_time(unix, true).left(16)
	return tr(&"ui.save.detail").format({"slot": name_text, "map": _map_name(str(row["map"])),
			"players": row["players"], "time": Fmt.duration(SaveLoadModel.match_seconds(row)), "when": when})


## The setup screen's map name; a map it does not offer (tests, later packs) reads as its id.
func _map_name(map: String) -> String:
	var key: String = "ui.setup.map." + map
	var named: String = tr(StringName(key))
	return map.capitalize() if named == key else named


func _press(id: StringName, state: int) -> void:
	var was: StringName = model.armed
	var go: bool = model.press(id, state)
	_restore(was)
	if go:
		slot_chosen.emit(id)
	elif model.armed == id:
		_buttons[id].text = tr(&"ui.save.confirm_load" if model.mode == SaveLoadModel.Mode.LOAD else &"ui.save.confirm_overwrite") \
				.format({"slot": slot_name(id)})


func _restore(id: StringName) -> void:
	for row: Dictionary in rows:
		if row["id"] == id and _buttons.has(id):
			_buttons[id].text = row_text(row)


func show_notice(key: StringName) -> void:
	notice.add_theme_color_override(&"font_color", UiTokens.UI_WARN)
	notice.text = tr(key)


func show_saved(id: StringName) -> void:
	notice.add_theme_color_override(&"font_color", UiTokens.UI_OK)
	notice.text = tr(&"ui.save.saved").format({"slot": slot_name(id)})


func focus_slot(id: StringName) -> void:
	if _buttons.has(id) and is_inside_tree():
		_buttons[id].grab_focus()


func button_of(id: StringName) -> Button:
	return _buttons.get(id)


func initial_focus() -> Control:
	for row: Dictionary in rows:
		var id: StringName = row["id"]
		if _buttons.has(id) and not _buttons[id].disabled:
			return _buttons[id]
	return _back


func handle_back() -> bool:
	back_requested.emit()
	return true
