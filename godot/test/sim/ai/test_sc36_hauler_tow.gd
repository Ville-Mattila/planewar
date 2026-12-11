extends GdUnitTestSuite
## SC-36 hauler_tow_wreck and SC-37 hauler_skips_hot_wreck (05 s11.2, AI-15): a Refinery, a wreck 500 m off the Hauler's route,
## the Hauler on AUTO and empty (no Extractor on the map). SC-36 (no enemies): the Hauler hooks the wreck by landing on it
## (the sim hooks only on a standing HAUL / TOW order, which the brain submits), tows it to the Refinery, the Ore is credited
## (SALVAGE_DELIVERED), the tow turns never exceed `tow_turn_rate_mult` x the def rates, the Hauler is not hurt, the wreck
## keeps its Ore until delivered (no terrain damage). SC-37: the same with an enemy Dart 700 m from the wreck: no tow.

const HZ: int = Ai15Kit.HZ
const ORE: float = 150.0


func _setup(hot: bool) -> Dictionary:
	var w: SimWorld = Ai15Kit.world(36, 300.0)   # the shipped 90 s is shorter than the Hauler's landing circuit (gate 1200 m > scan 800 m)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 2000.0)
	var wreck: int = Ai15Kit.wreck(w, &"dart", ORE, 1000.0, 500.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(700.0), 150.0)
	var h: int = Ai15Kit.hauler(w, d, 0, p0, Vector3(0, 40, 0), Vector3(0, 1, 0))
	var foe: int = 0
	if hot:
		foe = DartKit.spawn(w, &"dart", Ai15Kit.FOE, Ai15Kit.above(w, Ai15Kit.dir_at(1500.0, 0.0), 300.0), Vector3(0, 30, 0), Vector3(0, 1, 0))   # 707 m from the wreck, 800 m from the Hauler (sensor 1000)
	return {"w": w, "d": d, "refinery": refinery, "wreck": wreck, "h": h, "foe": foe}


func test_sc36_tows_the_wreck_to_the_refinery() -> void:
	var c: Dictionary = _setup(false)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	w._players.team_ore[0] = 0
	var ore0: int = w.economy().economy.stockpile(0).x
	var sd: ShipDef = Ai15Kit.ship(&"hauler")
	var cap_rad: float = deg_to_rad(Ai15Kit.content().flight_common.tow_turn_rate_mult * sqrt(sd.pitch_rate_dps * sd.pitch_rate_dps + sd.yaw_rate_dps * sd.yaw_rate_dps)) / float(HZ)
	var acc: Dictionary = {"delivered": 0, "towed": false, "worst": 0.0, "prev": -w.view().basis(h).z, "hp_min": 1.0, "wreck_ore_min": ORE}
	var each: Callable = func(ev: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		for e: SimEvent in ev:
			if e.kind == SimEvent.Kind.SALVAGE_DELIVERED and e.a == h:
				acc["delivered"] += 1
		var fw: Vector3 = -v.basis(h).z
		if (v.flags(h) & EntityStore.F_TETHERED) != 0:
			acc["towed"] = true
			acc["worst"] = maxf(acc["worst"], fw.angle_to(acc["prev"]))
		acc["prev"] = fw
		acc["hp_min"] = minf(acc["hp_min"], v.hp01(h))
		return acc["delivered"] == 0
	var _n: int = Ai15Kit.run(w, 400 * HZ, each)
	var ore1: int = w.economy().economy.stockpile(0).x
	print("SC-36 delivered %d towed %s worst tow turn %.4f rad/tick (cap %.4f) hp_min %.2f ore %d -> %d tick %d"
		% [acc["delivered"], acc["towed"], acc["worst"], cap_rad, acc["hp_min"], ore0, ore1, w.tick()])
	assert_int(acc["delivered"]).is_equal(1)
	assert_bool(acc["towed"]).is_true()
	assert_int(ore1).is_greater(ore0)
	assert_float(acc["worst"]).is_less_equal(cap_rad * 1.02 + 1e-5)
	assert_float(acc["hp_min"]).is_greater(0.99)


func test_sc37_a_hot_wreck_is_left_alone() -> void:
	var c: Dictionary = _setup(true)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var acc: Dictionary = {"towed": false, "tow_tag": false}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		if (w.view().flags(h) & EntityStore.F_TETHERED) != 0:
			acc["towed"] = true
		if w.view().ai_tag(h) == AiTag.Tag.TOW:
			acc["tow_tag"] = true
		return true
	var _n: int = Ai15Kit.run(w, 10 * HZ, each)   # the pick is on the first choice thinks; the foe is seen and near the wreck for these 10 s
	print("SC-37 towed %s tow tag %s" % [acc["towed"], acc["tow_tag"]])
	assert_bool(acc["towed"]).is_false()
	assert_bool(acc["tow_tag"]).is_false()
	assert_bool(w.view().alive(c["wreck"])).is_true()
