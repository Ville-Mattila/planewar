class_name PerfOverlay extends CanvasLayer
## F3 performance overlay (03 s12.1; TA-32). Hidden at start; F3 toggles it. Samples PerfOverlayMetrics once per
## SAMPLE_PERIOD_S (frame, sim, draw calls, triangles, memory). On web the same line goes to the browser console every
## sample period through `print` (Godot's web export writes print output to the browser console.log; no JavaScriptBridge
## here, D9 and the presentation -> platform edge are not allowed), whether or not the overlay is visible.
## Presentation only: never reads the sim.

const TOGGLE_KEY: Key = KEY_F3
const SAMPLE_PERIOD_S: float = 1.0
const FONT_SIZE: int = 14
const LABEL_OFFSET: Vector2 = Vector2(8.0, 8.0)

@export var console_on_web: bool = true

var last_line: String = ""
var _label: Label = null
var _acc: float = 0.0


static func is_toggle_event(event: InputEvent) -> bool:
	var k: InputEventKey = event as InputEventKey
	return k != null and k.pressed and not k.echo and k.keycode == TOGGLE_KEY


func _ready() -> void:
	layer = 100
	_label = Label.new()
	_label.position = LABEL_OFFSET
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	add_child(_label)
	visible = false


func _process(delta: float) -> void:
	_acc += delta
	if _acc < SAMPLE_PERIOD_S:
		return
	_acc = 0.0
	var _s: String = sample_now()


func _unhandled_input(event: InputEvent) -> void:
	if is_toggle_event(event):
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	visible = not visible


## Reads the monitors now, updates the label and (on web) the console. Returns the line that was formatted.
func sample_now() -> String:
	var m: Dictionary = PerfOverlayMetrics.read()
	last_line = PerfOverlayMetrics.format_line(m)
	if _label != null:
		_label.text = last_line
	if OS.has_feature("web") and console_on_web:
		print(PerfOverlayMetrics.console_line(m))
	return last_line
