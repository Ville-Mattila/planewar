extends GdUnitTestSuite
## BUG-7 / R0 B.34 A-167 (docking D15; 05 s2.3 C4, s3.2 RETURN): in step 10 Docking completes a ship's standing RETURN
## head through ControlOrders.complete_head (ORDER_DONE, value RETURN) after the SERVICED of the stay and after the
## LAUNCHED of a launch that leaves first; only a RETURN head, whatever pad it names; a D10 release completes nothing; a
## POSSESSED ship's saved queue is popped and it stays POSSESSED; with `Docking.orders` null nothing is completed; S4
## round trip across the completion byte-exact. No sim_ai: the orders are written through the command paths.

var _w: SimWorld
var _pad: int
var _hz: int


func before_test() -> void:
	_w = WorldTestKit.world()
	_hz = WorldTestKit.content().rules.tick_hz
	_pad = DockingTestKit.pad(_w)
	_w._players.team_ice[0] = 100000
	_w._players.team_ore[0] = 100000
	var _e: Array[SimEvent] = _w.drain_events()


# A Dart of player 0 docked on `pad` with fuel01 `fuel` (the service needs some seconds of refuel).
func _docked(pad: int, fuel: float = 0.6) -> int:
	var id: int = DockingTestKit.ship_over(_w, &"dart", 0, 0, pad, DockingTestKit.HIGH)
	DockingTestKit.dock(_w, id, pad)
	_w.store().fuel[EntityId.slot(id)] = DockingTestKit.ship_def(&"dart").fuel_s * fuel
	return id


func _patrol() -> OrderSpec:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.PATROL)
	spec.points = PackedVector3Array([WorldTestKit.at(600.0, 800.0), WorldTestKit.at(600.0, -800.0)])
	return spec


# A player order (C1 / C3) applied on the next step.
func _order(id: int, spec: OrderSpec) -> void:
	var r: CommandResult = _w.apply_command(Command.order(0, PackedInt32Array([id]), spec))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)


# The system RETURN of the RTB rule (FLAG_PREPEND, issuer -1; SimSink's path, TA-59) naming `pad` (0: any).
func _system_return(id: int, pad: int = 0) -> void:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.RETURN, pad, Vector3.ZERO, OrderSpec.FLAG_PREPEND)
	var r: CommandResult = _w._sink.submit(Command.order(0, PackedInt32Array([id]), spec))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)


# Steps until an event `kind` names `id` (a), at most `n` ticks; returns that tick's events (empty: none). `all` collects.
func _until(id: int, kind: SimEvent.Kind, n: int, all: Array[SimEvent]) -> Array[SimEvent]:
	for _k: int in n:
		_w.step()
		var ev: Array[SimEvent] = _w.drain_events()
		all.append_array(ev)
		for e: SimEvent in ev:
			if e.kind == kind and e.a == id:
				return ev
	return []


# Index in `ev` of the first event `kind` naming `id`, -1 none.
static func _at(ev: Array[SimEvent], kind: SimEvent.Kind, id: int) -> int:
	for i: int in ev.size():
		if ev[i].kind == kind and ev[i].a == id:
			return i
	return -1


static func _count(ev: Array[SimEvent], kind: SimEvent.Kind, id: int) -> int:
	var n: int = 0
	for e: SimEvent in ev:
		n += 1 if e.kind == kind and e.a == id else 0
	return n


func _head_kind(id: int) -> int:
	var head: OrderSpec = _w.view().order_head(id)
	return head.kind if head != null else -1


func _standing(id: int) -> int:
	return _w._orders.count(EntityId.slot(id), OrderQueue.STANDING)


# Possessed ship one step with thrust `thrust` (a fresh PILOT_INPUT, 05 C13); returns the tick's events.
func _pilot_step(thrust: float) -> Array[SimEvent]:
	var inp: PilotInput = PilotInput.new()
	inp.thrust = thrust
	var _r: CommandResult = _w.apply_command(Command.pilot(0, _w.tick() + 1, inp))
	_w.step()
	return _w.drain_events()


