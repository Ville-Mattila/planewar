extends GdUnitTestSuite
## AI-15 contract test (10 s4.1 Append; R0 B.11 A-61, B.20 A-108): `CommandSinkBase.complete_head` / `fail_head`, the
## brains' path to ControlOrders C4 / C5. The base refuses; `SimSink` (the sink the world hands the hook) completes /
## fails the standing head of a live entity, refuses a dead id and an entity with no standing head; the events are the
## ones the control tests already pin (ORDER_DONE value = kind, ORDER_FAILED extra[0] = the OrderFail).

class Probe extends SimAiHook:
	var results: Array[bool] = []
	var act: Callable = Callable()

	func on_tick(_t: int, _v: SimView, sink: CommandSinkBase) -> void:
		if act.is_valid():
			results.append(bool(act.call(sink)))
			act = Callable()


func test_the_base_sink_refuses_both_calls() -> void:
	var b: CommandSinkBase = CommandSinkBase.new()
	assert_bool(b.complete_head(1)).is_false()
	assert_bool(b.fail_head(1, ControlMachine.OrderFail.INVALID_TARGET)).is_false()


func test_sim_sink_completes_the_standing_head_in_the_hook() -> void:
	var w: SimWorld = ControlTestKit.world()
	var id: int = ControlTestKit.dart(w)
	var _a: Array[SimEvent] = ControlTestKit.run(w, ControlTestKit.order(0, id, OrderSpec.Kind.MOVE))
	var h: Probe = Probe.new()
	h.act = func(sink: CommandSinkBase) -> bool: return sink.complete_head(id)
	w.set_ai_hook(h)
	var ev: Array[SimEvent] = ControlTestKit.step(w)
	assert_array(h.results).is_equal([true])
	var done: Array[SimEvent] = ControlTestKit.of_kind(ev, SimEvent.Kind.ORDER_DONE)
	assert_int(done.size()).is_equal(1)
	assert_float(done[0].value).is_equal(float(OrderSpec.Kind.MOVE))
	assert_int(ControlTestKit.state(w, id)).is_equal(ControlMachine.State.AUTO)
	h.act = func(sink: CommandSinkBase) -> bool: return sink.complete_head(id)
	var _b: Array[SimEvent] = ControlTestKit.step(w)
	assert_array(h.results).is_equal([true, false])   # no standing head left


func test_sim_sink_fails_the_head_with_the_reason() -> void:
	var w: SimWorld = ControlTestKit.world()
	var id: int = ControlTestKit.dart(w)
	var _a: Array[SimEvent] = ControlTestKit.run(w, ControlTestKit.order(0, id, OrderSpec.Kind.MOVE))
	var h: Probe = Probe.new()
	h.act = func(sink: CommandSinkBase) -> bool: return sink.fail_head(id, ControlMachine.OrderFail.INVALID_TARGET)
	w.set_ai_hook(h)
	var ev: Array[SimEvent] = ControlTestKit.step(w)
	assert_array(h.results).is_equal([true])
	var failed: Array[SimEvent] = ControlTestKit.of_kind(ev, SimEvent.Kind.ORDER_FAILED)
	assert_int(failed.size()).is_equal(1)
	assert_int(failed[0].extra[0]).is_equal(ControlMachine.OrderFail.INVALID_TARGET)
	assert_int(ControlTestKit.state(w, id)).is_equal(ControlMachine.State.AUTO)


func test_sim_sink_refuses_a_dead_or_stale_id() -> void:
	var w: SimWorld = ControlTestKit.world()
	var id: int = ControlTestKit.dart(w)
	var _a: Array[SimEvent] = ControlTestKit.run(w, ControlTestKit.order(0, id, OrderSpec.Kind.MOVE))
	var h: Probe = Probe.new()
	h.act = func(sink: CommandSinkBase) -> bool: return sink.complete_head(EntityId.make(EntityId.slot(id), EntityId.bump_gen(EntityId.gen(id))))
	w.set_ai_hook(h)
	var _b: Array[SimEvent] = ControlTestKit.step(w)
	assert_array(h.results).is_equal([false])
	assert_int(ControlTestKit.standing(w, id)).is_equal(1)
