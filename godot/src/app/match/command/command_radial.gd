class_name CommandRadial extends Control
## APP-05 (06 s3.3 ORDER_MENU): the order menu round a screen point: Move here, Hold, Return, Follow. Buttons never take
## focus (keys and pad stay with the match); a click or a release over an item picks it.

signal chosen(item: StringName)

const ITEMS: Array[StringName] = [&"move", &"hold", &"return", &"follow"]
const OFFSETS: Array[Vector2] = [Vector2(0.0, -64.0), Vector2(96.0, 0.0), Vector2(0.0, 64.0), Vector2(-96.0, 0.0)]
const ITEM_SIZE: Vector2 = Vector2(88.0, 40.0)

var is_open: bool = false
var pad: bool = false                ## gamepad words
var at: Vector2 = Vector2.ZERO
var ground: Vector3 = Vector3.ZERO   ## the world point the menu was opened on (the host)

var _buttons: Array[Button] = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false


func _ready() -> void:
	for i: int in ITEMS.size():
		var b: Button = ScreenKit.button(tr(StringName("ui.cmd.radial.%s" % ITEMS[i])))
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = ITEM_SIZE
		ScreenKit.on(b.pressed, choose.bind(ITEMS[i]))
		add_child(b)
		_buttons.append(b)


func open(pos: Vector2) -> void:
	at = pos
	is_open = true
	visible = true
	_buttons[ITEMS.find(&"follow")].text = tr(&"ui.cmd.radial.follow_pad" if pad else &"ui.cmd.radial.follow")
	for i: int in _buttons.size():
		_buttons[i].position = pos + OFFSETS[i] - ITEM_SIZE * 0.5
		_buttons[i].size = ITEM_SIZE


func close() -> void:
	is_open = false
	visible = false


func button_of(item: StringName) -> Button:
	var i: int = ITEMS.find(item)
	return _buttons[i] if i >= 0 and i < _buttons.size() else null


## The item under `pos`, or in the direction `stick` (pad: left stick), else &"".
func item_at(pos: Vector2, stick: Vector2 = Vector2.ZERO) -> StringName:
	if stick.length() > 0.5:
		var best: int = 0
		for i: int in OFFSETS.size():
			if OFFSETS[i].normalized().dot(stick) > OFFSETS[best].normalized().dot(stick):
				best = i
		return ITEMS[best]
	for i: int in _buttons.size():
		if Rect2(at + OFFSETS[i] - ITEM_SIZE * 0.5, ITEM_SIZE).has_point(pos):
			return ITEMS[i]
	return &""


## Picks `item` and closes.
func choose(item: StringName) -> void:
	close()
	chosen.emit(item)
