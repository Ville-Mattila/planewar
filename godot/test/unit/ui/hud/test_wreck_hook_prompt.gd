extends GdUnitTestSuite
## UX-52: the Chase HUD wreck-hook prompt (02 s13, 06 s3.2): visibility rule on plain numbers, the same rule read from a
## LocalSimView, the DOCK binding label in all three input classes, and the scene hosting.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const REACH: float = 33.0


func before_test() -> void:
	if not ContentDB.is_loaded():
		var _l: Result = ContentDB.load_all()


func test_constants_mirror_the_sim() -> void:
	assert_int(WreckHookPrompt.FLAG_TETHERED).is_equal(EntityStore.F_TETHERED)
	assert_int(WreckHookPrompt.KIND_SHIP).is_equal(EntityStore.K_SHIP)


func test_rule_needs_slot_wreck_in_reach_and_data() -> void:
	assert_bool(WreckHookPrompt.visible(true, 1, 0, 20.0, REACH)).is_true()
	assert_bool(WreckHookPrompt.visible(true, 1, 0, REACH, REACH)).is_true()
	assert_bool(WreckHookPrompt.visible(true, 1, 0, 34.0, REACH)).is_false()
	assert_bool(WreckHookPrompt.visible(true, 1, 1, 20.0, REACH)).is_false()     # slot taken
	assert_bool(WreckHookPrompt.visible(true, 0, 0, 20.0, REACH)).is_false()     # Dart: no slots
	assert_bool(WreckHookPrompt.visible(true, 2, 1, 20.0, REACH)).is_true()      # Foundry second slot
	assert_bool(WreckHookPrompt.visible(false, 1, 0, 20.0, REACH)).is_false()    # fields not received
	assert_bool(WreckHookPrompt.visible(true, 1, 0, INF, REACH)).is_false()      # no free wreck


func test_view_rule_hauler_dart_towing_and_range() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var d: int = K.put(w, &"dart", 0, 0, 20.0, 3200.0)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(20.0, 3015.0))
	var far: int = K.wreck_at(w, &"dart", 60.0, K.at(20.0, 3100.0))
	var v: SimView = w.view()
	var hid: int = w.store().id_of(h)
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH)).is_true()
	assert_bool(WreckHookPrompt.from_view(v, w.store().id_of(d), 0, REACH)).is_false()
	assert_int(w.economy().salvage.try_attach(h, wr)).is_equal(Salvage.Hook.OK)
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH)).is_false()          # slot full, other wreck far
	assert_int(w.economy().salvage.drop(h)).is_equal(1)
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH)).is_true()
	w.store().pos[far] = w.store().pos[h] + Vector3(0.0, 0.0, 500.0)
	w.store().pos[wr] = w.store().pos[h] + Vector3(0.0, 0.0, 500.0)
	assert_bool(WreckHookPrompt.from_view(v, hid, 1, REACH)).is_false()


func test_base_view_without_data_hides() -> void:
	var v: SimView = SimView.new()
	assert_bool(WreckHookPrompt.from_view(v, 1, 1, REACH)).is_false()


func test_label_for_all_three_input_classes() -> void:
	var store: BindingStore = BindingStore.new()
	assert_str(WreckHookPrompt.binding_label(InputClass.Kind.POINTER, &"kbm", store)).is_equal("F")
	assert_str(WreckHookPrompt.binding_label(InputClass.Kind.GAMEPAD, &"xbox", store)).is_equal(
			Glyphs.pad_label(&"xbox", store.code(BindingStore.PAD, &"dock")))
	assert_str(WreckHookPrompt.binding_label(InputClass.Kind.GAMEPAD, &"ps", store)).is_not_equal("F")
	assert_str(WreckHookPrompt.binding_label(InputClass.Kind.TOUCH, &"kbm", store)).is_equal(TranslationServer.translate(&"ui.remap.action.dock"))
	store.bind(BindingStore.KBM, &"dock", 0, KEY_G)
	assert_str(WreckHookPrompt.binding_label(InputClass.Kind.POINTER, &"kbm", store)).is_equal("G")
	assert_str(WreckHookPrompt.text("F")).is_not_empty()


func test_rect_is_centred_above_the_middle() -> void:
	var r: Rect2 = WreckHookPrompt.rect(Vector2(640.0, 360.0))
	assert_float(r.get_center().x).is_equal_approx(320.0, 0.01)
	assert_float(r.end.y).is_less(180.0)


func test_chase_hud_shows_prompt_only_when_in_reach() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(20.0, 3015.0))
	var hud: ChaseHud = auto_free(load("res://scenes/ui/chase_hud.tscn").instantiate()) as ChaseHud
	add_child(hud)
	hud.layout(Vector2(640.0, 360.0))
	var hid: int = w.store().id_of(h)
	hud.set_input_context(InputClass.Kind.POINTER, &"kbm", BindingStore.new())
	hud.feed(w.view(), hid, null, 0.0)
	assert_bool(hud.hook_prompt.visible).is_true()
	assert_str(hud.hook_prompt.message).is_not_empty()
	assert_int(w.economy().salvage.try_attach(h, wr)).is_equal(Salvage.Hook.OK)
	hud.feed(w.view(), hid, null, 0.0)
	assert_bool(hud.hook_prompt.visible).is_false()
	hud.feed(w.view(), 0, null, 0.0)
	assert_bool(hud.hook_prompt.visible).is_false()
