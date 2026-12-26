class_name PauseScreen extends ScreenBase
## Pause menu (06 s8 Pause): one button per PauseItem; unavailable items stay in the focus order, disabled, with the
## reason in the label. Thin: PauseModel decides. scenes/ui/screens/pause.tscn.

signal item_chosen(id: StringName)

var items: Array[PauseItem] = []
var notice: Label = null   ## made by `show_notice`
var _box: VBoxContainer
var _grid: GridContainer   ## one column; `pause_compact_columns` on a phone's canvas
var _buttons: Dictionary[StringName, Button] = {}


func _ready() -> void:
	_box = ScreenKit.shell(self, 360.0)
	_box.add_child(ScreenKit.label(tr(&"ui.pause.title"), int(ScreenParams.param("title_font_du"))))
	_grid = GridContainer.new()
	_box.add_child(_grid)
	ScreenKit.on(resized, _columns)
	_columns()
	configure(items)


func _columns() -> void:
	_grid.columns = int(ScreenParams.param("pause_compact_columns")) if ScreenKit.compact(self) else 1


func configure(p_items: Array[PauseItem]) -> void:
	items = p_items
	if _box == null:
		return
	var held: StringName = &"resume"   # the host configures after ScreenFlow looked for focus: the buttons take it here
	for id: StringName in _buttons:
		if _buttons[id].has_focus():
			held = id
	for b: Button in _buttons.values():
		b.free()
	_buttons.clear()
	for it: PauseItem in items:
		var text: String = tr(StringName("ui.pause.item." + String(it.id)))
		if not it.enabled:
			text += " - " + tr(it.reason_key)
		var b: Button = ScreenKit.button(text)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = not it.enabled
		ScreenKit.on(b.pressed, func() -> void: item_chosen.emit(it.id))
		_grid.add_child(b)
		_buttons[it.id] = b
	if is_inside_tree() and get_viewport().gui_get_focus_owner() == null and _buttons.has(held) and not _buttons[held].disabled:
		_buttons[held].grab_focus()


## A line under the buttons for an action that did not happen (a failed save); the menu stays open.
func show_notice(key: StringName) -> void:
	if notice == null:
		notice = ScreenKit.label("")
		_box.add_child(notice)
	notice.text = tr(key)


func initial_focus() -> Control:
	return _buttons.get(&"resume")


func handle_back() -> bool:
	item_chosen.emit(&"resume")   # B / Esc resumes
	return true


func button_of(id: StringName) -> Button:
	return _buttons.get(id)
