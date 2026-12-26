extends GdUnitTestSuite
## AI-59 (R0 B.44 A-219): an ATTACK on a structure its team does not see. A unit that can travel is never lost for it: a ship
## flies its run on the known place, a Siege Crawler shells it from its ring, until the target is dead or the rounds are gone. A
## tower, and every class on a target that can move, keeps the 30 s rule. Real SimWorld, shipped driver (`OrderRig`), level ground on
## the datum or 300 m below it (the start slots of the maps lie there: the horizon hides the target from a low ship too).

const HZ: int = OrderRig.HZ
const MARE: float = -300.0
const K := OrderSpec.Kind
const F := ControlMachine.OrderFail


func _until_ended(r: OrderRig, id: int, seconds: int) -> int:
	return r.until(func() -> bool: return r.done.has(id) or r.failed.has(id), seconds * HZ)


func _sees(r: OrderRig, t: int) -> bool:
	return r.w.view().visible_to(0, t)


func _from(r: OrderRig, id: int, t: int) -> float:
	return r.w.view().pos(id).distance_to(r.w.view().pos(t))


# The reviewer's case: a Refinery at 1,500 m, the spotter killed after 1 s: every shell is fired from the ring, then NO_AMMO.
func test_a_crawler_that_loses_its_spotter_fires_all_its_shells() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 1500.0)
	var eye: int = r.unit(&"sensor_mast", 0, 1100.0, 400.0)
	var id: int = r.unit(&"siege_crawler", 0, 0.0)
	var full: int = r.w.view().ammo(id)
	r.order(id, K.ATTACK, t)
	r.step(HZ)
	r.kill(eye)
	assert_int(r.until(func() -> bool: return r.w.view().ammo(id) < full, 120 * HZ)).is_greater(0)
	assert_bool(_sees(r, t)).is_false()
	assert_float(_from(r, id, t)).is_between(1000.0, 1150.0)
	assert_int(_until_ended(r, id, 180)).is_greater(0)
	assert_float(_from(r, id, t)).is_between(1000.0, 1150.0)
	assert_int(r.w.view().ammo(id)).is_equal(0)
	assert_array(r.failed_of(id)).is_equal([F.NO_AMMO])
	assert_float(r.w.view().hp01(t)).is_less(1.0)


# A structure the team never saw, ordered from well outside the ring: the Crawler drives there for longer than the 30 s of the
# ghost rule and fires.
func test_a_crawler_drives_to_a_structure_it_never_saw_and_fires() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 2600.0)
	var id: int = r.unit(&"siege_crawler", 0, 0.0)
	var full: int = r.w.view().ammo(id)
	r.order(id, K.ATTACK, t)
	var n: int = r.until(func() -> bool: return r.w.view().ammo(id) < full - 2 or r.failed.has(id), 300 * HZ)
	print("AI-59 the Crawler fires at a structure never seen after %.0f s" % [float(n) / HZ])
	assert_int(n).is_greater(roundi(OrderRig.rule("ghost_timeout_s") * HZ))
	assert_array(r.failed_of(id)).is_equal([])
	assert_float(_from(r, id, t)).is_between(1000.0, 1150.0)


# The same with no way to the ring: UNREACHABLE, and the next order leads.
func test_a_crawler_without_a_way_to_its_ring_ends_the_order() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 2600.0)
	var id: int = r.unit(&"siege_crawler", 0, 0.0)
	r.wall_in(r.w.view().pos(id))
	r.order(id, K.ATTACK, t)
	r.order(id, K.HOLD, 0, Vector3.ZERO, true)
	assert_int(_until_ended(r, id, 120)).is_greater(0)
	assert_array(r.failed_of(id)).is_equal([F.UNREACHABLE])
	assert_int(r.head(id)).is_equal(K.HOLD)


# Each ship class onto a Refinery 4,000 m away its team never saw: it flies there, hits it, and the order behind starts.
func test_every_ship_class_attacks_a_structure_it_never_saw() -> void:
	for height: float in [0.0, MARE]:
		for def: StringName in [&"dart", &"lancer", &"bomber"]:
			var what: String = "%s at %.0f m" % [def, height]
			var r: OrderRig = OrderRig.make(59, height)
			var t: int = r.unit(&"refinery", DartKit.FOE, 4000.0)
			var id: int = r.unit(def, 0, 0.0, 0.0, 300.0)
			var _pad: int = r.unit(&"pad", 0, -500.0)
			r.w._players.team_ice[0] = 100000
			r.w._players.team_ore[0] = 100000
			r.order(id, K.ATTACK, t)
			r.order(id, K.HOLD, 0, r.at(0.0, 0.0, 400.0), true)
			var hit: int = r.until(func() -> bool: return r.attacked(t), 180 * HZ)
			assert_int(hit).override_failure_message(what + ": never hit").is_greater(0)
			var over: int = r.until(func() -> bool: return r.head(id) == K.HOLD, 900 * HZ)
			print("AI-59 %s: hits after %.0f s, HOLD leads %.0f s later, done %s failed %s" % [what, float(hit) / HZ, float(over) / HZ, r.done_of(id), r.failed_of(id)])
			assert_int(over).override_failure_message(what + ": the next order never leads").is_greater(-1)
			assert_array(r.failed_of(id)).override_failure_message(what).not_contains([F.INVALID_TARGET])


