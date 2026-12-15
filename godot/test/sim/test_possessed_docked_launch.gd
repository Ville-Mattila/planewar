extends GdUnitTestSuite
## GD-62 (UX-66 finding; 02 s2.3, 05 s2.5 "Possess while DOCKED", R0 B.24 A-119, sim/docking D13): a Dart possessed while
## it is still DOCKED on its Shipyard launch pad (the step after production parks it; LaunchBay leaves a possessed ship for
## the pilot's own launch) launches on the pilot's thrust through Docking's thrust-hold rule: LAUNCHED (a ship, b pad) on
## the ceil(launch_hold_s x hz)-th tick of thrust >= launch_thrust_min, DOCKED and `link` cleared, launch_speed_mps along
## the pad normal, then it climbs. The Core pad (a service pad) takes the same path. A release while docked keeps the ship
## DOCKED under autopilot. The autopilot launch from the Shipyard is byte-for-byte what it was before GD-62 (trace hash).
## Start-kit world on the flat datum (EconomyTestKit), real production; numbers from the shipped defs.

const K := preload("res://test/unit/sim/economy_test_kit.gd")
const C := CommandResult.Code

## SHA-256 of `_autopilot_trace` measured on main before GD-62 (a3bf8ed). The autopilot launch from the Shipyard must not
## move: a change here is a regression of the produced-ship path, unless the Dart, Shipyard or flight_common defs moved (then
## re-measure on the parent commit and say so in the PR).
const AUTOPILOT_TRACE_SHA: String = "52f59523a8a89662c259413749c8f28cca5b51ce5c0e02a5fbca18eef2312def"

var _hz: int


func before_test() -> void:
	_hz = WorldTestKit.content().rules.tick_hz


func _common() -> FlightCommonDef:
	return WorldTestKit.content().flight_common


func _hold_ticks() -> int:
	return ceili(_common().launch_hold_s * float(_hz))


# The start-kit world (its kit SPAWNs drained) with one Dart produced and parked DOCKED on the Shipyard; the parking step's
# events are drained; `rally` != ZERO sets the Shipyard's rally point first. Returns [world, dart id, yard id].
func _parked(rally: Vector3 = Vector3.ZERO) -> Array:
	var w: SimWorld = K.solo_world()
	var _kit: Array[SimEvent] = K.run(w, 1)
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	if rally != Vector3.ZERO:
		assert_int(K.code(w, Command.set_rally(0, yard, rally))).is_equal(C.ACCEPTED)
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"dart"), 1))).is_equal(C.ACCEPTED)
	var id: int = 0
	for _i: int in 40 * _hz:
		for e: SimEvent in K.run(w, 1):
			if e.kind == SimEvent.Kind.SPAWN and w.store().kind[EntityId.slot(e.a)] == EntityStore.K_SHIP:
				id = e.a
		if id != 0:
			break
	assert_int(id).is_not_equal(0)
	assert_int(w.store().flags[EntityId.slot(id)] & EntityStore.F_DOCKED).is_equal(EntityStore.F_DOCKED)
	assert_int(w.store().link[EntityId.slot(id)]).is_equal(yard)
	return [w, id, yard]


# POSSESS on the parking step's successor (step 1, before LaunchBay's step 10): the ship stays on the pad.
func _possess(w: SimWorld, id: int) -> void:
	assert_int(K.code(w, Command.possess(0, id))).is_equal(C.ACCEPTED)
	var ev: Array[SimEvent] = K.run(w, 1)
	assert_int(K.count_kind(ev, SimEvent.Kind.LAUNCHED)).is_equal(0)
	assert_int(w.view().possessor(id)).is_equal(0)


# One step with PILOT_INPUT thrust `thrust` for player 0; returns the step's events.
func _pilot_step(w: SimWorld, thrust: float) -> Array[SimEvent]:
	var inp: PilotInput = PilotInput.new()
	inp.thrust = thrust
	var _r: CommandResult = w.apply_command(Command.pilot(0, w.tick() + 1, inp))
	w.step()
	return w.drain_events()


# Pilot steps of `thrust` until `id` LAUNCHES (at most `limit`); returns the 1-based step of LAUNCHED, 0 none; `all` collects.
func _thrust_until_launch(w: SimWorld, id: int, thrust: float, limit: int, all: Array[SimEvent]) -> int:
	for k: int in limit:
		for e: SimEvent in _pilot_step(w, thrust):
			all.append(e)
			if e.kind == SimEvent.Kind.LAUNCHED and e.a == id:
				return k + 1
	return 0


