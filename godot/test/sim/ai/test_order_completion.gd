extends GdUnitTestSuite
## AI-59 (R0 B.41 A-199, 05 s3.2): the brains end their orders. Every case runs a ship and a ground unit on a real SimWorld
## with the shipped driver (`OrderRig`): a MOVE completes only with an order behind it, an ATTACK when the fight is over.

const HZ: int = OrderRig.HZ
const K := OrderSpec.Kind
const F := ControlMachine.OrderFail


# The legs of the queue tests: a ship flies 700 m hops, a ground unit drives 70 m ones.
static func _leg(def: StringName) -> float:
	return 700.0 if Ai14Kit.ship(def) != null else 70.0


# MOVE, MOVE, ATTACK with QUEUE; `apart`: one tick between the commands, else all in one tick. The attacker sees the
# Refinery through a friendly Sensor Mast beside it.
func _queue_runs(def: StringName, apart: bool) -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 1300.0 + 2.0 * _leg(def))
	var _m: int = r.unit(&"sensor_mast", 0, 1300.0 + 2.0 * _leg(def) - 300.0, 400.0)
	var id: int = r.unit(def, 0, 0.0)
	r.step(5)
	r.order(id, K.MOVE, 0, r.at(_leg(def), 0.0, 300.0 if r.is_ship(def) else 0.0))
	if apart:
		r.step()
	r.order(id, K.MOVE, 0, r.at(2.0 * _leg(def), 0.0, 300.0 if r.is_ship(def) else 0.0), true)
	if apart:
		r.step()
	r.order(id, K.ATTACK, t, Vector3.ZERO, true)
	r.step()
	assert_int(r.head(id)).is_equal(K.MOVE)
	var what: String = "%s, %s" % [def, "one tick apart" if apart else "same tick"]
	var n: int = r.until(func() -> bool: return r.head(id) == K.ATTACK, 120 * HZ)
	assert_int(n).override_failure_message("%s: never reached the ATTACK, done %s" % [what, r.done_of(id)]).is_greater(0)
	assert_array(r.done_of(id)).override_failure_message(what).is_equal([K.MOVE, K.MOVE])
	assert_array(r.failed_of(id)).is_equal([])
	r.step(2 * r.d.think_period())
	assert_int(r.d.state.target[EntityId.slot(id)]).override_failure_message(what).is_equal(t)
	r.kill(t)
	assert_int(r.until(func() -> bool: return r.head(id) == -1, 30 * HZ)).override_failure_message(what).is_greater_equal(0)
	assert_int(r.done_of(id).back()).is_equal(K.ATTACK)


func test_a_queue_of_moves_runs_to_the_attack_one_tick_apart() -> void:
	_queue_runs(&"dart", true)
	_queue_runs(&"siege_crawler", true)


func test_a_queue_issued_in_one_tick_runs_to_the_attack() -> void:
	_queue_runs(&"dart", false)
	_queue_runs(&"siege_crawler", false)


# A lone MOVE is the head after 300 s: no ORDER_DONE, the ship on its hold orbit, the ground unit at its point.
func test_a_lone_move_stands_for_300_s() -> void:
	var r: OrderRig = OrderRig.make()
	var dart: int = r.unit(&"dart", 0, 0.0)
	var crawler: int = r.unit(&"siege_crawler", 0, 0.0, 2000.0)
	var harv: int = r.unit(&"harvester", 0, 0.0, 3000.0)
	r.step(5)
	var at_dart: Vector3 = r.at(700.0, 0.0, 300.0)
	r.order(dart, K.MOVE, 0, at_dart)
	r.order(crawler, K.MOVE, 0, r.at(100.0, 2000.0))
	r.order(harv, K.MOVE, 0, r.at(100.0, 3000.0))
	r.step(280 * HZ)
	var orbit: float = OrderRig.rule("hold_orbit_radius_m")
	for _k: int in 20 * HZ:
		r.step()
		assert_float(absf(r.flat(dart, at_dart) - orbit)).is_less(0.25 * orbit)
	assert_float(r.flat(crawler, r.at(100.0, 2000.0))).is_less(OrderRig.rule("arrival_radius_ground_m"))
	assert_float(r.flat(harv, r.at(100.0, 3000.0))).is_less(OrderRig.rule("arrival_radius_ground_m"))
	for id: int in [dart, crawler, harv]:
		assert_int(r.head(id)).is_equal(K.MOVE)
		assert_array(r.done_of(id)).is_equal([])
		assert_array(r.failed_of(id)).is_equal([])


# Every flying and driving class: the arrival is remembered (a ship orbits outside the arrival radius), so an order queued
# behind the standing MOVE completes it at the next think.
func test_an_order_queued_behind_a_standing_move_completes_it_at_the_next_think() -> void:
	var r: OrderRig = OrderRig.make()
	var ids: PackedInt32Array = PackedInt32Array()
	var defs: Array[StringName] = [&"dart", &"lancer", &"bomber", &"scout", &"hauler", &"siege_crawler", &"harvester"]
	for i: int in defs.size():
		var north: float = 1500.0 * float(i)
		var id: int = r.unit(defs[i], 0, 0.0, north)
		var _a: bool = ids.push_back(id)
		r.order(id, K.MOVE, 0, r.at(_leg(defs[i]), north, 300.0 if r.is_ship(defs[i]) else 0.0))
	r.step(60 * HZ)
	for i: int in defs.size():
		var what: String = String(defs[i])
		assert_int(r.head(ids[i])).override_failure_message(what).is_equal(K.MOVE)
		assert_array(r.done_of(ids[i])).override_failure_message(what).is_equal([])
		r.order(ids[i], K.HOLD, 0, Vector3.ZERO, true)
	r.step(2 * r.d.think_period() + 1)
	for i: int in defs.size():
		var what: String = String(defs[i])
		assert_array(r.done_of(ids[i])).override_failure_message(what).is_equal([K.MOVE])
		assert_int(r.head(ids[i])).override_failure_message(what).is_equal(K.HOLD)


