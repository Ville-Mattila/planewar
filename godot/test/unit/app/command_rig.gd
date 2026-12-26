class_name AppCommandRig extends RefCounted
## APP-05 test rig: real `InputEvent`s through `Input.parse_input_event` (the path a device takes), no direct calls into
## the match. Positions are canvas du; they are turned into window pixels here.

const HOLD_FRAMES: int = 6

var tree: SceneTree
var root: BootRoot


func _init(p_tree: SceneTree, p_root: BootRoot) -> void:
	tree = p_tree
	root = p_root


func send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _px(at: Vector2) -> Vector2:
	return tree.root.get_final_transform() * at


func motion(at: Vector2) -> void:
	var m: InputEventMouseMotion = InputEventMouseMotion.new()
	m.position = _px(at)
	m.global_position = m.position
	send(m)


func button(at: Vector2, index: MouseButton, pressed: bool, shift: bool = false) -> void:
	var b: InputEventMouseButton = InputEventMouseButton.new()
	b.position = _px(at)
	b.global_position = b.position
	b.button_index = index
	b.pressed = pressed
	b.shift_pressed = shift
	send(b)


func click(at: Vector2, index: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	motion(at)
	button(at, index, true)
	await tree.process_frame
	button(at, index, false)
	await tree.process_frame


func key(code: Key, pressed: bool) -> void:
	var k: InputEventKey = InputEventKey.new()
	k.keycode = code
	k.physical_keycode = code
	k.pressed = pressed
	send(k)


func tap(code: Key) -> void:
	key(code, true)
	await _hold()
	key(code, false)
	await tree.process_frame


func pad(index: JoyButton, pressed: bool) -> void:
	var b: InputEventJoypadButton = InputEventJoypadButton.new()
	b.device = 0
	b.button_index = index
	b.pressed = pressed
	b.pressure = 1.0 if pressed else 0.0
	send(b)


func pad_tap(index: JoyButton) -> void:
	pad(index, true)
	await _hold()
	pad(index, false)
	await tree.process_frame


## A human press lasts longer than a sim tick: hold across a few physics frames, so the 30 Hz mappers see it.
func _hold() -> void:
	for _i: int in HOLD_FRAMES:
		await tree.physics_frame
	await tree.process_frame


## The first visible, enabled Button under `from` whose text is `text`.
static func find_button(from: Node, text: String) -> Button:
	for child: Node in from.get_children():
		var b: Button = child as Button
		if b != null and b.text == text and b.is_visible_in_tree() and not b.disabled:
			return b
		var deeper: Button = find_button(child, text)
		if deeper != null:
			return deeper
	return null


static func centre(c: Control) -> Vector2:
	return c.get_global_rect().get_center()
