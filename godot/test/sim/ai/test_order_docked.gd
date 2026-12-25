extends GdUnitTestSuite
## AI-59 round 1 (R0 B.41 A-199): an ATTACK behind a RETURN, with the ship on the pad: it ends there when its
## target died, and it is a new head when the ship leaves. A run on a standing target repeats; a point run without a drop is
## not an attack. Shipped driver, real Docking.

const HZ: int = OrderRig.HZ
const K := OrderSpec.Kind
const F := ControlMachine.OrderFail


# A ship on a pad with `fuel` of its tank, RETURN and ATTACK `target` given in one tick.
func _docked(r: OrderRig, def: StringName, fuel: float, target: int) -> int:
	r.w._players.team_ice[0] = 100000
	r.w._players.team_ore[0] = 100000
	var pad: int = r.unit(&"pad", 0, 0.0)
	var id: int = DockingTestKit.ship_over(r.w, def, 0, 0, pad, DockingTestKit.HIGH)
	DockingTestKit.dock(r.w, id, pad)
	r.w.store().fuel[EntityId.slot(id)] = Ai14Kit.ship(def).fuel_s * fuel
	r.order(id, K.RETURN)
	r.order(id, K.ATTACK, target, Vector3.ZERO, true)
	return id


func _on_pad(r: OrderRig, id: int) -> bool:
	return (r.w.store().flags[EntityId.slot(id)] & EntityStore.F_DOCKED) != 0


# The target dies during the service: ORDER_DONE on the pad, and the Bomber stays there (it leaves only for an order).
func test_an_attack_that_is_over_ends_on_the_pad() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"harvester", DartKit.FOE, 9000.0)
	var id: int = _docked(r, &"bomber", 0.5, t)
	r.step(2 * HZ)
	r.kill(t)
	assert_bool(_on_pad(r, id)).is_true()
	for _k: int in 90 * HZ:
		r.step()
		assert_bool(_on_pad(r, id)).override_failure_message("it left for a dead target").is_true()
		if r.done_of(id).size() == 2:
			break
	assert_array(r.done_of(id)).is_equal([K.RETURN, K.ATTACK])
	r.step(10 * HZ)
	assert_bool(_on_pad(r, id)).is_true()


# RETURN and ATTACK of one tick, the target never seen: its 30 s start when the ship leaves the pad, not when the order was given.
func test_the_head_behind_the_pad_is_new() -> void:
	var r: OrderRig = OrderRig.make()
	var ghost: int = roundi(OrderRig.rule("ghost_timeout_s") * HZ)
	var t: int = r.unit(&"harvester", DartKit.FOE, 9000.0)
	var id: int = _docked(r, &"dart", 0.1, t)
	r.step()
	r.d.state.order_tick[EntityId.slot(id)] = r.w.view().order_head(id).issue_tick   # as after flying home under that RETURN
	var off: int = r.until(func() -> bool: return not _on_pad(r, id), 90 * HZ)
	assert_int(off).is_greater(3 * HZ)
	r.step(ghost - 10)
	assert_int(r.head(id)).is_equal(K.ATTACK)
	assert_array(r.failed_of(id)).is_equal([])
	r.step(10 + 2 * HZ)
	assert_array(r.failed_of(id)).is_equal([F.INVALID_TARGET])


# One pass per run and one rocket per pass: a Lancer needs several runs for its rockets, and flies them all under the one order.
func test_a_run_on_a_standing_target_really_repeats() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 2500.0)
	r.w.store().hp[EntityId.slot(t)] *= 100.0
	var _m: int = r.unit(&"sensor_mast", 0, 2200.0, 400.0)
	var id: int = r.unit(&"lancer", 0, 0.0)
	var b: LancerBrain = r.d._brains[AiClassTable.class_of(AiClassTable.from_content(OrderRig.content()), DartKit.def_id(&"lancer"))]
	b.prm.max_passes = 1
	b.modes.run.round_damage = 1.0e9
	r.order(id, K.ATTACK, t)
	var rounds: int = r.w.view().rockets(id)
	var volleys: int = 0
	var last: int = -HZ * 10
	for k: int in 420 * HZ:
		r.step()
		var now: int = r.w.view().rockets(id)
		if now < rounds:
			volleys += 1 if k - last > 5 * HZ else 0
			last = k
		rounds = now
		if volleys == 3 or r.failed.has(id) or r.done.has(id):
			break
	assert_int(volleys).is_equal(3)
	assert_array(r.failed_of(id)).is_equal([])
	assert_array(r.done_of(id)).is_equal([])
	assert_int(r.head(id)).is_equal(K.ATTACK)


# A run on a point that releases nothing (the sight never solves) has not attacked it: no ORDER_DONE.
func test_a_point_run_without_a_drop_is_not_an_attack() -> void:
	for def: StringName in [&"bomber", &"dart"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0, 0.0, 300.0, 70.0)
		var b: DartBrain = r.d._brains[AiClassTable.class_of(AiClassTable.from_content(OrderRig.content()), DartKit.def_id(def))]
		var keep: float = b.prm.release_tol
		b.prm.release_tol = -1000.0
		r.order(id, K.ATTACK, 0, r.at(2500.0))
		r.step(120 * HZ)
		assert_array(r.done_of(id)).override_failure_message(def).not_contains([K.ATTACK])
		assert_array(r.failed_of(id)).override_failure_message(def).is_equal([])
		b.prm.release_tol = keep
		var n: int = r.until(func() -> bool: return r.done_of(id).has(K.ATTACK), 240 * HZ)
		assert_int(n).override_failure_message("%s: head %d, bombs %d" % [def, r.head(id), r.w.view().bombs(id)]).is_greater(0)