func test_simworld_hands_docking_the_control_orders() -> void:
	assert_object(_w.economy().docking.orders).is_same(_w._control.orders)


func test_serviced_then_order_done_return_once_and_the_patrol_leads() -> void:
	var id: int = _docked(_pad)
	_order(id, _patrol())
	_system_return(id)
	_w.step()
	var all: Array[SimEvent] = []
	all.append_array(_w.drain_events())
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)
	assert_int(_standing(id)).is_equal(2)
	var ev: Array[SimEvent] = _until(id, SimEvent.Kind.SERVICED, 40 * _hz, all)
	var sv: int = _at(ev, SimEvent.Kind.SERVICED, id)
	var done: int = _at(ev, SimEvent.Kind.ORDER_DONE, id)
	assert_int(sv).override_failure_message("no SERVICED").is_greater_equal(0)
	assert_int(done).override_failure_message("no ORDER_DONE on the SERVICED tick").is_greater(sv)
	assert_int(roundi(ev[done].value)).is_equal(OrderSpec.Kind.RETURN)
	assert_int(ev[done].b).is_equal(-1)                                       # the system issuer
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)
	assert_int(_standing(id)).is_equal(1)
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.ORDERED)
	for _k: int in 5 * _hz:
		_w.step()
		all.append_array(_w.drain_events())
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(1)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)


func test_an_only_return_head_leaves_the_ship_auto() -> void:
	var id: int = _docked(_pad)
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_w.step()
	var all: Array[SimEvent] = []
	var ev: Array[SimEvent] = _until(id, SimEvent.Kind.SERVICED, 40 * _hz, all)
	assert_int(_at(ev, SimEvent.Kind.ORDER_DONE, id)).is_greater(_at(ev, SimEvent.Kind.SERVICED, id))
	assert_int(_standing(id)).is_equal(0)
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.AUTO)


func test_a_head_that_is_not_return_is_untouched() -> void:
	var id: int = _docked(_pad)
	_order(id, _patrol())
	var queued: OrderSpec = OrderSpec.make(OrderSpec.Kind.RETURN, _pad, Vector3.ZERO, OrderSpec.FLAG_QUEUE)
	_order(id, queued)                                                        # RETURN behind the PATROL head
	_w.step()
	var all: Array[SimEvent] = []
	all.append_array(_w.drain_events())
	assert_int(_standing(id)).is_equal(2)
	assert_int(_until(id, SimEvent.Kind.SERVICED, 40 * _hz, all).size()).is_greater(0)
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	var launched: bool = false
	for _k: int in _hz:
		var ev: Array[SimEvent] = _pilot_step(1.0)
		all.append_array(ev)
		launched = launched or _at(ev, SimEvent.Kind.LAUNCHED, id) >= 0
	assert_bool(launched).is_true()
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)
	assert_int(_standing(id)).is_equal(2)


func test_a_possessed_docked_ship_loses_its_saved_return_at_serviced_and_stays_possessed() -> void:
	var id: int = _docked(_pad)
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_w.step()
	var _d: Array[SimEvent] = _w.drain_events()
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	assert_int(_standing(id)).is_equal(1)                                     # the saved order (C6)
	var all: Array[SimEvent] = []
	var hit: Array[SimEvent] = []
	for _k: int in 40 * _hz:
		var ev: Array[SimEvent] = _pilot_step(0.0)
		all.append_array(ev)
		if _at(ev, SimEvent.Kind.SERVICED, id) >= 0:
			hit = ev
			break
	assert_int(hit.size()).override_failure_message("no SERVICED").is_greater(0)
	assert_int(_at(hit, SimEvent.Kind.ORDER_DONE, id)).is_greater(_at(hit, SimEvent.Kind.SERVICED, id))
	assert_int(_standing(id)).is_equal(0)
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.POSSESSED)
	assert_int(_w.view().possessor(id)).is_equal(0)
	assert_int(_count(all, SimEvent.Kind.RELEASED, id)).is_equal(0)
	var _r: CommandResult = _w.apply_command(Command.release(0))
	_w.step()
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.AUTO)


