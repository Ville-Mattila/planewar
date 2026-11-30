extends GdUnitTestSuite
## NET-63 W13 (sim/salvage/MODULE.md; R0 B.34 A-165, B.23 A-116): TETHERED(a = wreck, b = ship) once per hook (W6 order hook, W12
## DOCK hook, try_attach), UNTETHERED(a = wreck, b = ship) when a tow ends other than by the wreck's delivery or death
## (drop, the towing ship's death). Delivery and expiry emit none of the two. SimEvent.Kind is append-only: 34, 35.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const HOVER_EAST: float = 60.0


func _pair(w: SimWorld, owner: int = 0, east: float = 3000.0) -> Vector2i:
	var h: int = K.put(w, &"hauler", owner, 0, 20.0, east)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, east))
	return Vector2i(h, wr)


func _kinds(ev: Array[SimEvent]) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for e: SimEvent in ev:
		if e.kind == SimEvent.Kind.TETHERED or e.kind == SimEvent.Kind.UNTETHERED:
			var _a: bool = out.push_back(e.kind)
	return out


func test_the_two_kinds_are_appended_at_the_end() -> void:
	assert_int(SimEvent.Kind.CANISTER_COLLECTED).is_equal(33)
	assert_int(SimEvent.Kind.TETHERED).is_equal(34)
	assert_int(SimEvent.Kind.UNTETHERED).is_equal(35)


func test_try_attach_emits_one_tethered_with_wreck_then_ship() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	var _d: Array[SimEvent] = w.drain_events()
	assert_int(w.economy().salvage.try_attach(p.x, p.y)).is_equal(Salvage.Hook.OK)
	var ev: Array[SimEvent] = K.of_kind(w.drain_events(), SimEvent.Kind.TETHERED)
	assert_int(ev.size()).is_equal(1)
	assert_int(ev[0].a).is_equal(w.store().id_of(p.y))
	assert_int(ev[0].b).is_equal(w.store().id_of(p.x))
	assert_int(ev[0].team).is_equal(-1)


func test_a_failed_hook_emits_nothing() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	var far: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3500.0))
	var _d: Array[SimEvent] = w.drain_events()
	assert_int(w.economy().salvage.try_attach(p.x, far)).is_equal(Salvage.Hook.TOO_FAR)
	assert_int(_kinds(w.drain_events()).size()).is_equal(0)


func test_the_order_hook_of_step_10_emits_one_tethered() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	K.haul(w, p.x, OrderSpec.HaulMode.TOW, w.store().id_of(p.y))
	var ev: Array[SimEvent] = K.steps(w, 3)                                   # hooks once, then nothing more
	assert_array(Array(_kinds(ev))).is_equal([SimEvent.Kind.TETHERED])
	var t: Array[SimEvent] = K.of_kind(ev, SimEvent.Kind.TETHERED)
	assert_int(t[0].a).is_equal(w.store().id_of(p.y))
	assert_int(t[0].b).is_equal(w.store().id_of(p.x))


func test_the_dock_hook_emits_one_tethered() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	assert_bool(DockingTestKit.possess(w, w.store().id_of(p.x), 0)).is_true()
	var _d: Array[SimEvent] = w.drain_events()
	DockingTestKit.step_piloted(w, 0, PilotInput.DOCK)
	var ev: Array[SimEvent] = w.drain_events()
	assert_array(Array(_kinds(ev))).is_equal([SimEvent.Kind.TETHERED])
	DockingTestKit.step_piloted(w, 0, PilotInput.DOCK)                        # a held DOCK is one edge: no second event
	assert_int(_kinds(w.drain_events()).size()).is_equal(0)


func test_drop_emits_untethered_per_wreck_and_a_second_drop_none() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", K.FOUNDRY_SLOT, 0, 20.0, 3000.0)
	var a: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0))
	var b: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3004.0))
	var sal: Salvage = w.economy().salvage
	assert_int(sal.try_attach(h, a)).is_equal(Salvage.Hook.OK)
	assert_int(sal.try_attach(h, b)).is_equal(Salvage.Hook.OK)
	var _d: Array[SimEvent] = w.drain_events()
	assert_int(sal.drop(h)).is_equal(2)
	var ev: Array[SimEvent] = K.of_kind(w.drain_events(), SimEvent.Kind.UNTETHERED)
	assert_int(ev.size()).is_equal(2)
	assert_int(ev[0].a).is_equal(w.store().id_of(a))
	assert_int(ev[1].a).is_equal(w.store().id_of(b))
	assert_int(ev[0].b).is_equal(w.store().id_of(h))
	assert_int(sal.drop(h)).is_equal(0)
	assert_int(_kinds(w.drain_events()).size()).is_equal(0)


func test_the_towing_ships_death_emits_untethered_for_its_wreck() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	var hid: int = w.store().id_of(p.x)
	assert_int(w.economy().salvage.try_attach(p.x, p.y)).is_equal(Salvage.Hook.OK)
	var _d: Array[SimEvent] = w.drain_events()
	var ev: Array[SimEvent] = K.kill(w, p.x)
	var u: Array[SimEvent] = K.of_kind(ev, SimEvent.Kind.UNTETHERED)
	assert_int(u.size()).is_equal(1)
	assert_int(u[0].a).is_equal(w.store().id_of(p.y))
	assert_int(u[0].b).is_equal(hid)


func test_delivery_ends_the_tow_without_untethered() -> void:
	var w: SimWorld = K.world()
	var _ref: int = K.put(w, &"refinery", 0, 0, 0.0, 3000.0)
	var h: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0 + HOVER_EAST)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0 + HOVER_EAST))
	assert_int(w.economy().salvage.try_attach(h, wr)).is_equal(Salvage.Hook.OK)
	var ev: Array[SimEvent] = K.steps(w, 1)
	assert_int(K.of_kind(ev, SimEvent.Kind.WRECK_SALVAGED).size()).is_equal(1)
	assert_array(Array(_kinds(ev))).is_equal([SimEvent.Kind.TETHERED])       # only the hook (emitted before the step)
	assert_int(K.of_kind(ev, SimEvent.Kind.UNTETHERED).size()).is_equal(0)


func test_expiry_of_a_towed_wreck_ends_the_tow_without_untethered() -> void:
	var w: SimWorld = K.world()
	var p: Vector2i = _pair(w)
	assert_int(w.economy().salvage.try_attach(p.x, p.y)).is_equal(Salvage.Hook.OK)
	w.store().spawn_tick[p.y] = w.tick() - 100000                               # past wreck_lifetime_s
	var ev: Array[SimEvent] = K.steps(w, 1)
	assert_int(K.of_kind(ev, SimEvent.Kind.DEATH).size()).is_equal(1)
	assert_int(K.of_kind(ev, SimEvent.Kind.UNTETHERED).size()).is_equal(0)
