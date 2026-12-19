class_name RosterPanel extends ScreenBase
## The Roster / scoreboard overlay (docs/06 s7.7): one 44 du button per player (name, team, doctrine, what it flies,
## connection, Auto economy tag, score), refreshed at `roster_refresh_s` (1 Hz) while open. Picking a friendly row that flies
## a unit emits `unit_picked(entity)`; the host possesses it. Opened from pause (Players), the ROSTER key P and the
## re-embodiment chooser; B / Esc closes. Thin: RosterModel owns the rows. scenes/ui/roster_panel.tscn.

signal unit_picked(entity: int)
signal closed

var view: SimView = null
var local_slot: int = 0
var names: Dictionary = {}          ## slot -> lobby name
var def_names: Dictionary = {}      ## def ordinal -> display name of what a row flies
var rows: Array[RosterRow] = []
var is_open: bool = false

var _box: VBoxContainer = null
var _list: VBoxContainer = null
var _buttons: Array[Button] = []
var _since: float = 0.0


func _ready() -> void:
	visible = false
	_box = ScreenKit.shell(self, 560.0)
	_box.add_child(ScreenKit.label(tr(&"ui.roster.title"), int(ScreenParams.param("title_font_du"))))
	_list = VBoxContainer.new()
	_box.add_child(_list)
	var back: Button = ScreenKit.button(tr(&"ui.roster.close"))
	ScreenKit.on(back.pressed, close)
	_box.add_child(back)


func open(p_view: SimView, p_local_slot: int, p_names: Dictionary, p_def_names: Dictionary) -> void:
	view = p_view
	local_slot = p_local_slot
	names = p_names
	def_names = p_def_names
	is_open = true
	visible = true
	refresh()
	var f: Control = initial_focus()
	if f != null and is_inside_tree():
		f.grab_focus()


func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	closed.emit()


func _process(delta: float) -> void:
	if not is_open:
		return
	_since += delta
	if _since >= RtsParams.param("roster_refresh_s"):
		refresh()


func refresh() -> void:
	_since = 0.0
	if view == null or _list == null:
		return
	rows = RosterModel.build(view, local_slot, names)
	for b: Button in _buttons:
		_list.remove_child(b)
		b.queue_free()
	_buttons.clear()
	for r: RosterRow in rows:
		var b: Button = ScreenKit.button(RosterText.line(r, def_names))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = not r.pickable
		b.tooltip_text = tr(&"ui.roster.pick_hint") if r.pickable else ""
		b.focus_mode = Control.FOCUS_ALL
		ScreenKit.on(b.pressed, pick.bind(r))
		_list.add_child(b)
		_buttons.append(b)


## Possesses through the host: only a friendly row that flies a unit.
func pick(r: RosterRow) -> bool:
	if not r.pickable:
		return false
	unit_picked.emit(r.flying_id)
	close()
	return true


func initial_focus() -> Control:
	for i: int in RosterModel.pickable_indices(rows):
		return _buttons[i]
	return _buttons[0] if not _buttons.is_empty() else null


func handle_back() -> bool:
	if not is_open:
		return false
	close()
	return true


func button_of(row_index: int) -> Button:
	return _buttons[row_index] if row_index >= 0 and row_index < _buttons.size() else null