func test_an_early_launch_emits_launched_then_order_done_return() -> void:
	var id: int = _docked(_pad, 0.2)
	_order(id, _patrol())
	_system_return(id)
	_w.step()
	var _d: Array[SimEvent] = _w.drain_events()
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	var all: Array[SimEvent] = []
	var hit: Array[SimEvent] = []
	for _k: int in _hz:
		var ev: Array[SimEvent] = _pilot_step(1.0)
		all.append_array(ev)
		if _at(ev, SimEvent.Kind.LAUNCHED, id) >= 0:
			hit = ev
			break
	assert_int(hit.size()).override_failure_message("no LAUNCHED").is_greater(0)
	assert_int(_count(all, SimEvent.Kind.SERVICED, id)).is_equal(0)
	var done: int = _at(hit, SimEvent.Kind.ORDER_DONE, id)
	assert_int(done).is_greater(_at(hit, SimEvent.Kind.LAUNCHED, id))
	assert_int(roundi(hit[done].value)).is_equal(OrderSpec.Kind.RETURN)
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(1)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)                 # the saved queue's next head
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.POSSESSED)


func test_a_pad_destroyed_under_a_docked_ship_leaves_the_return_head() -> void:
	var id: int = _docked(_pad)
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_w.step()
	var r: CommandResult = _w.apply_command(CommandPayload.debug_set(0, _pad, CommandPayload.SET_KILL, 0.0))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)
	var all: Array[SimEvent] = []
	for _k: int in 3:
		_w.step()
		all.append_array(_w.drain_events())
	var s: int = EntityId.slot(id)
	assert_int(_w.store().flags[s] & EntityStore.F_DOCKED).is_equal(0)       # D10 released it
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)


func test_a_return_naming_another_pad_issued_while_docked_completes_at_serviced() -> void:
	var pad2: int = DockingTestKit.pad(_w, &"pad", 0, 0, 900.0)
	var id: int = _docked(_pad)
	_w.step()
	var _d: Array[SimEvent] = _w.drain_events()
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, pad2))
	var all: Array[SimEvent] = []
	var ev: Array[SimEvent] = _until(id, SimEvent.Kind.SERVICED, 40 * _hz, all)
	assert_int(_at(ev, SimEvent.Kind.ORDER_DONE, id)).is_greater(_at(ev, SimEvent.Kind.SERVICED, id))
	assert_int(_standing(id)).is_equal(0)
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(1)


func test_a_return_naming_another_pad_completes_at_launched_when_the_ship_leaves_first() -> void:
	var pad2: int = DockingTestKit.pad(_w, &"pad", 0, 0, 900.0)
	var id: int = _docked(_pad, 0.2)
	_w.step()
	var _d: Array[SimEvent] = _w.drain_events()
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, pad2))
	_w.step()
	_d = _w.drain_events()
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	var all: Array[SimEvent] = []
	var hit: Array[SimEvent] = []
	for _k: int in _hz:
		var ev: Array[SimEvent] = _pilot_step(1.0)
		all.append_array(ev)
		if _at(ev, SimEvent.Kind.LAUNCHED, id) >= 0:
			hit = ev
			break
	assert_int(_at(hit, SimEvent.Kind.ORDER_DONE, id)).is_greater(_at(hit, SimEvent.Kind.LAUNCHED, id))
	assert_int(_count(all, SimEvent.Kind.SERVICED, id)).is_equal(0)
	assert_int(_standing(id)).is_equal(0)


