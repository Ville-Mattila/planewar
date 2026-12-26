extends GdUnitTestSuite
## AI-59 (R0 B.41 A-199, 05 s3.2 table): how each order ends, per class, on a real SimWorld with the shipped driver
## (`OrderRig`): ATTACK on a ground point, out of ammunition, on a target never seen or taken over, a repeated run; ESCORT,
## GUARD and HARVEST_HERE (the audit).

const HZ: int = OrderRig.HZ
const K := OrderSpec.Kind
const F := ControlMachine.OrderFail


func _until_ended(r: OrderRig, id: int, seconds: int) -> int:
	return r.until(func() -> bool: return r.done.has(id) or r.failed.has(id), seconds * HZ)


# Bombs on a point: the Bomber's full salvo and the Dart's completes the order; the Bomber's RETURN is the head in the same
# think (05 s6.4), the next queued order behind it.
func test_a_bomb_run_on_a_point_completes_after_the_salvo() -> void:
	for def: StringName in [&"bomber", &"dart"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0, 0.0, 300.0, 70.0)
		r.order(id, K.ATTACK, 0, r.at(2500.0))
		r.order(id, K.HOLD, 0, Vector3.ZERO, true)
		var n: int = _until_ended(r, id, 180)
		assert_int(n).override_failure_message("%s: still %d" % [def, r.head(id)]).is_greater(0)
		assert_array(r.done_of(id)).override_failure_message(def).is_equal([K.ATTACK])
		assert_array(r.failed_of(id)).is_equal([])
		assert_int(r.w.view().bombs(id)).is_equal(0)
		assert_int(r.head(id)).override_failure_message(def).is_equal(K.HOLD)
		r.step()
		assert_int(r.head(id)).override_failure_message(def).is_equal(K.RETURN)


# Guns on a point: 20 s of fire from the first shot (attack_gun_duration_s), or the passes flown.
func test_a_gun_attack_on_a_point_completes_after_its_fire() -> void:
	var gun_s: float = OrderRig.rule("attack_gun_duration_s")
	for def: StringName in [&"lancer", &"siege_crawler"]:
		var r: OrderRig = OrderRig.make()
		var id: int = r.unit(def, 0, 0.0)
		var ammo0: int = r.w.view().ammo(id)
		r.order(id, K.ATTACK, 0, r.at(1075.0 if def == &"siege_crawler" else 2500.0))
		var first: int = r.until(func() -> bool: return r.w.view().ammo(id) < ammo0, 120 * HZ)
		assert_int(first).override_failure_message("%s never fired" % def).is_greater(0)
		var n: int = _until_ended(r, id, 180)
		var what: String = "%s: fired from %.1f s, ended %.1f s later, %d rounds" % [def, float(first) / HZ, float(n) / HZ, ammo0 - r.w.view().ammo(id)]
		print("AI-59 " + what)
		assert_array(r.done_of(id)).override_failure_message(what).is_equal([K.ATTACK])
		if def == &"siege_crawler":
			assert_float(float(n) / HZ).is_between(gun_s - 1.0, gun_s + 1.0)
		assert_int(r.head(id)).is_equal(-1)


# Out of ammunition: ORDER_FAILED(NO_AMMO); a ship goes home, a Crawler holds.
func test_an_attack_without_ammunition_fails() -> void:
	for def: StringName in [&"dart", &"lancer", &"siege_crawler"]:
		for on_ship: bool in [false, true]:
			if on_ship and def == &"siege_crawler":
				continue
			var r: OrderRig = OrderRig.make()
			var t: int = r.unit(&"hauler" if on_ship else &"refinery", DartKit.FOE, 1075.0, 0.0, 300.0, 0.0)
			var _m: int = r.unit(&"sensor_mast", 0, 775.0, 400.0)
			var id: int = r.unit(def, 0, 0.0)
			var s: int = EntityId.slot(id)
			r.w.store().ammo[s] = 0
			r.w.store().bombs[s] = 0
			r.w.store().rockets[s] = 0
			r.order(id, K.ATTACK, t)
			var n: int = _until_ended(r, id, 5)
			assert_int(n).override_failure_message("%s, ship %s" % [def, on_ship]).is_greater(0)
			assert_array(r.failed_of(id)).is_equal([F.NO_AMMO])
			r.step()
			assert_int(r.head(id)).is_equal(-1 if def == &"siege_crawler" else K.RETURN)


# A target the team never sees: ORDER_FAILED(INVALID_TARGET) after ghost_timeout_s, not before; a tower the same.
func test_an_attack_on_an_unseen_target_fails_after_the_ghost_timeout() -> void:
	var ghost: int = roundi(OrderRig.rule("ghost_timeout_s") * HZ)
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"harvester", DartKit.FOE, 0.0, 9000.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for def: StringName in [&"dart", &"bomber", &"siege_crawler", &"autocannon_turret"]:
		var id: int = r.unit(def, 0, 1200.0 * float(ids.size()))
		var _a: bool = ids.push_back(id)
		r.order(id, K.ATTACK, t)
	r.step(ghost - 5)
	for id: int in ids:
		assert_int(r.head(id)).is_equal(K.ATTACK)
	r.step(5 + 2 * r.d.think_period())
	for id: int in ids:
		assert_array(r.failed_of(id)).is_equal([F.INVALID_TARGET])


