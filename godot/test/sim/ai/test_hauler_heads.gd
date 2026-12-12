extends GdUnitTestSuite
## AI-15 head bookkeeping (R0 B.11 A-61 C4 / C5, B.20 A-108, B.34 A-166 / A-167): the Hauler completes a HAUL / TOW head on
## SALVAGE_DELIVERED for its own id, fails it with INVALID_TARGET when the wreck dies first (EXPIRED) or is hooked by another
## ship, reads the wreck value through `SimView.wreck_ore`, and never completes a RETURN head (Docking does).

const HZ: int = Ai15Kit.HZ


func _scene(life_s: float, wreck_east: float = 1000.0) -> Dictionary:
	var w: SimWorld = Ai15Kit.world(43, life_s)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 2000.0)
	var wreck: int = Ai15Kit.wreck(w, &"dart", 120.0, wreck_east, 500.0)
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(700.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	return {"w": w, "d": d, "refinery": refinery, "wreck": wreck, "h": h}


func _events(w: SimWorld, n: int, out: Array[SimEvent]) -> void:
	for _k: int in n:
		w.step()
		out.append_array(w.drain_events())


func _of(out: Array[SimEvent], kind: SimEvent.Kind, id: int) -> Array[SimEvent]:
	var r: Array[SimEvent] = []
	for e: SimEvent in out:
		if e.kind == kind and e.a == id:
			r.append(e)
	return r


func test_a_tow_head_completes_on_salvage_delivered() -> void:
	var c: Dictionary = _scene(300.0)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	Ai15Kit.haul(w, h, OrderSpec.HaulMode.TOW, c["wreck"])
	var log: Array[SimEvent] = []
	_events(w, 150 * HZ, log)
	assert_int(_of(log, SimEvent.Kind.SALVAGE_DELIVERED, h).size()).is_equal(1)
	assert_int(_of(log, SimEvent.Kind.ORDER_DONE, h).size()).is_equal(1)
	assert_int(roundi(_of(log, SimEvent.Kind.ORDER_DONE, h)[0].value)).is_equal(OrderSpec.Kind.HAUL)
	assert_object(w.view().order_head(h)).is_null()
	assert_int(_of(log, SimEvent.Kind.ORDER_FAILED, h).size()).is_equal(0)


func test_the_head_fails_with_invalid_target_when_the_wreck_expires_first() -> void:
	var c: Dictionary = _scene(8.0)   # gone in 8 s, long before the Hauler is there
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	Ai15Kit.haul(w, h, OrderSpec.HaulMode.TOW, c["wreck"])
	var log: Array[SimEvent] = []
	_events(w, 30 * HZ, log)
	var deaths: Array[SimEvent] = _of(log, SimEvent.Kind.DEATH, c["wreck"])
	assert_int(deaths.size()).is_equal(1)
	assert_int(deaths[0].extra[0]).is_equal(SimEvent.DeathCause.EXPIRED)
	var failed: Array[SimEvent] = _of(log, SimEvent.Kind.ORDER_FAILED, h)
	assert_int(failed.size()).is_equal(1)
	assert_int(failed[0].extra[0]).is_equal(ControlMachine.OrderFail.INVALID_TARGET)
	assert_object(w.view().order_head(h)).is_null()
	assert_int(_of(log, SimEvent.Kind.ORDER_DONE, h).size()).is_equal(0)


func test_the_head_fails_when_another_ship_hooks_the_wreck() -> void:
	var c: Dictionary = _scene(300.0)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var other: int = Ai15Kit.hauler(w, c["d"], 2, Ai15Kit.above(w, Ai15Kit.dir_at(-3000.0), 400.0), Vector3(0, 30, 0), Vector3(0, 1, 0))
	Ai15Kit.haul(w, h, OrderSpec.HaulMode.TOW, c["wreck"])
	var ws: int = EntityId.slot(c["wreck"])
	w.store().flags[ws] |= EntityStore.F_TETHERED   # hooked by `other` (the sim's W6 link: wreck.link = the hauler)
	w.store().link[ws] = other
	var log: Array[SimEvent] = []
	_events(w, 5 * HZ, log)
	var failed: Array[SimEvent] = _of(log, SimEvent.Kind.ORDER_FAILED, h)
	assert_int(failed.size()).is_equal(1)
	assert_int(failed[0].extra[0]).is_equal(ControlMachine.OrderFail.INVALID_TARGET)


func test_the_hauler_never_completes_a_return_head() -> void:
	var c: Dictionary = _scene(300.0)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var pad: int = DockingTestKit.pad(w, &"pad", 0, 0, 2500.0)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.RETURN, pad)
	var _r: OrderQueue.Push = w._orders.push(EntityId.slot(h), OrderQueue.STANDING, spec)
	var log: Array[SimEvent] = []
	_events(w, 20 * HZ, log)   # still flying to the pad: the brain flies it, Docking alone completes it
	assert_int(_of(log, SimEvent.Kind.ORDER_DONE, h).size()).is_equal(0)
	assert_int(_of(log, SimEvent.Kind.ORDER_FAILED, h).size()).is_equal(0)
	assert_int(w.view().order_head(h).kind).is_equal(OrderSpec.Kind.RETURN)


func test_the_wreck_value_is_read_through_the_view() -> void:
	var c: Dictionary = _scene(300.0)
	var w: SimWorld = c["w"]
	assert_float(w.view().wreck_ore(c["wreck"])).is_equal(120.0)
	var hp: HaulerParams = Ai15Kit.brain_of(c["d"]).hp
	assert_float(hp.hook_m).is_equal(Ai15Kit.content().economy.salvage_hook_m)


# The hover height follows the sim's hook reach (acceptance_append: `salvage_hook_m`), no brain constant: change the reach and
# the brain's hover moves with it, strictly inside the reach.
func test_the_hook_hover_height_follows_salvage_hook_m() -> void:
	var c: ContentSet = Ai15Kit.content()
	var ap: Dictionary = Ai15Kit.ap()
	var def: ShipDef = Ai15Kit.ship(&"hauler")
	var keep: float = c.economy.salvage_hook_m
	var a: HaulerParams = HaulerParams.from_content(c, ap, def)
	c.economy.salvage_hook_m = keep * 2.0
	var b: HaulerParams = HaulerParams.from_content(c, ap, def)
	c.economy.salvage_hook_m = keep
	assert_float(a.hover_m).is_greater(0.0)
	assert_float(a.hover_m).is_less(a.hook_m)
	assert_float(b.hover_m).is_equal_approx(a.hover_m * 2.0, 1.0e-4)