func test_a_return_issued_after_serviced_completes_at_launched() -> void:
	var id: int = _docked(_pad)
	var all: Array[SimEvent] = []
	assert_int(_until(id, SimEvent.Kind.SERVICED, 40 * _hz, all).size()).is_greater(0)
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	for _k: int in 2 * _hz:                                                    # no second SERVICED: nothing completes
		_w.step()
		all.append_array(_w.drain_events())
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	for _k: int in _hz:
		all.append_array(_pilot_step(1.0))
	assert_int(_count(all, SimEvent.Kind.LAUNCHED, id)).is_equal(1)
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(1)
	assert_int(_standing(id)).is_equal(0)


func test_on_an_open_pad_of_another_team_the_return_completes_only_at_launched() -> void:
	var relay: int = DockingTestKit.pad(_w, &"relay_station", EntityStore.NONE_U8, EntityStore.NONE_U8, 700.0)
	var id: int = DockingTestKit.direct(_w, &"hauler", 0, 0, DockingTestKit.far(_w))   # a capturer on an open pad (D14)
	DockingTestKit.dock(_w, id, relay)
	_w.store().fuel[EntityId.slot(id)] = DockingTestKit.ship_def(&"hauler").fuel_s * 0.5
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN))
	var all: Array[SimEvent] = []
	for _k: int in 3 * _hz:
		_w.step()
		all.append_array(_w.drain_events())
	assert_int(_count(all, SimEvent.Kind.SERVICED, id)).is_equal(0)
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	var hit: Array[SimEvent] = []
	for _k: int in _hz:
		hit = _pilot_step(1.0)
		all.append_array(hit)
		if _at(hit, SimEvent.Kind.LAUNCHED, id) >= 0:
			break
	assert_int(_at(hit, SimEvent.Kind.ORDER_DONE, id)).is_greater(_at(hit, SimEvent.Kind.LAUNCHED, id))
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(1)
	assert_int(_standing(id)).is_equal(0)


func test_without_the_orders_seam_nothing_is_completed() -> void:
	_w.economy().docking.orders = null
	var id: int = _docked(_pad)
	_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_w.step()
	var all: Array[SimEvent] = []
	assert_int(_until(id, SimEvent.Kind.SERVICED, 40 * _hz, all).size()).is_greater(0)
	assert_int(_count(all, SimEvent.Kind.ORDER_DONE, id)).is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)


# Event bytes of one tick (the test_docking_s4 encoding).
static func _bytes(events: Array[SimEvent]) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	for e: SimEvent in events:
		b.put_var([e.kind, e.tick, e.a, e.b, e.pos, e.value, e.team, e.extra])
	return b.data_array


func test_s4_round_trip_across_the_completion_is_byte_exact() -> void:
	var id: int = _docked(_pad, 0.85)
	_order(id, _patrol())
	_system_return(id)
	_w.step()
	var _d: Array[SimEvent] = _w.drain_events()
	var save: PackedByteArray = _w.serialize()
	var ref: Array[PackedByteArray] = []
	var done_at: int = -1
	for k: int in 30 * _hz:
		_w.step()
		var ev: Array[SimEvent] = _w.drain_events()
		ref.append(_bytes(ev))
		if done_at < 0 and _at(ev, SimEvent.Kind.ORDER_DONE, id) >= 0:
			done_at = k
	assert_int(done_at).override_failure_message("no completion after the save").is_greater(0)
	var r: SimWorld = SimWorld.deserialize(save, WorldTestKit.content(), null)
	assert_object(r).is_not_null()
	assert_bool(r.serialize() == save).is_true()
	assert_object(r.economy().docking.orders).is_same(r._control.orders)
	for k: int in ref.size():
		r.step()
		if _bytes(r.drain_events()) != ref[k]:
			fail("events differ from the original at +%d (completion at +%d)" % [k + 1, done_at + 1])
			return
	assert_bool(r.serialize() == _w.serialize()).is_true()
	assert_int(r.view().order_head(id).kind).is_equal(OrderSpec.Kind.PATROL)
