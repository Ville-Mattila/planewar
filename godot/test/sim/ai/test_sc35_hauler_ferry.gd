extends GdUnitTestSuite
## SC-35 hauler_ferry_loop (05 s11.2, AI-15): an Ice Extractor outside the Refinery's pipe radius (3 km away; the pipe radius is
## 500 m), a Hauler on AUTO that starts EMPTY on the ground 55 m from the Extractor (buffer 400; R0 A-186.1 "landed on its pad point": it loads in place), an empty Ice pool. A ferry =
## one Extractor -> Refinery delivery. Pass: at least two deliveries in six minutes, each preceded by a real touchdown at the
## Extractor (tag LOAD, `sub` S_DOWN) and followed by one at the Refinery (FERRY_DROP), touchdowns within 10 m (ground
## distance) of the stage point it chose, no hull loss. The legs fly on the shaped pipeline and hand over to L4 at 125 m. The Extractor refills at 0.8 Ice/s (02 s5.2), so
## the second load is what the buffer refilled: a delivery is the hold going from > 0 to 0 (the unload, R0 A-186.1); the touchdown is asserted separately.

const HZ: int = Ai15Kit.HZ
const WINDOW_S: int = 360


func test_sc35_two_ferries_in_six_minutes() -> void:
	var w: SimWorld = Ai15Kit.world(35)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ext: int = Ai15Kit.extractor(w, 3000.0, 0.8, 400.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3055.0, 0.0), 9.0)   # on the ground 55 m from the Extractor: inside its load reach
	var h: int = Ai15Kit.hauler(w, d, 0, p0, Vector3.ZERO, Vector3(0, 1, 0))
	var s: int = EntityId.slot(h)
	var st: AiState = d.state
	IceTestKit.set_pool(w, 0)
	var acc: Dictionary = {"deliveries": 0, "load_downs": 0, "drop_downs": 0, "off": 0.0, "full": false, "down": false, "t": [], "td": []}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		var c: float = v.cargo(h)
		if st.sub[s] == HaulerJobs.S_DOWN and not acc["down"]:   # touched down on the stage point: how far from it?
			acc["down"] = true
			if v.ai_tag(h) == AiTag.Tag.LOAD:
				acc["load_downs"] += 1
			else:
				acc["drop_downs"] += 1
				(acc["td"] as Array).append(float(w.tick()) / float(HZ))
			var rel: Vector3 = v.pos(h) - st.goal[s]
			var n: Vector3 = st.goal[s].normalized()
			acc["off"] = maxf(acc["off"], (rel - n * rel.dot(n)).length())
		elif st.sub[s] != HaulerJobs.S_DOWN:
			acc["down"] = false
		if c > 0.5:
			acc["full"] = true
		if acc["full"] and c <= 0.5:   # the unload: I5 empties the hold in the hover or on the ground (A-186.1)
			acc["full"] = false
			acc["deliveries"] += 1
			(acc["t"] as Array).append(float(w.tick()) / float(HZ))
			w._players.team_ice[0] = 0   # the player spends the pool (the Refinery alone caps it at 500)
		return true
	var _n: int = Ai15Kit.run(w, WINDOW_S * HZ, each)
	print("SC-35 deliveries (unloads) %d at %s s, drop touchdowns at %s s, load touchdowns %d, drop touchdowns %d, worst offset %.1f m, hp %.2f"
		% [acc["deliveries"], acc["t"], acc["td"], acc["load_downs"], acc["drop_downs"], acc["off"], w.view().hp01(h)])
	assert_int(acc["deliveries"]).is_greater_equal(2)
	assert_int(acc["load_downs"]).is_greater_equal(1)   # the first load is in place; the second follows a touchdown at the Extractor
	assert_int(acc["drop_downs"]).is_greater_equal(2)
	assert_float(acc["off"]).is_less_equal(10.0)
	assert_float(w.view().hp01(h)).is_greater(0.99)
	assert_bool(w.view().alive(ext) and w.view().alive(refinery)).is_true()
