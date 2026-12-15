extends GdUnitTestSuite
## SC-35 hauler_ferry_loop (05 s11.2, AI-15): an Ice Extractor outside the Refinery's pipe radius (3 km away; the pipe radius is
## 500 m), a Hauler on AUTO that starts EMPTY in either pose of R0 A-186.1 (buffer 400): landed on its pad point (on the ground
## 55 m from the Extractor: it loads in place), or airborne within 150 m of it (70 m east / 70 m north, 40 m AGL, 12 m/s: it
## hands over to the landing law where it is, no go-around against the structure it starts beside). An empty Ice pool. A ferry =
## one Extractor -> Refinery delivery. Pass: at least two deliveries in six minutes, each preceded by a real touchdown at the
## Extractor (tag LOAD, `sub` S_DOWN) and followed by one at the Refinery (FERRY_DROP), touchdowns within 10 m (ground
## distance) of the stage point it chose, no hull loss. The legs fly on the shaped pipeline and hand over to L4 at 125 m. The Extractor refills at 0.8 Ice/s (02 s5.2), so
## the second load is what the buffer refilled: a delivery is the hold going from > 0 to 0 (the unload, R0 A-186.1); the touchdown is asserted separately.

const HZ: int = Ai15Kit.HZ
const WINDOW_S: int = 360


func test_sc35_two_ferries_in_six_minutes_from_the_landed_pose() -> void:
	_ferry("landed", 3055.0, 0.0, Ai15Kit.ship(&"hauler").bounding_radius, Vector3.ZERO, 1)   # on the ground 55 m from the Extractor: inside its load reach


func test_sc35_two_ferries_in_six_minutes_from_the_airborne_pose() -> void:
	_ferry("airborne", 3070.0, 70.0, 40.0, Vector3(0, 12, 0), 2)


func _ferry(pose: String, east: float, north: float, agl: float, v0: Vector3, load_downs: int) -> void:
	var w: SimWorld = Ai15Kit.world(35)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ext: int = Ai15Kit.extractor(w, 3000.0, 0.8, 400.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(east, north), agl)
	var h: int = Ai15Kit.hauler(w, d, 0, p0, v0, Vector3(0, 1, 0))
	var s: int = EntityId.slot(h)
	var st: AiState = d.state
	IceTestKit.set_pool(w, 0)
	var acc: Dictionary = {"deliveries": 0, "load_downs": 0, "drop_downs": 0, "off": 0.0, "full": false, "down": false, "t": [], "td": [], "around": 0, "first_load": -1.0, "hold": 0.0, "loads": []}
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
		if st.sub[s] == HaulerJobs.S_AROUND and v.cargo(h) <= 0.5 and acc["deliveries"] == 0:
			acc["around"] += 1   # a go-around against the Extractor it starts beside
		if c > 0.5:
			if acc["first_load"] < 0.0:
				acc["first_load"] = float(w.tick()) / float(HZ)
			acc["full"] = true
		acc["hold"] = maxf(acc["hold"], c)
		if acc["full"] and c <= 0.5:   # the unload: I5 empties the hold in the hover or on the ground (A-186.1)
			acc["full"] = false
			(acc["loads"] as Array).append(acc["hold"])
			acc["hold"] = 0.0
			acc["deliveries"] += 1
			(acc["t"] as Array).append(float(w.tick()) / float(HZ))
			w._players.team_ice[0] = 0   # the player spends the pool (the Refinery alone caps it at 500)
		return true
	var _n: int = Ai15Kit.run(w, WINDOW_S * HZ, each)
	print("SC-35 %s pose: deliveries (unloads) %d at %s s of %s Ice, first Ice aboard at %.1f s, drop touchdowns at %s s, load touchdowns %d, drop touchdowns %d, worst offset %.1f m, hp %.2f, go-around ticks at the start %d"
		% [pose, acc["deliveries"], acc["t"], acc["loads"], acc["first_load"], acc["td"], acc["load_downs"], acc["drop_downs"], acc["off"], w.view().hp01(h), acc["around"]])
	assert_int(acc["deliveries"]).is_greater_equal(2)
	assert_int(acc["load_downs"]).is_greater_equal(load_downs)   # every load follows a touchdown at the Extractor, but the landed pose's first (the stay in place)
	assert_int(acc["around"]).is_equal(0)
	assert_float((acc["loads"] as Array)[0]).is_greater_equal(float(Ai15Kit.ship(&"hauler").cargo_ice) - 0.5)   # the first load is the full hold: it stayed for it
	assert_int(acc["drop_downs"]).is_greater_equal(2)
	assert_float(acc["off"]).is_less_equal(10.0)
	assert_float(w.view().hp01(h)).is_greater(0.99)
	assert_bool(w.view().alive(ext) and w.view().alive(refinery)).is_true()