# The Bomber has no air-to-air weapon: an ATTACK on a ship fails at once and it goes home in the same think.
func test_a_bomber_refuses_an_attack_on_a_ship() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"hauler", DartKit.FOE, 800.0, 0.0, 300.0, 0.0)
	var id: int = r.unit(&"bomber", 0, 0.0)
	r.order(id, K.ATTACK, t)
	assert_int(_until_ended(r, id, 2)).is_greater(0)
	assert_array(r.failed_of(id)).is_equal([F.INVALID_TARGET])
	r.step()
	assert_int(r.head(id)).is_equal(K.RETURN)


# A Lancer's rocket run on a standing Refinery repeats while it has rockets, then fails with NO_AMMO: the ATTACK is the
# head all along, never a finished order in the way.
func test_a_run_on_a_standing_target_repeats_while_there_is_ammunition() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"refinery", DartKit.FOE, 2500.0)
	r.w.store().hp[EntityId.slot(t)] *= 100.0   # it stands whatever hits it
	var _m: int = r.unit(&"sensor_mast", 0, 2200.0, 400.0)
	var id: int = r.unit(&"lancer", 0, 0.0)
	var n0: int = r.w.view().rockets(id)
	r.order(id, K.ATTACK, t)
	var n: int = _until_ended(r, id, 420)
	print("AI-59 Lancer on a Refinery: %d rockets, %d left, over after %.0f s, done %s failed %s" % [n0, r.w.view().rockets(id),
		float(n) / HZ, r.done_of(id), r.failed_of(id)])
	assert_array(r.failed_of(id)).is_equal([F.NO_AMMO])
	assert_int(r.w.view().rockets(id)).is_less(n0)


# ESCORT: the escortee dies: ORDER_FAILED(INVALID_TARGET), the queue goes on. GUARD of a dead structure the same.
func test_escort_and_guard_of_a_dead_entity_fail() -> void:
	for kind: OrderSpec.Kind in [K.ESCORT, K.GUARD]:
		var r: OrderRig = OrderRig.make()
		var t: int = r.unit(&"hauler" if kind == K.ESCORT else &"refinery", 0, 300.0)
		var id: int = r.unit(&"dart", 0, 0.0)
		r.order(id, kind, t)
		r.order(id, K.HOLD, 0, Vector3.ZERO, true)
		r.step(5 * HZ)
		assert_int(r.head(id)).is_equal(kind)
		r.kill(t)
		r.step(2 * r.d.think_period())
		assert_array(r.failed_of(id)).is_equal([F.INVALID_TARGET])
		assert_int(r.head(id)).is_equal(K.HOLD)


# ESCORT: the escortee docks: complete once the pair had formed; an escortee that is still docked at the start is waited for.
func test_escort_completes_when_the_escortee_docks_after_forming() -> void:
	for formed: bool in [true, false]:
		var r: OrderRig = OrderRig.make()
		var h: int = r.unit(&"hauler", 0, 300.0)
		var id: int = r.unit(&"dart", 0, 0.0)
		var hs: int = EntityId.slot(h)
		if not formed:
			r.w.store().flags[hs] |= EntityStore.F_DOCKED
		r.order(id, K.ESCORT, h)
		r.step(2 * HZ)
		assert_int(r.head(id)).is_equal(K.ESCORT)
		r.w.store().flags[hs] |= EntityStore.F_DOCKED
		r.step(2 * r.d.think_period())
		assert_array(r.done_of(id)).override_failure_message("formed %s" % formed).is_equal([K.ESCORT] if formed else [])
		assert_int(r.head(id)).is_equal(-1 if formed else K.ESCORT)


# HARVEST_HERE ends when the ordered field runs dry, after the last load is delivered; the Harvester is AUTO then.
func test_harvest_here_completes_when_the_field_is_dry() -> void:
	var w: SimWorld = Ai16Kit.world(59)
	var _f: int = Ai16Kit.field(w, 0.0, 0.0, 60, 0.0)
	var _ref: int = Ai16Kit.put(w, &"refinery", 0, 400.0)
	var h: int = Ai16Kit.put(w, &"harvester", 0, 60.0)
	var d: AiDriver = Ai16Kit.driver(w)
	DartKit.order(w, h, OrderSpec.make(K.HARVEST_HERE, 0, Ai16Kit.dir_at(0.0) * Sphere.PLANET_RADIUS))
	var ended: int = -1
	for k: int in 240 * HZ:
		w.step()
		for e: SimEvent in w.drain_events():
			if e.kind == SimEvent.Kind.ORDER_DONE and e.a == h:
				assert_int(int(e.value)).is_equal(K.HARVEST_HERE)
				ended = k
		if ended >= 0:
			break
	assert_int(ended).is_greater(0)
	assert_float(w.view().cargo(h)).is_equal(0.0)
	assert_int(w.view().field_remaining(0)).is_equal(0)
	assert_object(w.view().order_head(h)).is_null()
	assert_int(d.state.order_tick[EntityId.slot(h)]).is_equal(AiBrain.HEAD_ENDED)