func _agl(w: SimWorld, id: int) -> float:
	var p: Vector3 = w.view().pos(id)
	return p.length() - Sphere.PLANET_RADIUS - w.view().terrain_height(p.normalized())


func _docked(w: SimWorld, id: int) -> bool:
	return (w.store().flags[EntityId.slot(id)] & EntityStore.F_DOCKED) != 0


func test_a_dart_possessed_on_its_shipyard_pad_launches_on_thrust_and_climbs() -> void:
	var a: Array = _parked()
	var w: SimWorld = a[0]
	var id: int = a[1]
	var yard: int = a[2]
	_possess(w, id)
	var s: int = EntityId.slot(id)
	var st: EntityStore = w.store()
	var agl0: float = _agl(w, id)
	var all: Array[SimEvent] = []
	var at: int = _thrust_until_launch(w, id, 1.0, 10 * _hz, all)
	assert_int(at).override_failure_message("never launched (UX-66)").is_equal(_hold_ticks())
	var launched: Array[SimEvent] = DockingTestKit.of_kind(all, SimEvent.Kind.LAUNCHED)
	assert_int(launched.size()).is_equal(1)
	if launched.is_empty():
		return
	assert_int(launched[0].b).is_equal(yard)                                     # a ship, b pad: the fields of the autopilot launch
	assert_int(launched[0].team).is_equal(st.team[s])
	assert_int(st.flags[s] & (EntityStore.F_DOCKED | EntityStore.F_LANDED)).is_equal(0)
	assert_int(st.link[s]).is_equal(0)                                           # A-87
	assert_float(st.timer_b[s]).is_equal(0.0)
	assert_float(st.vel[s].dot(st.up[EntityId.slot(yard)])).is_equal_approx(_common().launch_speed_mps, 0.001)
	assert_int(w.view().possessor(id)).is_equal(0)                               # still possessed by player 0
	assert_int(DockingTestKit.of_kind(all, SimEvent.Kind.SERVICED).size()).is_equal(0)   # a launch pad never serves
	var after: Array[SimEvent] = []
	for _i: int in 3 * _hz:
		after.append_array(_pilot_step(w, 1.0))
	assert_float(_agl(w, id) - agl0).is_greater(20.0)                            # 02 s2.3: airborne > 20 m AGL within ~3 s
	assert_float(w.view().hp01(id)).is_equal(1.0)                                # not rammed by its own Shipyard
	assert_int(DockingTestKit.of_kind(after, SimEvent.Kind.LAUNCHED).size()).is_equal(0)
	assert_int(DockingTestKit.of_kind(after, SimEvent.Kind.DOCKED).size()).is_equal(0)


func test_thrust_below_the_minimum_keeps_it_on_the_shipyard_pad() -> void:
	var a: Array = _parked()
	var w: SimWorld = a[0]
	var id: int = a[1]
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, _common().launch_thrust_min - 0.01, 3 * _hz, all)).is_equal(0)
	assert_bool(_docked(w, id)).is_true()
	assert_float(w.store().timer_b[EntityId.slot(id)]).is_equal(0.0)


func test_a_hold_broken_on_the_shipyard_pad_restarts() -> void:
	var a: Array = _parked()
	var w: SimWorld = a[0]
	var id: int = a[1]
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 1.0, _hold_ticks() - 1, all)).is_equal(0)
	assert_int(_thrust_until_launch(w, id, 0.0, 1, all)).is_equal(0)
	assert_float(w.store().timer_b[EntityId.slot(id)]).is_equal(0.0)
	assert_int(_thrust_until_launch(w, id, 1.0, 10 * _hz, all)).is_equal(_hold_ticks())


# The Core pad is a service pad: the same hold, the same LAUNCHED (b = the Core).
func test_a_dart_possessed_on_the_core_pad_launches_on_thrust() -> void:
	var w: SimWorld = WorldTestKit.world()
	var core: int = DockingTestKit.pad(w, &"core", 0, 0, 300.0)
	var id: int = DockingTestKit.ship_over(w, &"dart", 0, 0, core, DockingTestKit.HIGH)
	DockingTestKit.dock(w, id, core)
	var _d: Array[SimEvent] = w.drain_events()
	assert_bool(DockingTestKit.possess(w, id)).is_true()
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 1.0, 10 * _hz, all)).is_equal(_hold_ticks())
	var launched: Array[SimEvent] = DockingTestKit.of_kind(all, SimEvent.Kind.LAUNCHED)
	assert_int(launched.size()).is_equal(1)
	if launched.is_empty():
		return
	assert_int(launched[0].b).is_equal(core)
	assert_bool(_docked(w, id)).is_false()


