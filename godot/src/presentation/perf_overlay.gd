class_name PerfOverlay extends CanvasLayer
## F3 performance overlay (03 s12.1; TA-32). Hidden at start; F3 toggles it, also while the tree is paused. Frame timing
## is measured only while it is visible: each show starts a new PerfOverlayWindow run and the label reads "--" until the
## first window closes; every SAMPLE_PERIOD_S of wall time the overlay samples PerfOverlayMetrics. On web,
## while the overlay is shown, each sample's line is also printed (`print`: Godot's web export writes print output to
## the browser console.log; no JavaScriptBridge here, D9). Never reads the sim.

const TOGGLE_KEY: Key = KEY_F3
const SAMPLE_PERIOD_S: float = 1.0
const FONT_SIZE: int = 14
const LABEL_OFFSET: Vector2 = Vector2(8.0, 8.0)

@export var console_on_web: bool = true
## True in a web build. A variable (not a call at each sample) so tests can drive the web branch.
var on_web: bool = OS.has_feature("web")
## Receives each web console line; invalid (default) means `print`. Tests replace it.
var web_sink: Callable = Callable()
## Returns the time in microseconds; invalid (default) means Time.get_ticks_usec. Tests replace it.
var clock_usec: Callable = Callable()
var last_line: String = ""
var _label: Label = null
var _window: PerfOverlayWindow = PerfOverlayWindow.new(SAMPLE_PERIOD_S)


## The web line goes out only while shown, and only when the opt-in is on. Pure, so tests pin the rule.
static func web_print_due(on_web_build: bool, shown: bool, opt_in: bool) -> bool:
	return on_web_build and shown and opt_in


static func is_toggle_event(event: InputEvent) -> bool:
	var k: InputEventKey = event as InputEventKey
	return k != null and k.pressed and not k.echo and k.keycode == TOGGLE_KEY


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_label = Label.new()
	_label.position = LABEL_OFFSET
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	add_child(_label)
	visible = false
	var _e: int = visibility_changed.connect(_on_visibility_changed)


func _process(_delta: float) -> void:
	if not visible:
		return
	var now_usec: int = clock_usec.call() if clock_usec.is_valid() else Time.get_ticks_usec()
	if _window.step(now_usec):
		var _s: String = sample_now()


## Each show starts from nothing: no window, and no line left over from the last time it was shown.
func _on_visibility_changed() -> void:
	if visible:
		_window.reset()
		_show_line(PerfOverlayMetrics.read(_window))


func _unhandled_input(event: InputEvent) -> void:
	if is_toggle_event(event):
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	visible = not visible


## Formats the current window and monitors into the label; prints the web line when `web_print_due`.
func sample_now() -> String:
	var m: Dictionary = PerfOverlayMetrics.read(_window)
	_show_line(m)
	if web_print_due(on_web, visible, console_on_web):
		_emit_web(PerfOverlayMetrics.console_line(m))
	return last_line


func _show_line(m: Dictionary) -> void:
	last_line = PerfOverlayMetrics.format_line(m)
	if _label != null:
		_label.text = last_line + "\n" + PerfOverlayMetrics.LEGEND


func _emit_web(line: String) -> void:
	if web_sink.is_valid():
		var _r: Variant = web_sink.call(line)
	else:
		print(line)
