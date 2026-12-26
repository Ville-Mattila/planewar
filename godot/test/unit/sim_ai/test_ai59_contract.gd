extends GdUnitTestSuite
## AI-59 contracts (R0 B.41 A-199, brains/MODULE.md OE): the one way a brain ends its head, the shared ATTACK verdict, the
## rounds a run has left, the order numbers of the ground and tower brains, `SiegeAim.bearing_to`.


class Sink extends CommandSinkBase:
	var accept: bool = true
	var calls: PackedStringArray = PackedStringArray()

	func complete_head(id: int) -> bool:
		var _a: bool = calls.push_back("done %d" % id)
		return accept

	func fail_head(id: int, reason: int) -> bool:
		var _a: bool = calls.push_back("fail %d %d" % [id, reason])
		return accept


func test_end_head_marks_the_next_head_as_new_only_when_the_sim_popped_it() -> void:
	var st: AiState = AiState.new()
	var base: Sink = Sink.new()
	var sink: CommandSink = CommandSink.new()
	sink.bind(base)
	var id: int = EntityId.make(3, 1)
	st.order_tick[3] = 77
	base.accept = false
	assert_bool(AiBrain.end_head(id, st, sink)).is_false()
	assert_int(st.order_tick[3]).is_equal(77)
	base.accept = true
	assert_bool(AiBrain.end_head(id, st, sink)).is_true()
	assert_int(st.order_tick[3]).is_equal(AiBrain.HEAD_ENDED)
	assert_bool(AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.NO_AMMO)).is_true()
	assert_array(Array(base.calls)).is_equal(["done %d" % id, "done %d" % id, "fail %d %d" % [id, ControlMachine.OrderFail.NO_AMMO]])
	assert_bool(AiBrain.end_head(id, st, null)).is_false()


func test_the_attack_verdict() -> void:
	var w: SimWorld = Ai16Kit.world(59)
	var foe: int = Ai16Kit.put(w, &"harvester", DartKit.FOE, 0.0)
	var own: int = Ai16Kit.put(w, &"harvester", 0, 200.0)
	var v: SimView = w.view()
	var bad: int = ControlMachine.OrderFail.INVALID_TARGET
	assert_int(AttackHead.verdict(foe, 0, true, 0, 900, v, 5000)).is_equal(AttackHead.OPEN)      # seen: the clock is moot
	assert_int(AttackHead.verdict(foe, 0, false, 4101, 900, v, 5000)).is_equal(AttackHead.OPEN)
	assert_int(AttackHead.verdict(foe, 0, false, 4100, 900, v, 5000)).is_equal(bad)              # unseen for the timeout
	assert_int(AttackHead.verdict(own, 0, true, 5000, 900, v, 5000)).is_equal(bad)               # captured by the own team
	w._applier.kill(EntityId.slot(foe))
	Ai16Kit.step(w)
	assert_int(AttackHead.verdict(foe, 0, false, 0, 900, v, 5000)).is_equal(AttackHead.DONE)     # dead before unseen


# R0 A-219: for a unit that can travel a structure is not lost by being unseen; for a tower, and for a target that can move, it is.
func test_the_verdict_on_a_structure() -> void:
	var w: SimWorld = Ai16Kit.world(59)
	var fixed: int = Ai16Kit.put(w, &"refinery", DartKit.FOE, 0.0)
	var foe: int = Ai16Kit.put(w, &"harvester", DartKit.FOE, 300.0)
	var v: SimView = w.view()
	var bad: int = ControlMachine.OrderFail.INVALID_TARGET
	assert_bool(AttackHead.fixed(fixed, v)).is_true()
	assert_bool(AttackHead.fixed(foe, v)).is_false()
	assert_int(AttackHead.verdict(fixed, 0, false, 0, 900, v, 50000, true)).is_equal(AttackHead.OPEN)
	assert_int(AttackHead.verdict(fixed, 0, false, 0, 900, v, 50000)).is_equal(bad)
	assert_int(AttackHead.verdict(foe, 0, false, 0, 900, v, 50000, true)).is_equal(bad)
	assert_int(AttackHead.verdict(fixed, DartKit.FOE, true, 0, 900, v, 0, true)).is_equal(bad)   # captured
	w._applier.kill(EntityId.slot(fixed))
	Ai16Kit.step(w)
	assert_int(AttackHead.verdict(fixed, 0, false, 0, 900, v, 50000, true)).is_equal(AttackHead.DONE)


func test_mark_seen_restarts_the_clock() -> void:
	var st: AiState = AiState.new()
	AttackHead.mark_seen(st, 4, 123)
	assert_int(st.form_order[4]).is_equal(123)