# 05 s2.5 "Release or disconnect while DOCKED": the ship stays DOCKED (no LAUNCHED on the release, none after it while the
# autopilot drives no thrust); control back to AUTO.
func test_release_while_docked_on_the_shipyard_keeps_it_docked() -> void:
	var a: Array = _parked()
	var w: SimWorld = a[0]
	var id: int = a[1]
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 0.0, 5, all)).is_equal(0)
	assert_int(K.code(w, Command.release(0))).is_equal(C.ACCEPTED)
	var ev: Array[SimEvent] = K.run(w, 1)
	assert_int(K.count_kind(ev, SimEvent.Kind.RELEASED)).is_equal(1)
	ev.append_array(K.run(w, 3 * _hz))
	assert_int(K.count_kind(ev, SimEvent.Kind.LAUNCHED)).is_equal(0)
	assert_bool(_docked(w, id)).is_true()
	assert_int(w.view().possessor(id)).is_equal(-1)
	assert_int(w.store().control_state[EntityId.slot(id)]).is_equal(ControlMachine.State.AUTO)
	assert_vector(w.store().vel[EntityId.slot(id)]).is_equal(Vector3.ZERO)


# R0 A-189 (AI-32): the same release with the shipped Dart brain driving (AiDriver, DartKit; release overlay included). The
# Shipyard is a launch_pad structure, not a service pad: DockedMode.leaves is true at once, so the ship is LAUNCHED within
# launch_hold_s plus one think (the brain holds full thrust, D13), takes no rally MOVE, and the socket is free.
func test_release_while_docked_on_the_shipyard_relaunches_under_the_dart_brain() -> void:
	var w: SimWorld = DartKit.world(62)
	var _drv: AiDriver = DartKit.driver(w)
	var at: Vector3 = Vector3(DartKit.R, 0.0, 0.0)
	var yard: int = DartKit.spawn(w, &"shipyard", 0, at, Vector3.ZERO, DartKit.heading(at, Vector3(0, 1, 0)))
	var up: Vector3 = w.view().pos(yard).normalized()
	var id: int = DartKit.spawn(w, &"dart", 0, w.view().pos(yard) + up * DartKit.ship(&"dart").bounding_radius, Vector3.ZERO, up)
	w.economy().production.launch.dock(EntityId.slot(id), EntityId.slot(yard))
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 0.0, 5, all)).is_equal(0)
	var agl0: float = _agl(w, id)
	assert_int(K.code(w, Command.release(0))).is_equal(C.ACCEPTED)
	var ev: Array[SimEvent] = K.run(w, 1)
	assert_int(K.count_kind(ev, SimEvent.Kind.RELEASED)).is_equal(1)
	var think: int = maxi(1, DartKit.params().think_ticks)
	var budget: int = _hold_ticks() + think + 1
	ev.append_array(K.run(w, budget))
	assert_int(K.count_kind(ev, SimEvent.Kind.LAUNCHED)).override_failure_message("not relaunched within the hold plus one think").is_equal(1)
	assert_bool(_docked(w, id)).is_false()
	assert_int(w.view().link(id)).is_equal(0)             # the socket is free for the next ship
	assert_float(_agl(w, id)).is_greater(agl0)            # and it is climbing
	assert_int(w.store().control_state[EntityId.slot(id)]).is_equal(ControlMachine.State.AUTO)
	assert_object(w.view().order_head(id)).is_null()      # no rally MOVE