# A forced refuel on the way, the target never seen: the ship comes back and attacks, and the order behind starts.
func test_a_ship_back_from_a_refuel_attacks_the_unseen_structure() -> void:
	for def: StringName in [&"dart", &"lancer", &"bomber"]:
		var r: OrderRig = OrderRig.make()
		r.w._players.team_ice[0] = 100000
		r.w._players.team_ore[0] = 100000
		var t: int = r.unit(&"refinery", DartKit.FOE, 5000.0)
		var _pad: int = r.unit(&"pad", 0, 0.0)
		var id: int = r.unit(def, 0, 200.0, 0.0, 300.0)
		r.order(id, K.ATTACK, t)
		r.order(id, K.HOLD, 0, r.at(0.0, 0.0, 400.0), true)
		r.step(5 * HZ)
		r.w.store().fuel[EntityId.slot(id)] = Ai14Kit.ship(def).fuel_s * 0.2
		assert_int(r.until(func() -> bool: return r.head(id) == K.RETURN, 60 * HZ)).override_failure_message(def).is_greater(-1)
		assert_bool(r.attacked(t)).is_false()
		assert_int(r.until(func() -> bool: return r.attacked(t), 420 * HZ)).override_failure_message(def).is_greater(0)
		assert_int(r.until(func() -> bool: return r.head(id) == K.HOLD, 900 * HZ)).override_failure_message(def).is_greater(-1)
		assert_array(r.failed_of(id)).override_failure_message(def).not_contains([F.INVALID_TARGET])


# A tower cannot go there: 30 s unseen and the order fails, a structure like any target.
func test_a_tower_loses_an_unseen_structure_after_the_ghost_timeout() -> void:
	var ghost: int = roundi(OrderRig.rule("ghost_timeout_s") * HZ)
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 1500.0)
	var id: int = r.unit(&"autocannon_turret", 0, 0.0)
	r.order(id, K.ATTACK, t)
	r.step(ghost - 5)
	assert_int(r.head(id)).is_equal(K.ATTACK)
	r.step(5 + 2 * r.d.think_period())
	assert_array(r.failed_of(id)).is_equal([F.INVALID_TARGET])


# A target that can move is lost after 30 s for every class, also when it stands still.
func test_a_unit_that_can_move_is_still_lost_after_the_ghost_timeout() -> void:
	var ghost: int = roundi(OrderRig.rule("ghost_timeout_s") * HZ)
	for def: StringName in [&"siege_crawler", &"dart", &"lancer", &"bomber", &"autocannon_turret"]:
		var r: OrderRig = OrderRig.make()
		var t: int = r.unit(&"harvester", DartKit.FOE, 0.0, 9000.0)
		var eye: int = r.unit(&"sensor_mast", 0, 0.0, 8500.0)
		var id: int = r.unit(def, 0, 0.0, 0.0, 600.0)
		r.order(id, K.ATTACK, t)
		r.step(HZ)
		r.kill(eye)
		var n: int = 0
		var lost: int = 0
		while not r.failed.has(id) and n < 60 * HZ:
			r.step()
			n += 1
			lost = 0 if _sees(r, t) else lost + 1
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([F.INVALID_TARGET])
		assert_int(lost).override_failure_message("%s: unseen for %d ticks of %d" % [def, lost, n]).is_between(ghost - 10, ghost + 10)


# A structure that dies unseen ends the order at once, on the way too (R0 A-219 (4), as today).
func test_a_structure_that_dies_unseen_ends_the_order_at_once() -> void:
	for def: StringName in [&"siege_crawler", &"dart", &"lancer", &"bomber"]:
		var r: OrderRig = OrderRig.make()
		var t: int = r.unit(&"refinery", DartKit.FOE, 6000.0)
		var id: int = r.unit(def, 0, 0.0)
		r.order(id, K.ATTACK, t)
		r.step(5 * HZ)
		assert_bool(_sees(r, t)).is_false()
		r.kill(t)
		r.step(2 * r.d.think_period())
		assert_array(r.done_of(id)).override_failure_message(def).is_equal([K.ATTACK])
