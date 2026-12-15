extends GdUnitTestSuite
## AI-15 (review round 5): a Hauler that a player possesses gives its low-layer lock up, so the others keep working its
## structure; released, its leg asks for the lock again. Two Haulers on AUTO, one full Extractor 2 km from a Refinery. The
## first to hold the Extractor's lock in its landing (S_GO) is possessed with no input for 150 s: it holds no lock while
## possessed, the other Hauler loads at the Extractor meanwhile, and after the release the first one works again (330 s).
## On 93426d2 the lock stays for all 4,500 ticks and the other Hauler never loads.

const HZ: int = Ai15Kit.HZ


func test_a_possessed_holder_gives_the_lock_up_and_takes_it_again_after_the_release() -> void:
	var w: SimWorld = Ai15Kit.world(52)
	var d: AiDriver = Ai15Kit.driver(w)
	var _r: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ext: int = Ai15Kit.extractor(w, 2000.0, 8.0, 400.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for k: int in 2:
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(600.0 + 500.0 * float(k), 0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0)))
	var st: AiState = d.state
	var acc: Dictionary = {"held": 0}
	var _n: int = Ai15Kit.run(w, 120 * HZ, func(_e: Array[SimEvent]) -> bool:
		for id: int in ids:
			var s: int = EntityId.slot(id)
			if acc["held"] == 0 and HaulerLane.holds(st, s) and st.sub[s] == HaulerJobs.S_GO and st.target[s] == ext:
				acc["held"] = id
		return acc["held"] == 0)
	var a: int = acc["held"]
	assert_int(a).is_not_equal(0)
	var b: int = ids[1] if a == ids[0] else ids[0]
	assert_int(w.apply_command(Command.possess(0, a)).code).is_equal(CommandResult.Code.ACCEPTED)
	var got: Dictionary = {"locked": 0, "b_loads": 0, "b_full": false}
	_n = Ai15Kit.run(w, 150 * HZ, func(_e: Array[SimEvent]) -> bool:
		if w.view().possessor(a) == 0 and HaulerLane.holds(st, EntityId.slot(a)):
			got["locked"] += 1
		var full: bool = w.view().cargo(b) > 0.5
		if full and not got["b_full"]:
			got["b_loads"] += 1
		got["b_full"] = full
		w._players.team_ice[0] = 0
		return true)
	assert_int(w.view().possessor(a)).is_equal(0)
	assert_int(w.apply_command(Command.release(0)).code).is_equal(CommandResult.Code.ACCEPTED)
	var after: Dictionary = {"a_locks": 0}
	_n = Ai15Kit.run(w, 330 * HZ, func(_e: Array[SimEvent]) -> bool:   # with no input it drifted about 8 km off: the way back, then its drop
		after["a_locks"] += 1 if HaulerLane.holds(st, EntityId.slot(a)) else 0
		w._players.team_ice[0] = 0   # the player spends the pool (a full pool would keep the other Hauler down on its lock)
		return true)
	print("AI-15 possessed holder: lock-held ticks while possessed %d, the other Hauler's loads meanwhile %d, lock-held ticks after the release %d, alive %s / %s"
		% [got["locked"], got["b_loads"], after["a_locks"], w.view().alive(a), w.view().alive(b)])
	assert_int(got["locked"]).is_less_equal(2)          # the act of the tick after the POSSESSED edge drops it
	assert_int(got["b_loads"]).is_greater_equal(1)      # the Extractor is not starved
	assert_int(after["a_locks"]).is_greater(HZ)         # released: it takes a lock again
	assert_bool(w.view().alive(b)).is_true()
