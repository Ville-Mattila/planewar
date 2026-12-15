class_name SettingsRows extends RefCounted
## Row builders of the Settings screen (06 s8, UX-28): one labelled control per bool, choice and range setting, written
## through `store.set_value`. A ranked-locked setting is drawn disabled with its reason under it (06 s3.6). Text is
## `ui.settings.key.<key>` and `ui.settings.opt.<key>.<id>`; numbers (ranges, steps) come from settings.json.


static func label_key(key: StringName) -> StringName:
	return StringName("ui.settings.key." + String(key))


static func option_key(key: StringName, id: String) -> StringName:
	return StringName("ui.settings.opt.%s.%s" % [String(key), id])


## `host` is any Control in the tree (theme gaps). Returns the row; the control is `row.get_meta(&"control")`.
static func build(host: Control, store: SettingsStore, key: StringName) -> Control:
	var outer: VBoxContainer = VBoxContainer.new()
	var row: HBoxContainer = ScreenKit.gap_row(host, HBoxContainer.new())
	outer.add_child(row)
	var name_l: Label = ScreenKit.label(host.tr(label_key(key)))
	name_l.custom_minimum_size = Vector2(ScreenParams.param("settings_name_col_du"), 0.0)
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_l)
	var control: Control = null   ## added to the row
	var focus: Control = null     ## the focusable control inside it (disabled when locked)
	match SettingsDefs.kind(key):
		SettingsDefs.KIND_BOOL:
			focus = _toggle(store, key)
			control = focus
		SettingsDefs.KIND_CHOICE:
			focus = _choice(host, store, key)
			control = focus
		SettingsDefs.KIND_RANGE:
			control = _range(store, key)
			focus = control.get_child(0) as Control
	if control != null:
		row.add_child(control)
		outer.set_meta(&"control", focus)
		var locked: bool = store.is_locked(key)
		_disable(focus, locked)
		if locked:
			outer.add_child(ScreenKit.label(host.tr(store.lock_reason(key)), 0, UiTokens.UI_WARN))
	return outer


static func _disable(control: Control, off: bool) -> void:
	if control is BaseButton:
		(control as BaseButton).disabled = off
	elif control is Slider:
		(control as Slider).editable = not off


static func _toggle(store: SettingsStore, key: StringName) -> CheckButton:
	var c: CheckButton = CheckButton.new()
	c.focus_mode = Control.FOCUS_ALL
	c.custom_minimum_size = Vector2(ScreenParams.param("settings_value_col_du"), ScreenParams.param("button_h_du"))
	c.add_theme_font_size_override(&"font_size", ScreenKit.font_px())
	c.set_pressed_no_signal(store.get_bool(key))
	ScreenKit.on(c.toggled, func(on: bool) -> void: var _ok: bool = store.set_value(key, on))
	return c


static func _choice(host: Control, store: SettingsStore, key: StringName) -> OptionButton:
	var o: OptionButton = OptionButton.new()
	o.focus_mode = Control.FOCUS_ALL
	o.custom_minimum_size = Vector2(ScreenParams.param("settings_value_col_du"), ScreenParams.param("button_h_du"))
	o.add_theme_font_size_override(&"font_size", ScreenKit.font_px())
	var ids: PackedStringArray = SettingsDefs.options_of(key)
	for id: String in ids:
		o.add_item(host.tr(option_key(key, id)))
	o.select(maxi(ids.find(store.get_str(key)), 0))
	ScreenKit.on(o.item_selected, func(i: int) -> void: var _ok: bool = store.set_value(key, ids[i]))
	return o


static func _range(store: SettingsStore, key: StringName) -> HBoxContainer:
	var r: Vector3 = SettingsDefs.range_of(key)
	var s: HSlider = HSlider.new()
	s.min_value = r.x
	s.max_value = r.y
	s.step = r.z
	s.focus_mode = Control.FOCUS_ALL
	s.custom_minimum_size = Vector2(ScreenParams.param("settings_value_col_du"), ScreenParams.param("button_h_du"))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.set_value_no_signal(store.get_float(key))
	var shown: Label = ScreenKit.label(range_text(s.value))
	shown.custom_minimum_size = Vector2(ScreenParams.param("settings_pct_col_du"), 0.0)
	shown.autowrap_mode = TextServer.AUTOWRAP_OFF
	ScreenKit.on(s.value_changed, func(v: float) -> void:
		shown.text = range_text(v)
		var _ok: bool = store.set_value(key, v))
	var box: HBoxContainer = HBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(s)
	box.add_child(shown)
	return box


## The percentage a range reads as (volumes, scales and strengths are all fractions, except FOV in degrees).
static func range_text(v: float) -> String:
	return "%d" % roundi(v * 100.0) + "%" if v <= 2.0 else "%d" % roundi(v)
