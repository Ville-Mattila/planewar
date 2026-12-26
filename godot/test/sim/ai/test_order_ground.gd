extends GdUnitTestSuite
## AI-59 round 1 (R0 B.41 A-199, 05 s3.2 / s5.7, brains/MODULE.md OE2, OE4): ground orders that cannot be carried out end, and
## no order clock runs while a player flies the unit. Real SimWorld, shipped driver (`OrderRig`).

const HZ: int = OrderRig.HZ
const K := OrderSpec.Kind
const F := ControlMachine.OrderFail


func _until_ended(r: OrderRig, id: int, seconds: int) -> int:
	return r.until(func() -> bool: return r.done.has(id) or r.failed.has(id), seconds * HZ)


# A walled-in point: the third strike (no path) ends the MOVE with UNREACHABLE, a lone one too; the next order leads.
func test_a_move_to_a_walled_in_point_is_unreachable() -> void:
	for def: StringName in [&"siege_crawler", &"harvester"]:
		for lone: bool in [true, false]:
			var what: String = "%s, lone %s" % [def, lone]
			var r: OrderRig = OrderRig.make()
			var id: int = r.unit(def, 0, 0.0)
			var goal: Vector3 = r.at(900.0)
			r.wall_in(goal)
			r.order(id, K.MOVE, 0, goal)
			if not lone:
				r.order(id, K.HOLD, 0, Vector3.ZERO, true)
			assert_int(_until_ended(r, id, 60)).override_failure_message(what).is_greater(0)
			assert_array(r.failed_of(id)).override_failure_message(what).is_equal([F.UNREACHABLE])
			assert_array(r.done_of(id)).override_failure_message(what).is_equal([])
			assert_int(r.head(id)).override_failure_message(what).is_equal(-1 if lone else K.HOLD)
			assert_int(r.d.state.path_ticket[EntityId.slot(id)]).override_failure_message(what).is_equal(-1)   # nothing keeps asking
			r.step(20 * HZ)
			assert_array(r.failed_of(id)).override_failure_message(what).is_equal([F.UNREACHABLE])


# There is a route but the unit does not get along it (held in place): the third strike is STUCK.
func test_a_move_that_makes_no_progress_is_stuck() -> void:
	for def: StringName in [&"siege_crawler", &"harvester"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0)
		var s: int = EntityId.slot(id)
		var held: Vector3 = r.w.view().pos(id)
		r.order(id, K.MOVE, 0, r.at(900.0))
		for _k: int in 90 * HZ:
			if r.failed.has(id):
				break
			r.step()
			r.w.store().pos[s] = held
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([F.STUCK])
		assert_int(r.head(id)).is_equal(-1)


# HARVEST_HERE on a field no route leads to: UNREACHABLE, and the Harvester is AUTO: it mines the field it can reach.
func test_harvest_here_on_an_unreachable_field_is_unreachable() -> void:
	var w: SimWorld = Ai16Kit.world(59)
	var _near: int = Ai16Kit.field(w, -700.0, 0.0)
	var _f: int = Ai16Kit.field(w, 900.0, 0.0, 6000, 2.0, 30.0)
	var _ref: int = Ai16Kit.put(w, &"refinery", 0, -400.0)
	var r: OrderRig = OrderRig.new()
	r.w = w
	r.d = Ai16Kit.driver(w)
	var h: int = Ai16Kit.put(w, &"harvester", 0, 0.0)
	r.wall_in(r.at(900.0))
	r.order(h, K.HARVEST_HERE, 0, r.at(900.0))
	assert_int(_until_ended(r, h, 60)).is_greater(0)
	assert_array(r.failed_of(h)).is_equal([F.UNREACHABLE])
	assert_int(r.head(h)).is_equal(-1)
	var mining: int = r.until(func() -> bool: return w.view().cargo(h) > 0.0, 240 * HZ)
	assert_int(mining).is_greater(0)
	assert_float(r.flat(h, r.at(-700.0))).is_less(200.0)


