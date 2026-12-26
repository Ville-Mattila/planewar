class_name MatchScreen extends FlowScreen
## APP-04: the MATCH screen. The world and HUD belong to the `MatchHost` under it; this adds the pause button (touch and
## mouse) and answers back / Esc / Android back with a pause. It never takes focus and never eats other input.

signal pause_requested

var button: Button = null
var back_first: Callable = Callable()   ## () -> bool: closed an overlay, so no pause
var pad_back: Callable = Callable()     ## () -> bool: pad B is this screen's now (else the router has it)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	button = ScreenKit.button(tr(&"ui.match.pause"))
	button.focus_mode = Control.FOCUS_NONE
	button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, int(ScreenParams.param("match_pause_margin_du")))
	button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ScreenKit.on(button.pressed, func() -> void: pause_requested.emit())
	add_child(button)


func takes_pad_back() -> bool:
	return pad_back.is_valid() and pad_back.call() == true


func handle_back() -> bool:
	if back_first.is_valid() and back_first.call():
		return true
	pause_requested.emit()
	return true
