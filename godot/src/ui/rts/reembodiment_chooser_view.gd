class_name ReembodimentChooserView extends Control
## The three-choice re-embodiment overlay (docs/06 s7.6): 64 du buttons for nearest same-class unit, Core and Roster, keys
## 1/2/3 and gamepad A/X/Y, a countdown to the Tactical-over-Core default. Thin: ReembodimentChooser owns the rules.

const CHOICE_DU: float = 64.0
const FONT_DU: int = 11

var chooser: ReembodimentChooser = ReembodimentChooser.new()
var unit_name: String = ""

var _buttons: Array[Button] = []
var _timer: Label = null


func _ready() -> void:
	visible = false
	_timer = Label.new()
	_timer.add_theme_font_size_override(&"font_size", FONT_DU)
	add_child(_timer)
	for i: int in int(RtsParams.param("chooser_choices")):
		var b: Button = Button.new()
		b.focus_mode = Control.FOCUS_ALL
		b.size = Vector2(240.0, CHOICE_DU)
		b.position = Vector2(0.0, 24.0 + (CHOICE_DU + 8.0) * float(i))
		b.add_theme_font_size_override(&"font_size", FONT_DU)
		var _c: int = b.pressed.connect(func() -> void: var _ok: bool = chooser.choose(i))
		add_child(b)
		_buttons.append(b)
	var _d: int = chooser.chosen.connect(func(_c2: ReembodimentChooser.Choice, _cmd: Command) -> void: visible = false)


## Opens after the death cam; the host connects `chooser.chosen` to submit the command and move the camera.
func open(v: SimView, player: int, team: int, def_id: int, from: Vector3) -> void:
	chooser.start(v, player, team, def_id, from)
	visible = true
	_refresh_text()
	if not _buttons.is_empty():
		_buttons[0 if chooser.available(ReembodimentChooser.Choice.SAME_CLASS) else 1].grab_focus()


func _refresh_text() -> void:
	var same: bool = chooser.available(ReembodimentChooser.Choice.SAME_CLASS)
	_buttons[0].disabled = not same
	_buttons[0].text = "1  " + (tr(&"ui.choose.same_class").format({"unit": unit_name, "dist": Fmt.distance_m(chooser.same_class_dist_m, TranslationServer.get_locale())}) if same else tr(&"ui.choose.same_class_none"))
	_buttons[1].text = "2  " + tr(&"ui.choose.core")
	_buttons[2].text = "3  " + tr(&"ui.choose.roster")
	_timer.text = tr(&"ui.choose.timer").format({"s": ceili(chooser.left_s)})


func _process(dt: float) -> void:
	if chooser.open:
		chooser.tick(dt)
		if chooser.open:
			_timer.text = tr(&"ui.choose.timer").format({"s": ceili(chooser.left_s)})


func _unhandled_input(e: InputEvent) -> void:
	if not chooser.open:
		return
	var i: int = -1
	if e is InputEventKey and (e as InputEventKey).pressed:
		i = ReembodimentChooser.index_for_key((e as InputEventKey).physical_keycode)
	elif e is InputEventJoypadButton and (e as InputEventJoypadButton).pressed:
		i = ReembodimentChooser.index_for_button((e as InputEventJoypadButton).button_index)
	if i >= 0 and chooser.choose(i):
		get_viewport().set_input_as_handled()
