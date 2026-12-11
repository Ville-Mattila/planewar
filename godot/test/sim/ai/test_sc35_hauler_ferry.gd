extends GdUnitTestSuite
## SC-35 hauler_ferry_loop (05 s11.2, AI-15): an Ice Extractor outside the Refinery's pipe radius (3 km away; the pipe
## radius is 500 m), a Hauler on AUTO that starts mid-loop (loaded, 700 m from the Refinery), an empty Ice pool. Pass: at
## least two deliveries in six minutes (a full loop is about 230 s on the shipped Hauler: 86 s loaded and 67 s empty over
## 3 km plus two landings), the ship touching down within 10 m (ground distance) of the stage point it chose, no hull loss.

const HZ: int = Ai15Kit.HZ


func test_sc35_two_ferries_in_six_minutes() -> void:
	var w: SimWorld = Ai15Kit.world(35)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ext: int = Ai15Kit.extractor(w, 3000.0, 8.0, 400.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(600.0, 400.0), 150.0)
	var h: int = Ai15Kit.hauler(w, d, 0, p0, Vector3(0, 40, 0), Vector3(0, 1, 0))
	var s: int = EntityId.slot(h)
	w.store().cargo[s] = 400.0   # mid-loop: loaded, Refinery side (a full loop is about 230 s on the shipped Hauler)
	w.store().cargo_kind[s] = 2
	var st: AiState = d.state
	IceTestKit.set_pool(w, 0)
	var acc: Dictionary = {"loads": 0, "unloads": 0, "off": 0.0, "last": 0.0, "full": false, "down": false, "t": [], "tags": {}}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		(acc["tags"] as Dictionary)[v.ai_tag(h)] = true
		var c: float = v.cargo(h)
		if c >= 399.0 and not acc["full"]:
			acc["full"] = true
			acc["loads"] += 1
		if acc["full"] and c <= 0.5:
			acc["full"] = false
			acc["unloads"] += 1
			(acc["t"] as Array).append(w.tick() / HZ)
			w._players.team_ice[0] = 0   # the player spends the pool (the Refinery alone caps it at 500)
		if st.sub[s] == HaulerJobs.S_DOWN and not acc["down"]:   # touched down on the stage point: how far from it?
			acc["down"] = true
			var rel: Vector3 = v.pos(h) - st.goal[s]
			var n: Vector3 = st.goal[s].normalized()
			acc["off"] = maxf(acc["off"], (rel - n * rel.dot(n)).length())
		elif st.sub[s] != HaulerJobs.S_DOWN:
			acc["down"] = false
		acc["last"] = c
		return true
	var _n: int = Ai15Kit.run(w, 360 * HZ, each)
	print("SC-35 tags %s loads %d unloads %d at %s s, worst offset while the Ice moved %.1f m, hp %.2f, Ice pool %d"
		% [(acc["tags"] as Dictionary).keys(), acc["loads"], acc["unloads"], acc["t"], acc["off"], w.view().hp01(h),
		w.economy().economy.stockpile(0).y])
	assert_int(acc["unloads"]).is_greater_equal(2)
	assert_int(acc["loads"]).is_greater_equal(2)
	assert_float(acc["off"]).is_less_equal(10.0)
	assert_float(w.view().hp01(h)).is_greater(0.99)
	assert_bool(w.view().alive(ext) and w.view().alive(refinery)).is_true()
