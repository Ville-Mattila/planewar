extends GdUnitTestSuite
## AI-15 (review rounds 1 and 3): Haulers ferrying to shared structures never die, over long runs. Six Haulers on AUTO, six
## full Extractors 150 m apart, one Refinery, 600 s on two seeds; and the dense world (24 Haulers, six Extractors, two
## Refineries) for 300 s, alone and with a fresh wreck every 15 s (TOW traffic through the lanes: a hook holds no lock).
## 0 deaths of any killer (a Hauler, a structure, the ground), and the Refinery really is shared. Round 5: the dense world
## for 600 s with the wrecks beside the Refinery and Extractor spots and two relay pads inside `lane_clear_m` of a Refinery
## and an Extractor under CAPTURE orders: a hook and a pad landing in a locked structure's low layer wait for the lock.

const HZ: int = Ai15Kit.HZ


const BESIDE: PackedVector2Array = [Vector2(70, 30), Vector2(-60, -50), Vector2(10, 90), Vector2(2070, 40), Vector2(-2440, 60), Vector2(2400, -70), Vector2(-80, 60)]   ## wrecks (east, north) beside the Refineries at 0 / -2500 and the Extractors at 2000 / 2400


func _count(w: SimWorld, ids: PackedInt32Array, seconds: int, wreck_every_s: int = 0, beside: bool = false) -> Dictionary:
	var acc: Dictionary = {"deaths": 0, "ice": 0, "first": -1, "towed": 0}
	var each: Callable = func(ev: Array[SimEvent]) -> bool:
		if wreck_every_s > 0 and w.tick() % (wreck_every_s * HZ) == 0:
			var k: int = MathX.floori_div(w.tick(), wreck_every_s * HZ)
			var at: Vector2 = BESIDE[k % 7] if beside else Vector2(400.0 + 450.0 * float(k % 7), 120.0 * float(k % 3) - 120.0)
			var _w: int = Ai15Kit.wreck(w, &"dart", 150.0, at.x, at.y)
		for e: SimEvent in ev:
			acc["towed"] += 1 if e.kind == SimEvent.Kind.SALVAGE_DELIVERED else 0
			if e.kind == SimEvent.Kind.DEATH and ids.has(e.a):   # not the wrecks' expiry
				acc["deaths"] += 1
				if acc["first"] < 0:
					acc["first"] = w.tick()
		acc["ice"] += int(w._players.team_ice[0])
		w._players.team_ice[0] = 0   # the player spends the pool
		return true
	var _n: int = Ai15Kit.run(w, seconds * HZ, each)
	var alive: int = 0
	for id: int in ids:
		alive += 1 if w.view().alive(id) else 0
	acc["alive"] = alive
	return acc


func _six(seed_value: int, start_east: float) -> void:
	var w: SimWorld = Ai15Kit.world(seed_value)
	var d: AiDriver = Ai15Kit.driver(w)
	var _r: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for k: int in 6:
		var _e: int = Ai15Kit.extractor(w, 900.0, 8.0, 400.0, 0, 150.0 * float(k))
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(start_east, 150.0 * float(k) + 60.0), 120.0)
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	w._players.team_ice[0] = 0
	var acc: Dictionary = _count(w, ids, 600)
	print("AI-15 separation seed %d, 600 s: %d of %d alive, %d deaths (first at tick %d), %d Ice delivered" % [seed_value, acc["alive"], ids.size(), acc["deaths"], acc["first"], acc["ice"]])
	assert_int(acc["deaths"]).is_equal(0)
	assert_int(acc["alive"]).is_equal(ids.size())
	assert_int(acc["ice"]).is_greater(2000)


func test_six_haulers_one_refinery_600_s_seed_38() -> void:
	_six(38, 900.0)


func test_six_haulers_one_refinery_600_s_seed_39() -> void:
	_six(39, -1500.0)   # from the far side of the Refinery: other approach bearings


func test_twenty_four_haulers_300_s() -> void:
	var r: Array = Ai15Kit.crowd(24)
	var ids: PackedInt32Array = r[2]
	var acc: Dictionary = _count(r[0], ids, 300)
	print("AI-15 crowd 300 s: %d of %d alive, %d deaths (first at tick %d), %d Ice delivered" % [acc["alive"], ids.size(), acc["deaths"], acc["first"], acc["ice"]])
	assert_int(acc["deaths"]).is_equal(0)
	assert_int(acc["alive"]).is_equal(ids.size())
	assert_int(acc["ice"]).is_greater(1000)


func test_twenty_four_haulers_300_s_with_a_wreck_every_15_s() -> void:
	var r: Array = Ai15Kit.crowd(24)
	var ids: PackedInt32Array = r[2]
	var acc: Dictionary = _count(r[0], ids, 300, 15)
	print("AI-15 crowd 300 s with a wreck every 15 s: %d of %d alive, %d deaths (first at tick %d), %d Ice delivered, %d wrecks delivered" % [acc["alive"], ids.size(), acc["deaths"], acc["first"], acc["ice"], acc["towed"]])
	assert_int(acc["deaths"]).is_equal(0)
	assert_int(acc["alive"]).is_equal(ids.size())
	assert_int(acc["ice"]).is_greater(800)
	assert_int(acc["towed"]).is_greater(0)   # most towed wrecks expire waiting for the Refinery's one lock (throughput: AI-31)


func test_twenty_four_haulers_600_s_with_hooks_and_captures_beside_the_structures() -> void:
	var r: Array = Ai15Kit.crowd(24)
	var w: SimWorld = r[0]
	var ids: PackedInt32Array = r[2]
	Ai15Kit.haul(w, ids[0], OrderSpec.HaulMode.CAPTURE, Ai15Kit.put_neutral(w, &"relay_station", 180.0, 60.0))     # beside the Refinery at 0
	Ai15Kit.haul(w, ids[9], OrderSpec.HaulMode.CAPTURE, Ai15Kit.put_neutral(w, &"relay_station", 2000.0, 170.0))   # beside the first Extractor
	var acc: Dictionary = _count(w, ids, 600, 15, true)
	print("AI-15 crowd 600 s, wrecks and relay pads beside the structures: %d of %d alive, %d deaths (first at %.1f s), %d Ice delivered, %d wrecks delivered, relays held %d"
		% [acc["alive"], ids.size(), acc["deaths"], float(acc["first"]) / HZ, acc["ice"], acc["towed"], Ai15Kit.relays_of(w, 0)])
	assert_int(acc["deaths"]).is_equal(0)
	assert_int(acc["alive"]).is_equal(ids.size())
	assert_int(acc["ice"]).is_greater(1500)
	assert_int(Ai15Kit.relays_of(w, 0)).is_equal(2)   # both CAPTURE landings happened
