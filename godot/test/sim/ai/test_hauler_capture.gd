extends GdUnitTestSuite
## AI-15 capture (R0 B.30 A-146 / A-147; 05 s6.5 CAPTURE): the Hauler lands on an open relay pad its team does not hold,
## stays DOCKED until `SimView.team(relay)` is its own (the sim's R1: 20 s docked) and completes the head, or until the
## order is replaced; it never takes the paused-fuel exit there (D14: no service on another team's pad); an occupied pad
## aborts; a hull that drops more than `capture_hp_drop` takes off and the head fails.

const HZ: int = Ai15Kit.HZ


func _scene() -> Dictionary:
	var w: SimWorld = Ai15Kit.world(41)
	var d: AiDriver = Ai15Kit.driver(w)
	var relay: int = Ai15Kit.put_neutral(w, &"relay_station", 1200.0)
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(300.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	Ai15Kit.haul(w, h, OrderSpec.HaulMode.CAPTURE, relay)
	return {"w": w, "d": d, "relay": relay, "h": h}


func test_captures_the_relay_and_completes_the_head() -> void:
	var c: Dictionary = _scene()
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var acc: Dictionary = {"docked": 0, "docked_before_flip": 0, "flip_tick": -1, "tags": {}}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		var tag: int = v.ai_tag(h)
		(acc["tags"] as Dictionary)[tag] = true
		if acc["flip_tick"] < 0 and v.team(c["relay"]) == 0:
			acc["flip_tick"] = w.tick()
		if v.link(h) == c["relay"] and acc["flip_tick"] < 0:
			acc["docked"] += 1
			if tag == AiTag.Tag.DOCKED:
				acc["docked_before_flip"] += 1
		return true
	var _n: int = Ai15Kit.run(w, 150 * HZ, each)
	print("capture: flip at %d, docked ticks %d (DOCKED %d), tags %s" % [acc["flip_tick"], acc["docked"], acc["docked_before_flip"], (acc["tags"] as Dictionary).keys()])
	assert_int(w.view().team(c["relay"])).is_equal(0)
	assert_int(acc["docked"]).is_greater(HZ * 15)
	assert_int(acc["docked_before_flip"]).is_greater_equal(acc["docked"] - 15)   # the settle ticks after the touchdown
	assert_object(w.view().order_head(h)).is_null()   # the head completed (ORDER_DONE), nothing queued behind it


func test_a_replaced_order_leaves_the_pad() -> void:
	var c: Dictionary = _scene()
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var acc: Dictionary = {"docked": false}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		acc["docked"] = w.view().link(h) == c["relay"]
		return not acc["docked"] or w.tick() < 0
	var _n: int = Ai15Kit.run(w, 120 * HZ, each)
	assert_bool(acc["docked"]).is_true()
	assert_int(w.view().team(c["relay"])).is_not_equal(0)   # still capturing (20 s)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HOLD, 0)
	var _r: OrderQueue.Push = w._orders.push(EntityId.slot(h), OrderQueue.STANDING, spec)
	var left: int = Ai15Kit.run(w, 15 * HZ, func(_e: Array[SimEvent]) -> bool: return w.view().link(h) == c["relay"])
	assert_int(left).is_less(15 * HZ)
	assert_int(w.view().link(h)).is_not_equal(c["relay"])


func test_capture_never_takes_the_paused_fuel_exit() -> void:
	var c: Dictionary = _scene()
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	w._players.team_ice[0] = 0   # an empty pool: on a service pad this is the paused-fuel exit (fuel is above 50 %)
	var _n: int = Ai15Kit.run(w, 120 * HZ, func(_e: Array[SimEvent]) -> bool: return w.view().link(h) != c["relay"])
	assert_int(w.view().link(h)).is_equal(c["relay"])
	assert_float(w.view().fuel01(h)).is_greater_equal(0.5)
	var _m: int = Ai15Kit.run(w, 3 * HZ)
	assert_int(w.view().ai_tag(h)).is_equal(AiTag.Tag.DOCKED)
	var _k: int = Ai15Kit.run(w, 12 * HZ)
	assert_int(w.view().link(h)).is_equal(c["relay"])
	assert_int(w.view().ai_tag(h)).is_equal(AiTag.Tag.DOCKED)


func test_an_occupied_pad_is_not_landed_on() -> void:
	var c: Dictionary = _scene()
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	# A foe Hauler 900 m out lands first and holds the pad (its 20 s capture, then its service stay); ours starts 2100 m out
	# and arrives while it is busy: it must stay out, unhurt.
	var far: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(-900.0), 150.0)
	w.store().pos[EntityId.slot(h)] = far
	var foe: int = Ai15Kit.hauler(w, c["d"], Ai15Kit.FOE, Ai15Kit.above(w, Ai15Kit.dir_at(300.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	Ai15Kit.haul(w, foe, OrderSpec.HaulMode.CAPTURE, c["relay"])
	var acc: Dictionary = {"busy_ticks": 0, "ours_in_while_busy": false, "near_while_busy": 0}
	var each: Callable = func(_e: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		if v.link(foe) == c["relay"]:
			acc["busy_ticks"] += 1
			acc["ours_in_while_busy"] = acc["ours_in_while_busy"] or v.link(h) == c["relay"]
			if v.pos(h).distance_to(v.pos(c["relay"])) < 500.0:   # the hold circle is 400 m
				acc["near_while_busy"] += 1
		return true
	var _n: int = Ai15Kit.run(w, 100 * HZ, each)
	print("occupied: busy %d ticks, ours near for %d, ours docked while busy %s" % [acc["busy_ticks"], acc["near_while_busy"], acc["ours_in_while_busy"]])
	assert_int(acc["busy_ticks"]).is_greater(10 * HZ)
	assert_bool(acc["ours_in_while_busy"]).is_false()
	assert_int(acc["near_while_busy"]).is_greater(0)   # it did come for the pad (the test would pass vacuously otherwise)
	assert_float(w.view().hp01(h)).is_greater(0.99)
