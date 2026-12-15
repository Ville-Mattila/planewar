extends GdUnitTestSuite
## SC-54 hauler_skips_expiring_wreck (05 s11.2, R0 A-186.2; AI-15): as SC-36 on the shipped `wreck_lifetime_s` (W4: 90 s, towed
## or not) with the only Refinery 2.5 km from a fresh wreck, then 1 km. 2.5 km at the loaded cruise 35 m/s is 71 s; with the
## approach (12 s) and `tow_life_margin_s` (10 s) the wreck cannot be delivered in time, so the Hauler never goes for it and
## submits no order; with the Refinery 1 km away (29 s) it tows and delivers. An ordered HAUL / TOW on the expiring wreck fails
## with INVALID_TARGET before the hook; a hooked wreck is towed to the end.

const HZ: int = Ai15Kit.HZ


func _setup(refinery_east: float) -> Dictionary:
	var w: SimWorld = Ai15Kit.world(54)
	var d: AiDriver = Ai15Kit.driver(w)
	var refinery: int = Ai15Kit.put(w, &"refinery", 0, refinery_east, 500.0)
	var wreck: int = Ai15Kit.wreck(w, &"dart", 150.0, 1000.0, 500.0)
	var p0: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(800.0), 150.0)
	var h: int = Ai15Kit.hauler(w, d, 0, p0, Vector3(0, 40, 0), Vector3(0, 1, 0))
	return {"w": w, "d": d, "refinery": refinery, "wreck": wreck, "h": h}


func test_the_remaining_life_is_read_through_the_view() -> void:
	var c: Dictionary = _setup(3500.0)
	var w: SimWorld = c["w"]
	var life: float = Ai15Kit.content().economy.wreck_lifetime_s
	assert_float(w.view().wreck_life_s(c["wreck"])).is_equal_approx(life, 1.0 / float(HZ))
	var _n: int = Ai15Kit.run(w, 20 * HZ)
	assert_float(w.view().wreck_life_s(c["wreck"])).is_equal_approx(life - 20.0, 1.0 / float(HZ))


func test_sc54_the_far_refinery_wreck_is_skipped_and_the_near_one_is_towed() -> void:
	var far: Dictionary = _setup(3500.0)   # 2.5 km from the wreck
	var wf: SimWorld = far["w"]
	var acc: Dictionary = {"hooked": false, "tow_tag": false}
	var each: Callable = func(_ev: Array[SimEvent]) -> bool:
		if (wf.view().flags(far["h"]) & EntityStore.F_TETHERED) != 0:
			acc["hooked"] = true
		if wf.view().ai_tag(far["h"]) == AiTag.Tag.TOW:
			acc["tow_tag"] = true
		return true
	var _n: int = Ai15Kit.run(wf, 40 * HZ, each)
	var b: HaulerBrain = Ai15Kit.brain_of(far["d"])
	print("SC-54 far: hooked %s, tow tag %s, TOW orders %d" % [acc["hooked"], acc["tow_tag"], b.jobs.stats_orders])
	assert_bool(acc["hooked"]).is_false()
	assert_bool(acc["tow_tag"]).is_false()
	assert_int(b.jobs.stats_orders).is_equal(0)
	var near: Dictionary = _setup(2000.0)   # 1 km from the wreck
	var wn: SimWorld = near["w"]
	var got: Dictionary = {"delivered": false, "at": -1}
	var each2: Callable = func(ev: Array[SimEvent]) -> bool:
		for e: SimEvent in ev:
			if e.kind == SimEvent.Kind.SALVAGE_DELIVERED and e.a == near["h"]:
				got["delivered"] = true
				got["at"] = wn.tick()
		return not got["delivered"]
	var _m: int = Ai15Kit.run(wn, 90 * HZ, each2)
	print("SC-54 near: delivered %s at %.1f s" % [got["delivered"], float(got["at"]) / HZ])
	assert_bool(got["delivered"]).is_true()


func test_an_ordered_tow_of_an_expiring_wreck_fails_with_invalid_target() -> void:
	var c: Dictionary = _setup(3500.0)
	var w: SimWorld = c["w"]
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HAUL, c["wreck"])
	spec.haul_mode = OrderSpec.HaulMode.TOW
	assert_int(w.apply_command(Command.order(0, PackedInt32Array([c["h"]]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)
	var acc: Dictionary = {"failed": false, "reason": -1, "hooked": false}
	var each: Callable = func(ev: Array[SimEvent]) -> bool:
		for e: SimEvent in ev:
			if e.kind == SimEvent.Kind.ORDER_FAILED:
				acc["failed"] = true
				acc["reason"] = e.extra[0]
		if (w.view().flags(c["h"]) & EntityStore.F_TETHERED) != 0:
			acc["hooked"] = true
		return not acc["failed"]
	var _n: int = Ai15Kit.run(w, 20 * HZ, each)
	assert_bool(acc["failed"]).is_true()
	assert_int(acc["reason"]).is_equal(ControlMachine.OrderFail.INVALID_TARGET)
	assert_bool(acc["hooked"]).is_false()
