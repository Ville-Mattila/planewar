class_name SettingsScreen extends ScreenBase
## Settings (06 s8, UX-28): one tab per 06 s8 group (Gameplay, Controls, Touch layout, Camera, Graphics, Audio,
## Accessibility, Language, Account, About), the rows generated from content/ui/settings.json. Every change is written at
## once through the injected `SettingsStore` (the app's SettingsModel); a ranked match shows its locked rows disabled with
## a reason. Navigable by pad and keyboard alone (LB / RB switch tabs). scenes/ui/screens/settings.tscn.
## enter args: store (SettingsStore), signed_in (bool), version (String).

signal back_requested
signal remap_requested
signal sign_in_requested
signal sign_out_requested
signal delete_account_requested

var store: SettingsStore
var tab: StringName = &"gameplay"
var signed_in: bool = false

var _version: String = ""
var _tab_buttons: Dictionary[StringName, Button] = {}
var _tab_box: VBoxContainer
var _rows: VBoxContainer
var _state: Label
var _title: Label
var _reset: Button
var _back: Button
var _confirm: bool = false
var _editor: TouchLayoutEditor


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(UiTokens.UI_BG_0, ScreenParams.param("dim_alpha"))
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: StringName in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	add_child(margin)
	var root: VBoxContainer = VBoxContainer.new()
	root.add_theme_constant_override(&"separation", 8)
	margin.add_child(root)
	var head: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	root.add_child(head)
	_title = ScreenKit.label("", int(ScreenParams.param("title_font_du")))
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	head.add_child(_title)
	_state = ScreenKit.label("")
	_state.autowrap_mode = TextServer.AUTOWRAP_OFF
	head.add_child(_state)
	var body: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)
	var tabs_scroll: ScrollContainer = ScrollContainer.new()
	tabs_scroll.custom_minimum_size = Vector2(SettingsDefs.param_int("tab_col_du"), 0.0)
	tabs_scroll.follow_focus = true
	body.add_child(tabs_scroll)
	_tab_box = VBoxContainer.new()
	_tab_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs_scroll.add_child(ScreenKit.padded_for_focus(tabs_scroll, _tab_box))
	var right: VBoxContainer = VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override(&"separation", 8)
	body.add_child(right)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	right.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(ScreenKit.padded_for_focus(scroll, _rows))
	var foot: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	right.add_child(foot)
	_reset = ScreenKit.button("")
	ScreenKit.on(_reset.pressed, func() -> void:
		store.reset_tab(tab)
		refresh())
	_back = ScreenKit.button("")
	ScreenKit.on(_back.pressed, func() -> void: back_requested.emit())
	foot.add_child(_reset)
	foot.add_child(_back)
	if store == null:
		_set_store(SettingsStore.new())
	_build_tabs()
	refresh()


func enter(args: Dictionary) -> void:
	var s: Variant = args.get("store", null)
	if s is SettingsStore:
		var st: SettingsStore = s
		_set_store(st)
	signed_in = SettingsDefs.flag(args.get("signed_in", signed_in))
	_version = str(args.get("version", _version))
	_confirm = false
	if _rows != null:
		refresh()


func initial_focus() -> Control:
	return _tab_buttons.get(tab, _back)


func handle_back() -> bool:
	if _confirm:
		_confirm = false
		refresh()
		return true
	back_requested.emit()
	return true


func _input(event: InputEvent) -> void:
	var step: int = RemapScreen.tab_step(event)
	if step != 0 and is_visible_in_tree():
		get_viewport().set_input_as_handled()
		var ids: Array[StringName] = SettingsDefs.tabs()
		show_tab(ids[posmod(ids.find(tab) + step, ids.size())])


func show_tab(id: StringName) -> void:
	if not SettingsDefs.tabs().has(id):
		return
	tab = id
	_confirm = false
	refresh()


func tab_button(id: StringName) -> Button:
	return _tab_buttons.get(id)


## The control of setting `key` on the shown tab, or null.
func control_of(key: StringName) -> Control:
	for r: Node in _rows.get_children():
		if r.has_meta(&"key") and r.get_meta(&"key") == key and r.has_meta(&"control"):
			var c: Control = r.get_meta(&"control")
			return c
	return null


func state_text() -> String:
	return _state.text


func editor() -> TouchLayoutEditor:
	return _editor


func refresh() -> void:
	if _rows == null or store == null:
		return
	_title.text = tr(&"ui.settings.title")
	_reset.text = tr(&"ui.settings.reset_tab")
	_reset.visible = not SettingsDefs.keys_of(tab).is_empty() and tab != &"account"
	_back.text = tr(&"ui.settings.back")
	_state.text = _state_label()
	for id: StringName in _tab_buttons:
		_tab_buttons[id].set_pressed_no_signal(id == tab)
		_tab_buttons[id].text = tr(StringName("ui.settings.tab." + String(id)))
	_rebuild_rows()


