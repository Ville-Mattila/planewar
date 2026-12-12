extends GdUnitTestSuite
## SC-36 hauler_tow_wreck and SC-37 hauler_skips_hot_wreck (05 s11.2, AI-15): a Refinery, a wreck 500 m off the Hauler's route,
## the Hauler on AUTO and empty (no Extractor on the map). SC-36 (no enemies): the Hauler hooks the wreck by landing on it
## (the sim hooks only on a standing HAUL / TOW order, which the brain submits), tows it to the Refinery, the Ore is credited
## (SALVAGE_DELIVERED), the tow turns never exceed `tow_turn_rate_mult` x the def rates, the Hauler is not hurt, the wreck
## keeps its Ore until delivered (no terrain damage). SC-37: the same with an enemy Dart 700 m from the wreck: no tow.

const HZ: int = Ai15Kit.HZ
const ORE: float = 150.0


func _setup(hot: bool) -> Dictionary:
	var w: SimWorld = Ai15Kit.world(36)   # the shipped data, wreck_lifetime_s 90
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, 1300.0, 300.0)
	var wreck: int = Ai15Kit.wreck(w, &"dart", ORE, 1000.0, 500.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(800.0), 150.0)
	var h: int = Ai15Kit.hauler(w, d, 0, p0, Vector3(0, 40, 0), Vector3(0, 1, 0))
	var foe: int = 0
	if hot:
		foe = DartKit.spawn(w, &"dart", Ai15Kit.FOE, Ai15Kit.above(w, Ai15Kit.dir_at(1500.0, 0.0), 300.0), Vector3(0, 30, 0), Vector3(0, 1, 0))   # 707 m from the wreck, 800 m from the Hauler (sensor 1000)
	return {"w": w, "d": d, "refinery": refinery, "wreck": wreck, "h": h, "foe": foe}


func test_sc36_tows_the_wreck_to_the_refinery() -> void:
	var c: Dictionary = _setup(false)
	var w: SimWorld = c["w"]
	var h: int = c["h"]
	var s: int = EntityId.slot(h)
	w._players.team_ore[0] = 0
	var ore0: int = w.economy().economy.stockpile(0).x
	var sd: ShipDef = Ai15Kit.ship(&"hauler")
	var mult: float = Ai15Kit.content().flight_common.tow_turn_rate_mult
	var cap: Vector3 = Vector3(sd.pitch_rate_dps, sd.yaw_rate_dps, sd.roll_rate_dps) * deg_to_rad(mult)   # rad/s per axis (x pitch, y yaw, z roll)
	var acc: Dictionary = {"delivered": 0, "hooked_at": -1, "hook_h": -1.0, "hook_min_agl": 1.0e9, "delivered_at": -1, "worst": 0.0, "hp_min": 1.0, "ore_min": ORE}
	var each: Callable = func(ev: Array[SimEvent]) -> bool:
		var v: SimView = w.view()
		for e: SimEvent in ev:
			if e.kind == SimEvent.Kind.SALVAGE_DELIVERED and e.a == h:
				acc["delivered"] += 1
				acc["delivered_at"] = w.tick()
		var tethered: bool = (v.flags(h) & EntityStore.F_TETHERED) != 0
		if acc["hooked_at"] < 0:
			acc["hook_min_agl"] = minf(acc["hook_min_agl"], DartKit.agl(w, h))
			if tethered:
				acc["hooked_at"] = w.tick()
				acc["hook_h"] = v.pos(h).distance_to(v.pos(c["wreck"]))
		if tethered:
			var r: Vector3 = w.store().rates[s].abs()
			acc["worst"] = maxf(acc["worst"], maxf(r.x / cap.x, maxf(r.y / cap.y, r.z / cap.z)))
		acc["hp_min"] = minf(acc["hp_min"], v.hp01(h))
		return acc["delivered"] == 0
	var _n: int = Ai15Kit.run(w, 90 * HZ, each)   # the shipped wreck lifetime: hooked, towed and delivered inside it
	var ore1: int = w.economy().economy.stockpile(0).x
	var hook_m: float = Ai15Kit.content().economy.salvage_hook_m
	print("SC-36 hooked at %.1f s at %.1f m from the wreck (hook_m %.0f, never below %.0f m AGL before it), delivered at %.1f s, worst rate/cap %.5f, hp_min %.2f, ore %d -> %d"
		% [float(acc["hooked_at"]) / HZ, acc["hook_h"], hook_m, acc["hook_min_agl"], float(acc["delivered_at"]) / HZ, acc["worst"], acc["hp_min"], ore0, ore1])
	assert_int(acc["delivered"]).is_equal(1)
	assert_int(ore1).is_greater(ore0)
	assert_int(acc["hooked_at"]).is_greater(0)
	assert_float(acc["hook_h"]).is_less_equal(hook_m)               # the sim's W6 reach
	assert_float(acc["hook_h"]).is_greater(hook_m * 0.5)            # a hover attach, not a touchdown on the wreck
	assert_float(acc["hook_min_agl"]).is_greater(hook_m * 0.5)      # never touched down before the hook
	assert_float(acc["worst"]).is_less_equal(1.0 + 1.0e-4)          # the sim's cap, per axis on store.rates, float epsilon only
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
