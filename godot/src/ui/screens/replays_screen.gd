class_name ReplaysScreen extends ScreenBase
## Replays list (06 s8 table: EMPTY, LIST, INCOMPATIBLE_VERSION per row). Thin: ReplaysModel decides.
## enter args: entries (Array of {name, protocol, hash}), protocol_version (int), content_hash (String).
## The local listing comes from the host; NET-42 adds the online entries to the same array later.
## scenes/ui/screens/replays.tscn. Viewing a replay is the host's job (the spectator overlay, 06 s7.7).

signal replay_chosen(index: int)
signal back_requested

var _entries: Array[Dictionary] = []
var _protocol: int = 0
var _hash: String = ""
var _box: VBoxContainer
var _list: VBoxContainer
var _empty: Label
var _rows: Array[Button] = []


func _ready() -> void:
	_box = ScreenKit.shell(self, 560.0)
	_box.add_child(ScreenKit.label(tr(&"ui.replays.title"), int(ScreenParams.param("title_font_du"))))
	_empty = ScreenKit.label(tr(&"ui.replays.empty"))
	_box.add_child(_empty)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0.0, ScreenParams.param("remap_list_h_du"))
	scroll.follow_focus = true
	_box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(ScreenKit.padded_for_focus(scroll, _list))
	var back: Button = ScreenKit.button(tr(&"ui.replays.back"))
	ScreenKit.on(back.pressed, func() -> void: back_requested.emit())
	_box.add_child(back)
	refresh()


func enter(args: Dictionary) -> void:
	_entries = []
	var raw: Variant = args.get("entries", [])
	if raw is Array:
		var arr: Array = raw
		for e: Variant in arr:
			if e is Dictionary:
				var d: Dictionary = e
				_entries.append(d)
	_protocol = StaticParams.int_of(args, "protocol_version", 0)
	_hash = str(args.get("content_hash", ""))
	_rebuild()


func initial_focus() -> Control:
	for b: Button in _rows:
		if not b.disabled:
			return b
	return null


func handle_back() -> bool:
	back_requested.emit()
	return true


func state() -> ReplaysModel.ListState:
	return ReplaysModel.list_state(_entries.size())


func row_button(index: int) -> Button:
	return _rows[index] if index >= 0 and index < _rows.size() else null


## The `.pwr` of a shown entry, "" without one (an online entry is downloaded first, NET-42).
func entry_path(index: int) -> String:
	return str(_entries[index].get("path", "")) if index >= 0 and index < _entries.size() else ""


## Row status of every shown entry, in list order.
func row_statuses() -> Array[ReplaysModel.RowStatus]:
	var out: Array[ReplaysModel.RowStatus] = []
	for i: int in ReplaysModel.visible_count(_entries.size()):
		out.append(ReplaysModel.row_status(_entries[i], _protocol, _hash))
	return out


func refresh() -> void:
	if _empty == null:
		return
	_empty.visible = state() == ReplaysModel.ListState.EMPTY


func _rebuild() -> void:
	if _list == null:
		return
	for c: Node in _list.get_children():
		c.queue_free()
		_list.remove_child(c)
	_rows.clear()
	var shown: int = ReplaysModel.visible_count(_entries.size())
	for i: int in shown:
		var status: ReplaysModel.RowStatus = ReplaysModel.row_status(_entries[i], _protocol, _hash)
		var b: Button = ScreenKit.button(ReplaysModel.row_name(_entries[i]))
		b.disabled = status == ReplaysModel.RowStatus.INCOMPATIBLE_VERSION
		var index: int = i
		ScreenKit.on(b.pressed, func() -> void: replay_chosen.emit(index))
		_list.add_child(b)
		_rows.append(b)
		if status == ReplaysModel.RowStatus.INCOMPATIBLE_VERSION:
			_list.add_child(ScreenKit.label(tr(&"ui.replays.incompatible"), 0, UiTokens.UI_WARN))
	refresh()
