extends GdUnitTestSuite
## UX-58: ChaseHudHost pushes the input context to ChaseHud, so the wreck-hook prompt names the right DOCK binding.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")

var _w: SimWorld
var _hud: ChaseHud
var _host: ChaseHudHost
var _router: InputRouter
var _hid: int = 0


func before_test() -> void:
	if not ContentDB.is_loaded():
		var _l: Result = ContentDB.load_all()
	_w = K.world()
	var h: int = K.put(_w, &"hauler", 0, 0, 20.0, 3000.0)
	var _wr: int = K.wreck_at(_w, &"dart", 60.0, K.at(20.0, 3015.0))
	_hid = _w.store().id_of(h)
	_hud = auto_free(load("res://scenes/ui/chase_hud.tscn").instantiate()) as ChaseHud
	add_child(_hud)
	_hud.layout(Vector2(640.0, 360.0))
	_router = auto_free(InputRouter.new()) as InputRouter
	_host = auto_free(ChaseHudHost.new()) as ChaseHudHost
	_host.hud = _hud
	_host.view = _w.view()
	var _c: Error = _w.apply_command(Command.possess(0, _hid)).code as Error
	_w.step()
	_host.possessed_id = _hid


func _label(kind: int, glyphs: StringName, store: BindingStore) -> String:
	return WreckHookPrompt.text(WreckHookPrompt.binding_label(kind, glyphs, store))


func test_class_switch_changes_prompt() -> void:
	var store: BindingStore = BindingStore.new()
	_host.bind_input(_router, store)
	_host.refresh()
	assert_bool(_hud.hook_prompt.visible).is_true()
	assert_str(_hud.hook_prompt.message).is_equal(_label(_router.input_class(), _router.current_glyph_set(), store))
	var pad: InputEventJoypadButton = InputEventJoypadButton.new()
	pad.pressed = true
	_router.route_event(pad, 1000)
	assert_int(_router.input_class()).is_equal(InputClass.Kind.GAMEPAD)
	_host.refresh()
	assert_str(_hud.hook_prompt.message).is_equal(_label(InputClass.Kind.GAMEPAD, _router.current_glyph_set(), store))
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.pressed = true
	_router.route_event(touch, 2000)
	_host.refresh()
	assert_str(_hud.hook_prompt.message).is_equal(_label(InputClass.Kind.TOUCH, _router.current_glyph_set(), store))


func test_remap_changes_prompt() -> void:
	var store: BindingStore = BindingStore.new()
	_host.bind_input(_router, store)
	_host.refresh()
	var before: String = _hud.hook_prompt.message
	var _r: StringName = store.bind(BindingStore.KBM, &"dock", 0, KEY_J)
	_host.refresh()
	assert_str(_hud.hook_prompt.message).is_not_equal(before)
	assert_str(_hud.hook_prompt.message).is_equal(_label(_router.input_class(), _router.current_glyph_set(), store))
	var other: BindingStore = BindingStore.new()
	var _r2: StringName = other.bind(BindingStore.KBM, &"dock", 0, KEY_K)
	_host.set_bindings(other)
	_host.refresh()
	assert_str(_hud.hook_prompt.message).is_equal(_label(_router.input_class(), _router.current_glyph_set(), other))
