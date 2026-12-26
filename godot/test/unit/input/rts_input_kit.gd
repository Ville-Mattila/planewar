class_name RtsInputKit extends RefCounted
## Drives a real InputRouter with synthetic events on an injected clock and records the intents (UX-71 tests).
## Steps are arrays: ["key", code, pressed, {props}], ["pad", button, pressed], ["axis", axis, value],
## ["mouse", button, pressed, pos, {props}], ["motion", pos, {props}], ["wait", ms] (advances the clock and polls the
## holds), ["tick"] (one 0.1 s held-input tick), ["ctx", &"placement_armed" | &"drawer_focused" | &"has_selection"].

const SIZE: Vector2 = Vector2(1000.0, 600.0)
const CENTRE: Vector2 = Vector2(500.0, 300.0)

var router: InputRouter
var now: int = 1000
var got: Array = []   # [kind, payload]


func _init(p_router: InputRouter) -> void:
	router = p_router
	router.set_mode(InputRouter.Mode.RTS)
	router.rts_mapper.viewport_size = SIZE
	var _c: int = router.intent.connect(_on_intent)


func _on_intent(kind: StringName, payload: Dictionary) -> void:
	got.append([kind, payload])


func kinds() -> Array[StringName]:
	var out: Array[StringName] = []
	for r: Array in got:
		out.append(r[0] as StringName)
	return out


func play(steps: Array) -> void:
	for s: Array in steps:
		match String(s[0]):
			"wait":
				now += s[1] as int
				router.poll_gestures(now)
			"tick":
				router.emit_rts_tick(0.1)
			"ctx":
				router.rts_actions.set(s[1] as StringName, true)
			_:
				router.route_event(event(s), now)


static func event(s: Array) -> InputEvent:
	var e: InputEvent = null
	var props: Dictionary = {}
	match String(s[0]):
		"key":
			var k: InputEventKey = InputEventKey.new()
			k.physical_keycode = s[1] as Key
			k.keycode = s[1] as Key
			k.pressed = s[2] as bool
			e = k
			props = s[3] if s.size() > 3 else {}
		"pad":
			var b: InputEventJoypadButton = InputEventJoypadButton.new()
			b.button_index = s[1] as JoyButton
			b.pressed = s[2] as bool
			e = b
		"axis":
			var a: InputEventJoypadMotion = InputEventJoypadMotion.new()
			a.axis = s[1] as JoyAxis
			a.axis_value = s[2] as float
			e = a
		"mouse":
			var m: InputEventMouseButton = InputEventMouseButton.new()
			m.button_index = s[1] as MouseButton
			m.pressed = s[2] as bool
			m.position = s[3] as Vector2
			e = m
			props = s[4] if s.size() > 4 else {}
		"motion":
			var mm: InputEventMouseMotion = InputEventMouseMotion.new()
			mm.position = s[1] as Vector2
			e = mm
			props = s[2] if s.size() > 2 else {}
	for p: String in props:
		e.set(p, props[p])
	return e