# A release under an ATTACK: the target's clock on an entity, the gun fire's too on a ground point.
func test_a_release_restarts_the_clocks() -> void:
	var st: AiState = AiState.new()
	st.burst_tick[4] = 50
	AttackHead.released(st, 4, OrderSpec.make(OrderSpec.Kind.ATTACK, 9), 123)
	assert_int(st.form_order[4]).is_equal(123)
	assert_int(st.burst_tick[4]).is_equal(50)
	AttackHead.released(st, 4, OrderSpec.make(OrderSpec.Kind.ATTACK), 200)
	assert_int(st.form_order[4]).is_equal(200)
	assert_int(st.burst_tick[4]).is_equal(0)


func test_the_rounds_a_run_has_left() -> void:
	var r: OrderRig = OrderRig.make()
	var lancer: int = r.unit(&"lancer", 0, 0.0)
	var dart: int = r.unit(&"dart", 0, 0.0, 2000.0)
	var v: SimView = r.w.view()
	var table: PackedByteArray = AiClassTable.from_content(OrderRig.content())
	var lb: LancerBrain = r.d._brains[AiClassTable.class_of(table, DartKit.def_id(&"lancer"))]
	var db: DartBrain = r.d._brains[AiClassTable.class_of(table, DartKit.def_id(&"dart"))]
	var s: int = EntityId.slot(lancer)
	r.d.state.fire_mask[s] = 0
	assert_int(lb.modes.run.left(lancer, dart, v, r.d.state)).is_equal(v.rockets(lancer))
	assert_int(lb.modes.run.left(lancer, 0, v, r.d.state)).is_equal(v.ammo(lancer))              # a ground point: the gun
	r.d.state.fire_mask[s] = AttackRun.FIRE_RESERVE
	assert_int(lb.modes.run.left(lancer, dart, v, r.d.state)).is_equal(v.rockets(lancer) - lb.lp.bomber_reserve)
	assert_int(db.modes.run.left(dart, 0, v, r.d.state)).is_equal(v.bombs(dart))


func test_the_order_numbers_of_the_ground_and_tower_brains() -> void:
	var c: ContentSet = OrderRig.content()
	assert_bool(GroundParams.has_orders(c)).is_true()
	assert_float(GroundParams.order_num(c, "arrival_radius_ground_m")).is_equal(OrderRig.rule("arrival_radius_ground_m"))
	var raw: Dictionary = c.order_rules.raw
	for key: String in GroundParams.ORDER_KEYS:
		var keep: Variant = raw[key]
		raw.erase(key)
		assert_bool(GroundParams.has_orders(c)).override_failure_message(key).is_false()
		assert_object(HarvesterParams.from_content(c, Ai16Kit.ap(), Ai16Kit.ground_def())).is_null()
		raw[key] = keep
	var hz: float = float(c.rules.tick_hz)
	var cp: CrawlerParams = CrawlerParams.from_content(c, Ai18Kit.ap(), Ai18Kit.def())
	assert_int(cp.ghost_ticks).is_equal(roundi(OrderRig.rule("ghost_timeout_s") * hz))
	assert_int(cp.gun_ticks).is_equal(roundi(OrderRig.rule("attack_gun_duration_s") * hz))


func test_bearing_to_is_never_zero() -> void:
	var p: Vector3 = Vector3(Sphere.PLANET_RADIUS, 0, 0)
	assert_vector(SiegeAim.bearing_to(p, Vector3(0, 1, 0) * 50.0)).is_equal(SiegeAim.tangent_to(p, Vector3(0, 1, 0) * 50.0))
	var b: Vector3 = SiegeAim.bearing_to(p, p * 1.5)
	assert_float(b.length()).is_equal_approx(1.0, 0.00001)
	assert_float(b.dot(p.normalized())).is_equal_approx(0.0, 0.00001)


func test_a_docked_ship_ends_an_attack_on_a_dead_target_only() -> void:
	var r: OrderRig = OrderRig.make()
	var t: int = r.unit(&"harvester", DartKit.FOE, 5000.0)
	var id: int = r.unit(&"dart", 0, 0.0)
	r.order(id, OrderSpec.Kind.ATTACK, t)
	r.step()
	var base: Sink = Sink.new()
	var sink: CommandSink = CommandSink.new()
	sink.bind(base)
	assert_bool(DockedMode.attack_over(id, r.w.view(), r.d.state, sink)).is_false()
	assert_int(base.calls.size()).is_equal(0)
	r.w.set_ai_hook(null)   # only the call under test ends the order
	r.kill(t)
	r.step()
	assert_bool(DockedMode.attack_over(id, r.w.view(), r.d.state, sink)).is_true()
	assert_array(Array(base.calls)).is_equal(["done %d" % id])
