class_name MainMenuScreen extends ScreenBase
## Main menu (06 s8): one button per MenuModel item, the status line and the footer (version, content hash, git SHA, ADR-12).
## Thin: MenuModel decides. enter args: signed_in, reachable, continue_available, update_required, native, version,
## content_hash, git_sha, saves_available (UX-42: Load game), notice (APP-04: a locale key shown instead of the status line), continue_note (UX-42: a locale key shown in place of "a saved match is available"; the host reads them, ui names no autoload). scenes/ui/screens/main_menu.tscn.

signal item_chosen(id: StringName)

var state: MenuModel.State = MenuModel.State.GUEST
var native: bool = true
var _continue_available: bool = false
var _saves_available: bool = false
var _notice: String = ""
var _continue_note: String = ""
var _footer_args: Dictionary = MenuModel.footer_params("", "", "")
var _box: VBoxContainer
var _status: Label
var _items: GridContainer   ## one column; `menu_compact_columns` on a phone's canvas
var _footer: Label
var _buttons: Dictionary[StringName, Button] = {}


func _ready() -> void:
	_box = ScreenKit.shell(self, 420.0)
	_box.add_child(ScreenKit.label(tr(&"ui.menu.title"), int(ScreenParams.param("title_font_du"))))
	_status = ScreenKit.label("")
	_box.add_child(_status)
	_items = GridContainer.new()
	_box.add_child(_items)
	ScreenKit.on(resized, _columns)
	_columns()
	_footer = ScreenKit.label("", 0, UiTokens.UI_TEXT_DIM)
	_box.add_child(_footer)
	_rebuild_items()


func enter(args: Dictionary) -> void:
	var signed_in: bool = StaticParams.bool_of(args, "signed_in", false)
	var reachable: bool = StaticParams.bool_of(args, "reachable", true)
	_continue_available = StaticParams.bool_of(args, "continue_available", false)
	state = MenuModel.state_for(signed_in, reachable, _continue_available, StaticParams.bool_of(args, "update_required", false))
	_saves_available = StaticParams.bool_of(args, "saves_available", false)
	native = StaticParams.bool_of(args, "native", true)
	_notice = str(args.get("notice", ""))
	_continue_note = str(args.get("continue_note", ""))
	_footer_args = MenuModel.footer_params(
		str(args.get("version", "")), str(args.get("content_hash", "")), str(args.get("git_sha", "")))
	_rebuild_items()
	refresh()


func _columns() -> void:
	_items.columns = int(ScreenParams.param("menu_compact_columns")) if ScreenKit.compact(self) else 1


func initial_focus() -> Control:
	for id: StringName in _buttons:
		if not _buttons[id].disabled:
			return _buttons[id]
	return null


## Root of the menu: nothing to close here, so ScreenFlow pops (or quits on native).
func handle_back() -> bool:
	return false


func button_of(id: StringName) -> Button:
	if _buttons.has(id):
		return _buttons[id]
	return null


func status_text() -> String:
	return _status.text


func footer_text() -> String:
	return _footer.text


func refresh() -> void:
	if _status == null:
		return
	var line: String = _notice
	if line.is_empty() and state == MenuModel.State.CONTINUE_AVAILABLE:
		line = _continue_note
	_status.text = tr(StringName(line)) if not line.is_empty() else tr(MenuModel.status_key(state))
	_footer.text = tr(&"ui.menu.footer").format(_footer_args)
	for id: StringName in _buttons:
		_buttons[id].disabled = not MenuModel.enabled(id, state)


func _rebuild_items() -> void:
	if _items == null:
		return
	for c: Node in _items.get_children():
		c.queue_free()
		_items.remove_child(c)
	_buttons.clear()
	for raw: String in MenuModel.items(_continue_available, native, _saves_available):
		var id: StringName = StringName(raw)
		var b: Button = ScreenKit.button(tr(StringName("ui.menu.item." + raw)))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ScreenKit.on(b.pressed, func() -> void: item_chosen.emit(id))
		_items.add_child(b)
		_buttons[id] = b
	refresh()
