extends GdUnitTestSuite
## UX-63: `AssistContext.hook_available` is filled each tick by AssistContextFiller: true exactly while the possessed ship has
## a free tow slot and a free wreck within salvage_hook_m (R0 A-108, A-176); false for a ship without slots, out of reach,
## with the slot full, and after release.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")

var _c: ContentSet


func before_test() -> void:
	if not ContentDB.is_loaded():
		var _l: Result = ContentDB.load_all()
	_c = WorldTestKit.content()


func _scene(def: StringName, wreck_dz: float, slot: int = 0) -> Array:
	var w: SimWorld = K.world()
	var h: int = K.put(w, def, slot, 0, 20.0, 3000.0)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(20.0, 3000.0 + wreck_dz))
	var hid: int = w.store().id_of(h)
	assert_int(w.apply_command(Command.possess(0, hid)).code).is_equal(CommandResult.Code.ACCEPTED)
	w.step()
	var _e: Array[SimEvent] = w.drain_events()
	var f: AssistContextFiller = AssistContextFiller.new(_c)
	f.on_possess(hid, w.view())
	return [w, h, wr, hid, f]


func _fill(s: Array) -> bool:
	var w: SimWorld = s[0]
	(s[4] as AssistContextFiller).fill(s[3] as int, 0, w.view(), w.terrain())
	return (s[4] as AssistContextFiller).ctx.hook_available


func test_hauler_next_to_a_free_wreck_has_the_hook() -> void:
	var s: Array = _scene(&"hauler", 15.0)
	assert_bool(_fill(s)).is_true()
	assert_bool((s[4] as AssistContextFiller).ctx.valid).is_true()


func test_wreck_out_of_reach_has_no_hook() -> void:
	assert_bool(_fill(_scene(&"hauler", 200.0))).is_false()


func test_dart_without_tow_slots_has_no_hook() -> void:
	assert_bool(_fill(_scene(&"dart", 15.0))).is_false()


func test_full_slot_has_no_hook_and_release_clears_it() -> void:
	var s: Array = _scene(&"hauler", 15.0)
	var w: SimWorld = s[0]
	assert_bool(_fill(s)).is_true()
	assert_int(w.economy().salvage.try_attach(s[1] as int, s[2] as int)).is_equal(Salvage.Hook.OK)
	assert_bool(_fill(s)).is_false()
	var f: AssistContextFiller = s[4]
	assert_int(w.economy().salvage.drop(s[1] as int)).is_equal(1)
	assert_bool(_fill(s)).is_true()
	f.on_possess(0, w.view())
	assert_bool(f.ctx.hook_available).is_false()


func test_foundry_hauler_towing_one_wreck_still_has_the_hook() -> void:
	var s: Array = _scene(&"hauler", 15.0, K.FOUNDRY_SLOT)
	var w: SimWorld = s[0]
	var _free: int = K.wreck_at(w, &"dart", 60.0, K.at(20.0, 3020.0))
	assert_int(w.economy().salvage.try_attach(s[1] as int, s[2] as int)).is_equal(Salvage.Hook.OK)
	assert_bool(_fill(s)).is_true()   # doctrine-resolved 2 slots, one free