func _state_label() -> String:
	var names: Array = SettingsStore.State.keys()
	var n: String = names[store.state]
	return tr(StringName("ui.settings.state." + n.to_lower()))


func _set_store(s: SettingsStore) -> void:
	if store != null and store.changed.is_connected(_on_changed):
		store.changed.disconnect(_on_changed)
	store = s
	ScreenKit.on(store.changed, _on_changed)


func _build_tabs() -> void:
	for id: StringName in SettingsDefs.tabs():
		var b: Button = ScreenKit.button("")
		b.toggle_mode = true
		ScreenKit.on(b.pressed, func() -> void: show_tab(id))
		_tab_box.add_child(b)
		_tab_buttons[id] = b


## A row writes through the store, so only the state label follows; a language change re-translates the whole screen.
func _on_changed(key: StringName) -> void:
	_state.text = _state_label()
	if key == &"locale":
		call_deferred(&"_retranslate", key)


func _retranslate(key: StringName) -> void:
	refresh()
	var c: Control = control_of(key)
	if c != null:
		c.grab_focus()


func _rebuild_rows() -> void:
	for c: Node in _rows.get_children():
		c.queue_free()
		_rows.remove_child(c)
	_editor = null
	match tab:
		&"account":
			_account_rows()
		&"about":
			_about_rows()
		_:
			for k: StringName in SettingsDefs.keys_of(tab):
				var row: Control = _row_for(k)
				if row != null:
					row.set_meta(&"key", k)
					_rows.add_child(row)


func _row_for(k: StringName) -> Control:
	if str(SettingsDefs.entry(k).get("platform", "")) == "desktop" and Config.is_mobile():
		return null
	match SettingsDefs.kind(k):
		SettingsDefs.KIND_ACTION:
			var b: Button = ScreenKit.button(tr(StringName("ui.settings.action." + String(k))))
			ScreenKit.on(b.pressed, func() -> void: remap_requested.emit())
			b.set_meta(&"control", b)
			return b
		SettingsDefs.KIND_LAYOUT:
			return _layout_row(k)
	return SettingsRows.build(self, store, k)


func _layout_row(k: StringName) -> Control:
	_editor = TouchLayoutEditor.new()
	_editor.layout = TouchLayout.sanitize(store.get_value(k))
	_editor.set_meta(&"control", _editor)
	ScreenKit.on(_editor.layout_changed, func(l: Dictionary) -> void:
		var _ok: bool = store.set_value(k, l))
	return _editor


func _account_rows() -> void:
	for k: StringName in SettingsDefs.keys_of(&"account"):   # NET-41: the crash-report consent, guests included
		var row: Control = SettingsRows.build(self, store, k)
		row.set_meta(&"key", k)
		_rows.add_child(row)
	_rows.add_child(ScreenKit.label(tr(&"ui.settings.account.signed_in" if signed_in else &"ui.settings.account.guest")))
	_rows.add_child(ScreenKit.label(tr(&"ui.settings.account.synced" if signed_in else &"ui.settings.account.local_only")))
	var sign: Button = ScreenKit.button(tr(&"ui.settings.account.sign_out" if signed_in else &"ui.settings.account.sign_in"))
	ScreenKit.on(sign.pressed, func() -> void: (sign_out_requested if signed_in else sign_in_requested).emit())
	_rows.add_child(sign)
	var del: Button = ScreenKit.button(tr(&"ui.settings.account.delete"))
	del.disabled = not signed_in
	_rows.add_child(del)
	if not signed_in:
		_rows.add_child(ScreenKit.label(tr(&"ui.settings.account.delete_guest"), 0, UiTokens.UI_WARN))
		return
	if not _confirm:
		ScreenKit.on(del.pressed, func() -> void:
			_confirm = true
			refresh()
			var yes: Button = _rows.get_node_or_null("Confirm") as Button
			if yes != null:
				yes.grab_focus())
		return
	_rows.add_child(ScreenKit.label(tr(&"ui.settings.account.delete_body"), 0, UiTokens.UI_WARN))
	var yes: Button = ScreenKit.button(tr(&"ui.settings.account.delete_confirm"))
	yes.name = &"Confirm"
	ScreenKit.on(yes.pressed, func() -> void:
		_confirm = false
		delete_account_requested.emit()
		refresh())
	var no: Button = ScreenKit.button(tr(&"ui.settings.account.delete_cancel"))
	ScreenKit.on(no.pressed, func() -> void:
		_confirm = false
		refresh())
	_rows.add_child(yes)
	_rows.add_child(no)


func _about_rows() -> void:
	_rows.add_child(ScreenKit.label(tr(&"ui.about.version").format({"version": _version if not _version.is_empty() else "-"})))
	for key: StringName in AboutScreen.LINE_KEYS:
		_rows.add_child(ScreenKit.label(tr(key)))