# GUARD of a structure that dies: INVALID_TARGET for every class that may guard.
func test_guard_of_a_dead_structure_fails_for_every_class() -> void:
	for def: StringName in [&"siege_crawler", &"dart", &"lancer", &"autocannon_turret"]:
		var r: OrderRig = OrderRig.make()
		var t: int = r.unit(&"refinery", 0, 300.0)
		var id: int = r.unit(def, 0, 0.0)
		r.order(id, K.GUARD, t)
		r.order(id, K.HOLD, 0, Vector3.ZERO, true)
		r.step(2 * HZ)
		assert_int(r.head(id)).override_failure_message(def).is_equal(K.GUARD)
		r.kill(t)
		r.step(2 * r.d.think_period())
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([F.INVALID_TARGET])
		assert_int(r.head(id)).override_failure_message(def).is_equal(K.HOLD)


# OE2: possessed for 40 s, the target in the team's sight until 1 s before the release: the 30 s start at the release.
func test_the_ghost_clock_starts_at_the_release() -> void:
	var ghost: int = roundi(OrderRig.rule("ghost_timeout_s") * HZ)
	for def: StringName in [&"siege_crawler", &"autocannon_turret", &"dart", &"lancer"]:
		var r: OrderRig = OrderRig.make()
		var t: int = r.unit(&"harvester", DartKit.FOE, 0.0, 6000.0)
		var eye: int = r.unit(&"sensor_mast", 0, 0.0, 5500.0)
		var id: int = r.unit(def, 0, 0.0)
		var at: Vector3 = r.w.view().pos(id)
		r.order(id, K.ATTACK, t)
		r.step(HZ)
		r.fly(id)
		r.step(39 * HZ)
		r.kill(eye)
		r.step(HZ)
		if r.is_ship(def):
			r.w.store().pos[EntityId.slot(id)] = at
		r.let_go()
		r.step(ghost - 5)
		assert_int(r.head(id)).override_failure_message(def).is_equal(K.ATTACK)
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([])
		r.step(5 + 3 * r.d.think_period() + 2 * HZ)   # a ship's SAFETY overlay first (it re-plans when that ends)
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([F.INVALID_TARGET])


# OE2: a point attack possessed at its first shot for 25 s: 20 s of fire by the autopilot are still to come.
func test_the_fire_on_a_point_is_counted_from_the_release() -> void:
	var gun: int = roundi(OrderRig.rule("attack_gun_duration_s") * HZ)
	for def: StringName in [&"siege_crawler", &"lancer"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0)
		var s: int = EntityId.slot(id)
		var full: int = r.w.view().ammo(id)
		r.order(id, K.ATTACK, 0, r.at(1075.0 if def == &"siege_crawler" else 2500.0))
		assert_int(r.until(func() -> bool: return r.w.view().ammo(id) < full, 120 * HZ)).is_greater(0)
		r.fly(id)
		r.step(25 * HZ)
		var kept: int = r.w.view().ammo(id)
		r.let_go()
		r.step(2 * HZ)
		assert_array(r.done_of(id)).override_failure_message(def).is_equal([])
		if def != &"siege_crawler":
			assert_int(r.d.state.burst_tick[s] * int(r.w.view().ammo(id) == kept)).override_failure_message(def).is_equal(0)
			continue
		var n: int = _until_ended(r, id, 60)
		assert_array(r.done_of(id)).is_equal([K.ATTACK])
		assert_int(n + 2 * HZ).is_greater_equal(gun)
		assert_int(kept - r.w.view().ammo(id)).is_greater_equal(4)   # 20 s of fire, not the two rounds of before


# The stuck window stands still while a player has the unit: taken over before it has moved 5 m and parked for 60 s, it is
# not on strike when released.
func test_a_parked_possessed_unit_is_not_stuck() -> void:
	for def: StringName in [&"siege_crawler", &"harvester"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0)
		r.order(id, K.MOVE, 0, r.at(700.0))
		r.step(10)
		assert_float(r.flat(id, r.at(0.0))).override_failure_message(def).is_less(5.0)
		r.fly(id)
		r.step(60 * HZ)
		r.let_go()
		r.step(2 * HZ)
		assert_int(r.d.state.ground.strikes[EntityId.slot(id)]).override_failure_message(def).is_equal(0)
