class_name StartGateScreen extends FlowScreen
## Web "Tap to start" (06 s9.1 "Start gate"): the first gesture, which unlocks audio and allows fullscreen. States:
## WAITING only; the boot hand-off skips it when `navigator.userActivation.hasBeenActive`.

signal started

const WIDTH_DU: float = 420.0   ## matches the main menu panel

var _tap: Button


func _ready() -> void:
	var box: VBoxContainer = ScreenKit.shell(self, WIDTH_DU)
	box.add_child(ScreenKit.label(tr(&"ui.boot.title"), int(ScreenParams.param("title_font_du"))))
	_tap = ScreenKit.button(tr(&"ui.start.tap"))
	ScreenKit.on(_tap.pressed, func() -> void: started.emit())
	box.add_child(_tap)


func initial_focus() -> Control:
	return _tap
