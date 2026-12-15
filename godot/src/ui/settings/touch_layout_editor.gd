class_name TouchLayoutEditor extends VBoxContainer
## Touch layout editor (06 s8 Settings > Touch layout, A11Y-06, UX-28): move (drag, or nudge buttons for pad and
## keyboard), size 75-150 %, opacity 30-100 %, left-handed mirror and Reset. All maths is TouchLayout; this node builds
## the controls and forwards the new layout through `layout_changed`. Every control is focusable (A11Y-13).

signal layout_changed(layout: Dictionary)

var layout: Dictionary = TouchLayout.default_layout()
var selected: StringName = &""

var _preview: TouchLayoutPreview
var _picks: Dictionary[StringName, Button] = {}
var _scale: HSlider
var _opacity: HSlider
var _mirror: CheckButton
var _note: Label
var _busy: bool = false


func _ready() -> void:
	add_theme_constant_override(&"separation", 8)
	_preview = TouchLayoutPreview.new()
	add_child(_preview)
	ScreenKit.on(_preview.control_picked, select)
	ScreenKit.on(_preview.control_dragged, func(id: StringName, d: Vector2) -> void: _apply(TouchLayout.moved(layout, id, d)))
	var picks: HFlowContainer = HFlowContainer.new()
	var gap: int = ScreenKit.row_gap(self)
	picks.add_theme_constant_override(&"h_separation", gap)
	picks.add_theme_constant_override(&"v_separation", gap)
	add_child(picks)
	for id: StringName in TouchLayout.control_ids():
		var b: Button = ScreenKit.button(tr(StringName("ui.touch.ctl." + String(id))))
		b.toggle_mode = true
		ScreenKit.on(b.pressed, func() -> void: select(id))
		picks.add_child(b)
		_picks[id] = b
	var nudge: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	add_child(nudge)
	for dir: StringName in [&"left", &"up", &"down", &"right"]:
		var nb: Button = ScreenKit.button(tr(StringName("ui.touch.nudge." + String(dir))))
		nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ScreenKit.on(nb.pressed, func() -> void: nudge_selected(dir))
		nudge.add_child(nb)
	_scale = _slider(&"scale", TouchLayout.param("scale_min"), TouchLayout.param("scale_max"))
	_opacity = _slider(&"opacity", TouchLayout.param("opacity_min"), TouchLayout.param("opacity_max"))
	_mirror = CheckButton.new()
	_mirror.text = tr(&"ui.touch.mirror")
	_mirror.custom_minimum_size = Vector2(0.0, ScreenParams.param("button_h_du"))
	_mirror.add_theme_font_size_override(&"font_size", ScreenKit.font_px())
	ScreenKit.on(_mirror.toggled, func(on: bool) -> void:
		if not _busy:
			_apply(TouchLayout.with_mirror(layout, on)))
	add_child(_mirror)
	_note = ScreenKit.label("", 0, UiTokens.UI_WARN)
	add_child(_note)
	var reset: Button = ScreenKit.button(tr(&"ui.touch.reset"))
	ScreenKit.on(reset.pressed, func() -> void: _apply(TouchLayout.default_layout()))
	add_child(reset)
	if selected == &"":
		selected = TouchLayout.control_ids()[0]
	refresh()


func _slider(key: StringName, lo: float, hi: float) -> HSlider:
	var row: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	add_child(row)
	var l: Label = ScreenKit.label(tr(StringName("ui.touch." + String(key))))
	l.custom_minimum_size = Vector2(ScreenParams.param("name_col_du"), 0.0)
	row.add_child(l)
	var s: HSlider = HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = TouchLayout.param("slider_step")
	s.custom_minimum_size = Vector2(0.0, ScreenParams.param("button_h_du"))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.focus_mode = Control.FOCUS_ALL
	ScreenKit.on(s.value_changed, func(v: float) -> void:
		if not _busy:
			_apply(TouchLayout.with_scale(layout, selected, v) if key == &"scale" else TouchLayout.with_opacity(layout, selected, v)))
	row.add_child(s)
	return s


func set_layout(p_layout: Dictionary) -> void:
	layout = TouchLayout.sanitize(p_layout)
	refresh()


func select(id: StringName) -> void:
	if TouchLayout.control_ids().has(id):
		selected = id
		refresh()


## Moves the selected control one `nudge_du` step; `dir` is left, up, down or right.
func nudge_selected(dir: StringName) -> void:
	var step: float = TouchLayout.param("nudge_du")
	var d: Vector2 = Vector2(-step if dir == &"left" else (step if dir == &"right" else 0.0), -step if dir == &"up" else (step if dir == &"down" else 0.0))
	_apply(TouchLayout.moved(layout, selected, d))


func preview() -> TouchLayoutPreview:
	return _preview


func pick_button(id: StringName) -> Button:
	return _picks.get(id)


func note_text() -> String:
	return _note.text


func refresh() -> void:
	if _preview == null:
		return
	_busy = true
	_preview.set_layout(layout, selected)
	for id: StringName in _picks:
		_picks[id].set_pressed_no_signal(id == selected)
	_scale.value = TouchLayout.scale_of(layout, selected)
	_opacity.value = TouchLayout.opacity_of(layout, selected)
	_mirror.set_pressed_no_signal(TouchLayout.is_mirrored(layout))
	_note.text = _warning()
	_busy = false


func _warning() -> String:
	if TouchLayout.right_half_count(layout) > int(TouchLayout.param("max_right_half")):
		return tr(&"ui.touch.too_many_right")
	if not TouchLayout.spacing_violations(layout).is_empty():
		return tr(&"ui.touch.too_close").format({"gap": int(TouchLayout.param("min_gap_du"))})
	return ""


func _apply(next: Dictionary) -> void:
	var clean: Dictionary = TouchLayout.sanitize(next)
	if clean == layout:
		return
	layout = clean
	refresh()
	layout_changed.emit(layout)