# R0 A-189 (production P8): a ship that leaves by its pilot's own launch takes no rally MOVE; its saved queue is untouched
# and after release it is AUTO (the produced Dart had no order).
func test_a_pilot_launch_from_a_shipyard_with_a_rally_point_takes_no_rally_move() -> void:
	var a: Array = _parked(WorldTestKit.at(300.0, 900.0))
	var w: SimWorld = a[0]
	var id: int = a[1]
	var yard: int = a[2]
	assert_bool(w.economy().production.launch.has_rally(EntityId.slot(yard))).is_true()
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 1.0, 10 * _hz, all)).is_equal(_hold_ticks())
	for _i: int in _hz:
		all.append_array(_pilot_step(w, 1.0))
	assert_int(DockingTestKit.of_kind(all, SimEvent.Kind.LAUNCHED).size()).is_equal(1)
	assert_object(w.view().order_head(id)).is_null()
	for e: SimEvent in all:
		var order_ev: bool = e.kind == SimEvent.Kind.ORDER_DONE or e.kind == SimEvent.Kind.ORDER_FAILED
		assert_bool(order_ev and e.a == id).override_failure_message("order event for the pilot-launched ship").is_false()
	assert_int(K.code(w, Command.release(0))).is_equal(C.ACCEPTED)
	var ev: Array[SimEvent] = K.run(w, 1)
	assert_int(K.count_kind(ev, SimEvent.Kind.RELEASED)).is_equal(1)
	assert_int(w.store().control_state[EntityId.slot(id)]).is_equal(ControlMachine.State.AUTO)
	assert_object(w.view().order_head(id)).is_null()


# The pilot launch is deterministic: a save mid-hold reloads byte-exact and launches on the same tick as the original.
func test_save_mid_hold_on_the_shipyard_reloads_exact_and_launches_on_the_same_tick() -> void:
	var a: Array = _parked()
	var w: SimWorld = a[0]
	var id: int = a[1]
	_possess(w, id)
	var all: Array[SimEvent] = []
	assert_int(_thrust_until_launch(w, id, 1.0, 4, all)).is_equal(0)
	var bytes: PackedByteArray = w.serialize()
	var r: SimWorld = SimWorld.deserialize(bytes, WorldTestKit.content(), null)
	assert_object(r).is_not_null()
	assert_bool(r.serialize() == bytes).is_true()
	var at_w: int = 0
	var at_r: int = 0
	for k: int in 2 * _hold_ticks():
		var ea: Array[SimEvent] = _pilot_step(w, 1.0)
		var eb: Array[SimEvent] = _pilot_step(r, 1.0)
		assert_int(ea.size()).is_equal(eb.size())
		if at_w == 0 and not DockingTestKit.of_kind(ea, SimEvent.Kind.LAUNCHED).is_empty():
			at_w = k + 1
		if at_r == 0 and not DockingTestKit.of_kind(eb, SimEvent.Kind.LAUNCHED).is_empty():
			at_r = k + 1
		assert_bool(r.serialize() == w.serialize()).override_failure_message("differs %d ticks after the save" % (k + 1)).is_true()
	assert_int(at_w).is_equal(_hold_ticks() - 4)
	assert_int(at_r).is_equal(at_w)


# The autopilot path: production parks the Dart, LaunchBay launches it the next step, it rises at launch_speed_mps
# (no hook: no thrust). Trace = every event and the Dart's flags / pos / vel / fwd for 3 s from the parking step.
func _autopilot_trace() -> String:
	var w: SimWorld = K.solo_world()
	var _kit: Array[SimEvent] = K.run(w, 1)
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"dart"), 1))).is_equal(C.ACCEPTED)
	var lines: PackedStringArray = PackedStringArray()
	var s: int = -1
	var n: int = 0
	for _i: int in 40 * _hz:
		for e: SimEvent in K.run(w, 1):
			if e.kind == SimEvent.Kind.SPAWN and w.store().kind[EntityId.slot(e.a)] == EntityStore.K_SHIP:
				s = EntityId.slot(e.a)
			if s >= 0:
				var _a: bool = lines.push_back("e %d %d %d %d %s %s" % [e.tick, e.kind, e.a, e.b, var_to_str(e.pos), e.extra.hex_encode()])
		if s >= 0:
			var st: EntityStore = w.store()
			var _b: bool = lines.push_back("s %d %d %d %s %s %s %s" % [w.tick(), st.flags[s], st.link[s], var_to_str(st.pos[s]),
				var_to_str(st.vel[s]), var_to_str(st.fwd[s]), var_to_str(st.timer_b[s])])
			n += 1
			if n > 3 * _hz:
				break
	assert_int(n).is_greater(3 * _hz)
	return "\n".join(lines)


func test_the_autopilot_shipyard_launch_is_unchanged() -> void:
	var trace: String = _autopilot_trace()
	assert_bool(trace.contains("e ")).is_true()
	var sha: String = trace.sha256_text()
	print("GD-62 autopilot launch trace sha256: ", sha)
	assert_str(_autopilot_trace().sha256_text()).is_equal(sha)                   # deterministic
	assert_str(sha).is_equal(AUTOPILOT_TRACE_SHA)
