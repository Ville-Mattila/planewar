extends GdUnitTestSuite
## AI-15 (review round 1): Haulers ferrying to one Refinery do not collide. Six Haulers on AUTO, six full Extractors 150 m
## apart, one Refinery; for 120 s no Hauler dies (the legs fly on the shaped pipeline, Separation on, up to the L4 hand-over;
## the ground spots are claimed one per Hauler) and the Refinery really is shared (Ice delivered).

const HZ: int = Ai15Kit.HZ


func test_six_haulers_ferry_to_one_refinery_without_a_collision_death() -> void:
	var w: SimWorld = Ai15Kit.world(38)
	var d: AiDriver = Ai15Kit.driver(w)
	var _r: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for k: int in 6:
		var _e: int = Ai15Kit.extractor(w, 900.0, 8.0, 400.0, 0, 150.0 * float(k))
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(900.0, 150.0 * float(k) + 60.0), 120.0)
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	w._players.team_ice[0] = 0
	var acc: Dictionary = {"deaths": 0, "ice": 0}
	var each: Callable = func(ev: Array[SimEvent]) -> bool:
		for e: SimEvent in ev:
			if e.kind == SimEvent.Kind.DEATH and ids.has(e.a):   # not the wrecks' expiry
				acc["deaths"] += 1
		acc["ice"] += int(w._players.team_ice[0])
		w._players.team_ice[0] = 0   # the player spends the pool
		return true
	var _n: int = Ai15Kit.run(w, 120 * HZ, each)
	var alive: int = 0
	for id: int in ids:
		alive += 1 if w.view().alive(id) else 0
	print("AI-15 separation: %d of %d alive, %d death events, %d Ice delivered" % [alive, ids.size(), acc["deaths"], acc["ice"]])
	assert_int(alive).is_equal(ids.size())
	assert_int(acc["deaths"]).is_equal(0)
	assert_int(acc["ice"]).is_greater(400)
