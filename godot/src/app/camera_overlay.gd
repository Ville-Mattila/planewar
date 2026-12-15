class_name CameraOverlay extends Control
## UX-67: the two screen-space parts of the `CameraRig`: the reduced-motion black fade of a transition (06 s5.4) and the
## reason toast of a rejected possess ("Piloted by Aino", 06 s5.4). Never takes input. The toast shows for hud.json
## `toast_s` (the HUD toast time) and a newer reason replaces it. Built in code; mount under any CanvasLayer / HudRoot.

const TOP_FRACTION: float = 0.2     ## toast height as a fraction of the control's height

var rig: CameraRig = null
var label: Label = Label.new()
var shade: ColorRect = ColorRect.new()
var left_s: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color.BLACK
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.modulate.a = 0.0
	add_child(shade)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	label.visible = false
	add_child(label)


func bind(r: CameraRig) -> void:
	rig = r
	var _c: int = r.reason_toast.connect(show_reason)


func show_reason(text: String) -> void:
	label.text = text
	label.visible = true
	left_s = HudMath.param("toast_s")
	label.position = Vector2((size.x - label.size.x) * 0.5, size.y * TOP_FRACTION)


func tick(dt: float) -> void:
	if left_s > 0.0:
		left_s = maxf(left_s - dt, 0.0)
		label.visible = left_s > 0.0
	shade.modulate.a = rig.fade if rig != null else 0.0


func _process(delta: float) -> void:
	tick(delta)