# ATTACK on a target that dies: complete; AUTO, or the next head.
func test_an_attack_on_a_dead_target_completes() -> void:
	for def: StringName in [&"dart", &"siege_crawler"]:
		for queued: bool in [false, true]:
			var r: OrderRig = OrderRig.make()
			var t: int = r.unit(&"refinery", DartKit.FOE, 1075.0)
			var _m: int = r.unit(&"sensor_mast", 0, 775.0, 400.0)
			var id: int = r.unit(def, 0, 0.0)
			r.order(id, K.ATTACK, t)
			if queued:
				r.order(id, K.HOLD, 0, Vector3.ZERO, true)
			r.step(20)
			assert_int(r.head(id)).is_equal(K.ATTACK)
			r.kill(t)
			assert_int(r.until(func() -> bool: return r.head(id) != K.ATTACK, 30 * HZ)).override_failure_message(def).is_greater_equal(0)
			assert_int(r.head(id)).is_equal(K.HOLD if queued else -1)
			assert_array(r.done_of(id)).is_equal([K.ATTACK])
			assert_array(r.failed_of(id)).is_equal([])


# An Autocannon Tower with ATTACK a, ATTACK b takes b when a dies.
func test_an_autocannon_takes_the_next_target_when_the_first_dies() -> void:
	var r: OrderRig = OrderRig.make()
	var _core: int = r.unit(&"core", 0, -400.0)   # supply and power
	var _m: int = r.unit(&"sensor_mast", 0, 100.0, 100.0)
	var tower: int = r.unit(&"autocannon_turret", 0, 0.0)
	var a: int = r.unit(&"harvester", DartKit.FOE, 300.0)
	var b: int = r.unit(&"harvester", DartKit.FOE, 0.0, 300.0)
	r.step(HZ)
	r.order(tower, K.ATTACK, a)
	r.order(tower, K.ATTACK, b, Vector3.ZERO, true)
	r.step(10)
	assert_int(r.w.view().order_head(tower).target).is_equal(a)
	assert_int(r.d.state.target[EntityId.slot(tower)]).is_equal(a)
	r.kill(a)
	r.step(2 * r.d.think_period())
	assert_array(r.done_of(tower)).is_equal([K.ATTACK])
	assert_int(r.w.view().order_head(tower).target).is_equal(b)
	assert_int(r.d.state.target[EntityId.slot(tower)]).is_equal(b)
	r.kill(b)
	r.step(2 * r.d.think_period())
	assert_int(r.head(tower)).is_equal(-1)


# A possessed unit completes nothing, on its point or not; released, it resumes its queue.
func test_a_possessed_unit_completes_nothing_and_resumes_its_queue_on_release() -> void:
	for def: StringName in [&"dart", &"siege_crawler"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0, 0.0, 600.0)
		r.step(5)
		var here: Vector3 = r.at(_leg(def), 0.0, 600.0 if r.is_ship(def) else 0.0)
		r.order(id, K.MOVE, 0, here)
		r.order(id, K.MOVE, 0, r.at(3.0 * _leg(def), 0.0, 600.0 if r.is_ship(def) else 0.0), true)
		r.order(id, K.HOLD, 0, Vector3.ZERO, true)
		r.step(5)
		assert_int(r.w.apply_command(Command.possess(0, id)).code).is_equal(CommandResult.Code.ACCEPTED)
		r.step(2)
		r.w.store().pos[EntityId.slot(id)] = here   # the pilot is on the point
		r.step(20)
		assert_array(r.done_of(id)).override_failure_message(def).is_equal([])
		assert_int(r.head(id)).is_equal(K.MOVE)
		assert_int(r.w.apply_command(Command.release(0)).code).is_equal(CommandResult.Code.ACCEPTED)
		var n: int = r.until(func() -> bool: return r.head(id) == K.HOLD, 120 * HZ)
		assert_int(n).override_failure_message("%s: done %s, head %d" % [def, r.done_of(id), r.head(id)]).is_greater(0)
		assert_array(r.done_of(id)).is_equal([K.MOVE, K.MOVE])


# S4: saved mid-queue (arrived on nothing yet, two orders of the same tick behind the head), the loaded world stays
# byte-identical for 300 ticks and completes the same orders.
func test_a_save_mid_queue_continues_byte_identically() -> void:
	var r: OrderRig = OrderRig.make()
	var ids: PackedInt32Array = PackedInt32Array()
	for def: StringName in [&"dart", &"siege_crawler"]:
		var north: float = 1500.0 * float(ids.size())
		var id: int = r.unit(def, 0, 0.0, north)
		var _a: bool = ids.push_back(id)
		var agl: float = 300.0 if r.is_ship(def) else 0.0
		r.order(id, K.MOVE, 0, r.at(_leg(def), north, agl))
		r.order(id, K.MOVE, 0, r.at(_leg(def) + 60.0, north, agl), true)
		r.order(id, K.HOLD, 0, Vector3.ZERO, true)
	var first: Callable = func() -> bool: return not r.done.is_empty()
	assert_int(r.until(first, 60 * HZ)).is_greater(0)
	var o: OrderRig = OrderRig.load_copy(r)
	r.done.clear()
	assert_bool(o.w.serialize() == r.w.serialize()).is_true()
	for k: int in 300:
		r.step()
		o.step()
		assert_bool(o.w.serialize() == r.w.serialize()).override_failure_message("diverges at +%d" % k).is_true()
	assert_bool(r.done.is_empty()).is_false()
	assert_dict(o.done).is_equal(r.done)
