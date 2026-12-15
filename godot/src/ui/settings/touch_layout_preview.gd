class_name TouchLayoutPreview extends Control
## The reference safe rect of the Chase touch layout (06 s4.3) drawn at `zoom`, with one box per control. Pointer or
## touch press selects the top-most box and a drag moves it (UX-28); the editor owns the layout and applies the move.
## Drawing only: every decision is TouchLayout's.

signal control_picked(id: StringName)
signal control_dragged(id: StringName, delta_du: Vector2)

var layout: Dictionary = TouchLayout.default_layout()
var selected: StringName = &""
var zoom: float = 1.0
var interactive: bool = true

var _drag_id: StringName = &""
var _finger: int = -2    ## -2 none, -1 mouse, >= 0 touch index


func _ready() -> void:
	zoom = TouchLayout.param("preview_zoom")
	custom_minimum_size = TouchLayout.ref_size() * zoom
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_layout(p_layout: Dictionary, p_selected: StringName) -> void:
	layout = p_layout
	selected = p_selected
	queue_redraw()


## The id of the box under `p_pos` (control-local du), later ids on top, or &"".
func pick(p_pos: Vector2) -> StringName:
	var ids: Array[StringName] = TouchLayout.control_ids()
	for i: int in range(ids.size() - 1, -1, -1):
		if TouchLayout.rect_of(layout, ids[i]).has_point(p_pos / zoom):
			return ids[i]
	return &""


func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_press((event as InputEventMouseButton).pressed, -1, (event as InputEventMouseButton).position)
	elif event is InputEventMouseMotion and _finger == -1:
		_move((event as InputEventMouseMotion).relative)
	elif event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event
		_press(st.pressed, st.index, st.position)
	elif event is InputEventScreenDrag and (event as InputEventScreenDrag).index == _finger:
		_move((event as InputEventScreenDrag).relative)


func _press(down: bool, finger: int, p_pos: Vector2) -> void:
	if down and _finger == -2:
		_drag_id = pick(p_pos)
		if _drag_id != &"":
			_finger = finger
			control_picked.emit(_drag_id)
	elif not down and finger == _finger:
		_finger = -2
		_drag_id = &""


func _move(relative: Vector2) -> void:
	if _drag_id != &"":
		control_dragged.emit(_drag_id, relative / zoom)


func _draw() -> void:
	var ref: Vector2 = TouchLayout.ref_size() * zoom
	draw_rect(Rect2(Vector2.ZERO, ref), UiTokens.UI_BG_1)
	draw_rect(Rect2(Vector2.ZERO, ref), UiTokens.UI_LINE, false, 1.0)
	draw_line(Vector2(ref.x * 0.5, 0.0), Vector2(ref.x * 0.5, ref.y), UiTokens.UI_LINE, 1.0)
	var bad: Dictionary = {}
	for pair: PackedStringArray in TouchLayout.spacing_violations(layout):
		bad[pair[0]] = true
		bad[pair[1]] = true
	var font: Font = get_theme_default_font()
	var px: int = ScreenKit.font_px()
	for id: StringName in TouchLayout.control_ids():
		var r: Rect2 = TouchLayout.rect_of(layout, id)
		var box: Rect2 = Rect2(r.position * zoom, r.size * zoom)
		var fill: Color = Color(UiTokens.UI_BG_2, TouchLayout.opacity_of(layout, id))
		draw_rect(box, fill)
		var edge: Color = UiTokens.UI_ACCENT if id == selected else (UiTokens.UI_WARN if bad.has(String(id)) else UiTokens.UI_LINE)
		draw_rect(box, edge, false, 3.0 if id == selected else 1.0)
		draw_string(font, box.position + Vector2(4.0, px + 2.0), tr(StringName("ui.touch.ctl." + String(id))),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, px, UiTokens.UI_TEXT)
