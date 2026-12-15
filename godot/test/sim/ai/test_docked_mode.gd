extends GdUnitTestSuite
## AI-45 acceptance (05 s6.2 / s2.5 row 3, R0 B.24 A-119): the DOCKED mode of the ship brains against the real Docking
## (no LandingWorld). Docked brain ships tag DOCKED and drive nothing; they leave on SERVICED, or on a service pause
## (ALERT WAITING_FOR_ICE) with fuel01 >= landing.auto_launch_fuel01; LAUNCH drives thrust 1.0 along the pad normal and
## the sim's hold launches them; the Bomber leaves only on an order. SC-17 possess_while_docked_and_launch and SC-18
## disconnect_while_docked (05 s16 table) run here. BUG-7 (R0 B.34 A-167): Docking completes the RETURN head at SERVICED /
## LAUNCHED, so the ship resumes the order behind it (or AUTO) and does not re-land.

var _w: SimWorld
var _d: AiDriver
var _hz: int
var _pad: int
var _log: Array[SimEvent] = []


func before_test() -> void:
	_w = Ai14Kit.world(11)
	_d = Ai14Kit.driver(_w, false)
	_hz = Ai14Kit.content().rules.tick_hz
	_pad = DockingTestKit.pad(_w, &"pad", 0, 0)
	_w._players.team_ice[0] = 100000
	_w._players.team_ore[0] = 100000
	_log.clear()


# A ship `def` of player `owner` docked on `_pad` with fuel01 `fuel`.
func _docked(def: StringName, fuel: float, owner: int = 0) -> int:
	var id: int = DockingTestKit.ship_over(_w, def, owner, 0, _pad, DockingTestKit.HIGH)
	DockingTestKit.dock(_w, id, _pad)
	_w.store().fuel[EntityId.slot(id)] = DockingTestKit.ship_def(def).fuel_s * fuel
	return id


# Steps up to n ticks collecting events, stopping at the first match; returns its 1-based step of `kind` for `id` (0: none).
func _run(id: int, n: int, kind: SimEvent.Kind = SimEvent.Kind.LAUNCHED) -> int:
	var at: int = 0
	for k: int in n:
		_w.step()
		for e: SimEvent in _w.drain_events():
			_log.append(e)
			if e.kind == kind and (e.a == id or e.kind == SimEvent.Kind.ALERT and e.b == id) and at == 0:
				at = k + 1
		if at > 0:
			break
	return at


func _docked_flag(id: int) -> bool:
	return _w.view().dock_state(id) == 2


func _count(kind: SimEvent.Kind, id: int) -> int:
	var n: int = 0
	for e: SimEvent in _log:
		n += 1 if e.kind == kind and e.a == id else 0
	return n


func test_the_def_value_is_the_02_s2_3_fifty_percent() -> void:
	var c: ContentSet = Ai14Kit.content()
	for def: StringName in [&"dart", &"lancer", &"scout"]:
		var p: DartParams = DartParams.from_content(Ai14Kit.ap(def), Ai14Kit.ship(def), c)
		assert_float(p.auto_launch_fuel01).override_failure_message(str(def)).is_equal(0.5)
	var bp: DartParams = DartParams.from_content(Ai14Kit.ap(&"bomber"), Ai14Kit.ship(&"bomber"), c)
	assert_float(bp.auto_launch_fuel01).is_less(0.0)


func test_a_full_service_launches_after_serviced_and_tags_docked_until_then() -> void:
	var id: int = _docked(&"dart", 0.4)
	var serviced: int = _run(id, 30 * _hz, SimEvent.Kind.SERVICED)
	assert_int(serviced).is_greater(0)
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).override_failure_message("launched before SERVICED").is_equal(0)
	var launched: int = _run(id, 3 * _hz)
	assert_int(launched).is_greater(0)
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)
	assert_float(_w.view().fuel01(id)).is_greater(0.9)                     # the whole service was taken (a few ticks of burn)


func test_no_launch_before_serviced_while_the_pool_is_fed() -> void:
	var id: int = _docked(&"dart", 0.1)
	var tags: Dictionary = {}
	for k: int in 6 * _hz:
		_w.step()
		_log.append_array(_w.drain_events())
		tags[_w.view().ai_tag(id)] = true
	assert_bool(_docked_flag(id)).is_true()
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(0)
	assert_bool(tags.has(AiTag.Tag.DOCKED)).is_true()
	assert_bool(tags.has(AiTag.Tag.LAUNCH)).is_false()


func test_a_paused_ice_service_launches_at_half_fuel_and_not_before() -> void:
	_w._players.team_ice[0] = 0
	var low: int = _docked(&"dart", 0.3)
	var alert: int = _run(low, 4 * _hz, SimEvent.Kind.ALERT)
	assert_int(alert).is_greater(0)
	assert_int(_run(low, 20 * _hz)).override_failure_message("launched below auto_launch_fuel01").is_equal(0)
	assert_bool(_docked_flag(low)).is_true()
	assert_int(_w.view().ai_tag(low)).is_equal(AiTag.Tag.DOCKED)
	_w._players.team_ice[0] = 0
	var id2: int = _docked_second(0.5)
	assert_int(_run(id2, 4 * _hz, SimEvent.Kind.ALERT)).is_greater(0)
	var at: int = _run(id2, 3 * _hz)
	assert_int(at).override_failure_message("a paused service at 50 % fuel must launch").is_greater(0)
	assert_float(_w.view().fuel01(id2)).is_greater_equal(0.5)
	assert_int(_count(SimEvent.Kind.SERVICED, id2)).is_equal(0)


# A second ship on a second pad (the first pad is occupied).
func _docked_second(fuel: float) -> int:
	var pad2: int = DockingTestKit.pad(_w, &"pad", 0, 0, 900.0)
	var id: int = DockingTestKit.ship_over(_w, &"dart", 0, 0, pad2, DockingTestKit.HIGH)
	DockingTestKit.dock(_w, id, pad2)
	_w.store().fuel[EntityId.slot(id)] = DockingTestKit.ship_def(&"dart").fuel_s * fuel
	return id


func test_lancer_and_scout_leave_on_serviced() -> void:
	for def: StringName in [&"lancer", &"scout"]:
		var id: int = _docked(def, 0.6)
		assert_int(_run(id, 40 * _hz, SimEvent.Kind.SERVICED)).override_failure_message(str(def)).is_greater(0)
		assert_int(_run(id, 3 * _hz)).override_failure_message(str(def)).is_greater(0)
		assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)
		DockingTestKit.clear(_w, id)


func test_the_bomber_stays_docked_through_a_full_service_until_an_order_arrives() -> void:
	var id: int = _docked(&"bomber", 0.5)
	assert_int(_run(id, 40 * _hz, SimEvent.Kind.SERVICED)).is_greater(0)
	assert_int(_run(id, 10 * _hz)).is_equal(0)
	assert_bool(_docked_flag(id)).is_true()
	assert_int(_w.view().ai_tag(id)).is_equal(AiTag.Tag.DOCKED)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE, 0, DartKit.above(_w, Vector3(1, 0.4, 0), 500.0), 0)
	var _r: CommandResult = _w.apply_command(Command.order(0, PackedInt32Array([id]), spec))
	assert_int(_run(id, 4 * _hz)).override_failure_message("a Bomber with an order must launch").is_greater(0)


func test_sc17_possess_while_docked_and_launch() -> void:
	var id: int = _docked(&"dart", 0.5)
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	var inp: PilotInput = PilotInput.new()
	inp.thrust = 1.0
	var at: int = 0
	for k: int in _hz / 2 + 1:
		var _c: CommandResult = _w.apply_command(Command.pilot(0, _w.tick() + 1, inp))
		_w.step()
		for e: SimEvent in _w.drain_events():
			_log.append(e)
			at = k + 1 if e.kind == SimEvent.Kind.LAUNCHED and e.a == id and at == 0 else at
	assert_int(at).override_failure_message("thrust 1.0 for 0.5 s must launch").is_greater(0)
	assert_bool(_docked_flag(id)).is_false()
	var fuel: float = _w.view().fuel01(id)
	assert_float(fuel).is_greater_equal(0.5)
	assert_float(fuel).is_less(1.0)                                           # service aborted, partial fuel kept
	assert_int(_count(SimEvent.Kind.SERVICED, id)).is_equal(0)


func test_sc18_disconnect_while_docked() -> void:
	var pad1: int = DockingTestKit.pad(_w, &"pad", 1, 1, 1800.0)
	_w._players.team_ice[1] = 100000
	_w._players.team_ore[1] = 100000
	var id: int = DockingTestKit.ship_over(_w, &"dart", 1, 1, pad1, DockingTestKit.HIGH)
	DockingTestKit.dock(_w, id, pad1)
	_w.store().fuel[EntityId.slot(id)] = DockingTestKit.ship_def(&"dart").fuel_s * 0.3
	assert_bool(DockingTestKit.possess(_w, id, 1)).is_true()
	DockingTestKit.step_piloted(_w, 1)
	_log.append_array(_w.drain_events())
	_w.remove_player(1)
	_w.step()
	var released: Array[SimEvent] = DockingTestKit.of_kind(_w.drain_events(), SimEvent.Kind.RELEASED)
	assert_int(released.size()).is_equal(1)
	assert_int(released[0].extra[0]).is_equal(ControlMachine.ReleaseReason.DISCONNECT)
	assert_bool(_docked_flag(id)).is_true()
	assert_int(_run(id, 40 * _hz, SimEvent.Kind.SERVICED)).override_failure_message("service not completed").is_greater(0)
	assert_int(_run(id, 3 * _hz)).override_failure_message("did not relaunch").is_greater(0)
	var tag: int = 0
	for _k: int in 60 * _hz:
		_w.step()
		_log.append_array(_w.drain_events())
		tag = _w.view().ai_tag(id)
		if tag == AiTag.Tag.PATROL:
			break
	assert_int(tag).is_equal(AiTag.Tag.PATROL)


func test_launch_mode_holds_on_the_pad_until_the_sim_hold_passes() -> void:
	var id: int = _docked(&"dart", 0.99)
	var launch_ticks: int = 0
	for _k: int in 4 * _hz:
		_w.step()
		_log.append_array(_w.drain_events())
		launch_ticks += 1 if _docked_flag(id) and _w.view().ai_tag(id) == AiTag.Tag.LAUNCH else 0
	assert_int(launch_ticks).override_failure_message("LAUNCH never held while docked").is_greater(0)
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)


func test_possess_and_release_mid_pause_still_launches_at_half_fuel() -> void:
	_w._players.team_ice[0] = 0
	var id: int = _docked(&"dart", 0.55)
	assert_int(_run(id, 4 * _hz, SimEvent.Kind.ALERT)).is_greater(0)
	assert_bool(DockingTestKit.possess(_w, id, 0)).is_true()
	for _k: int in _hz:
		DockingTestKit.step_piloted(_w, 0)
	var _r: CommandResult = _w.apply_command(Command.release(0))
	assert_int(_run(id, 6 * _hz)).override_failure_message("the pause memory was wiped by possess / release").is_greater(0)
	assert_int(_count(SimEvent.Kind.SERVICED, id)).is_equal(0)


func test_launch_timing_and_thrust_along_the_pad_normal() -> void:
	var id: int = _docked(&"dart", 0.99)
	var first: int = -1
	var launched: int = -1
	var worst: float = 1.0
	var n: Vector3 = _w.store().up[EntityId.slot(_pad)]
	for k: int in 6 * _hz:
		_w.step()
		for e: SimEvent in _w.drain_events():
			launched = k if e.kind == SimEvent.Kind.LAUNCHED and e.a == id and launched < 0 else launched
		if first < 0 and _docked_flag(id) and _w.view().ai_tag(id) == AiTag.Tag.LAUNCH:
			first = k
		if first >= 0 and _docked_flag(id):
			worst = minf(worst, _w.store().fwd[EntityId.slot(id)].dot(n))
	var hold: int = ceili(Def.num(DockingTestKit.common().raw.get("launch_hold_s", 0.0)) * float(_hz))
	assert_int(first).is_greater_equal(0)
	assert_int(launched - first).is_less_equal(hold + 1)
	var min_thrust: float = Def.num(DockingTestKit.common().raw.get("launch_thrust_min", 0.0))
	assert_float(worst).is_greater(min_thrust)   # the nose stays on the pad normal, so the commanded thrust stays above the sim's minimum


# --- BUG-7 (R0 B.34 A-167): Docking completes the RETURN head; the brains resume what follows it -------------------

func _patrol_spec() -> OrderSpec:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.PATROL)
	spec.points = PackedVector3Array([DartKit.above(_w, Vector3(1, 0.3, 0), 600.0), DartKit.above(_w, Vector3(1, -0.3, 0), 600.0)])
	return spec


func _player_order(id: int, spec: OrderSpec) -> void:
	assert_int(_w.apply_command(Command.order(0, PackedInt32Array([id]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)


# The RTB rule's system RETURN (FLAG_PREPEND, issuer -1), through the sink the brains use (TA-59).
func _system_return(id: int) -> void:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.RETURN, 0, Vector3.ZERO, OrderSpec.FLAG_PREPEND)
	assert_int(_w._sink.submit(Command.order(0, PackedInt32Array([id]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)


func _returns_done(id: int) -> int:
	var n: int = 0
	for e: SimEvent in _log:
		n += 1 if e.kind == SimEvent.Kind.ORDER_DONE and e.a == id and roundi(e.value) == OrderSpec.Kind.RETURN else 0
	return n


# Tick of the first logged event `kind` for `id`, -1 none.
func _first(kind: SimEvent.Kind, id: int) -> int:
	for e: SimEvent in _log:
		if e.kind == kind and e.a == id:
			return e.tick
	return -1


func _steps(n: int) -> void:
	for _k: int in n:
		_w.step()
		_log.append_array(_w.drain_events())


func _head_kind(id: int) -> int:
	return _w.view().order_head(id).kind if _w.view().order_head(id) != null else -1


func test_bug7_a_dart_home_on_a_system_return_launches_once_and_resumes_its_patrol() -> void:
	var id: int = _docked(&"dart", 0.6)
	_player_order(id, _patrol_spec())
	_system_return(id)
	_steps(120 * _hz)
	var serviced: int = _first(SimEvent.Kind.SERVICED, id)
	assert_int(serviced).override_failure_message("no SERVICED").is_greater(0)
	assert_int(_returns_done(id)).is_equal(1)
	assert_int(_first(SimEvent.Kind.ORDER_DONE, id)).is_equal(serviced)          # the SERVICED tick
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)
	assert_int(_first(SimEvent.Kind.LAUNCHED, id)).is_greater(serviced)
	assert_int(_count(SimEvent.Kind.DOCKED, id)).override_failure_message("re-landed").is_equal(0)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.ORDERED)
	assert_int(_w.view().ai_tag(id)).is_equal(AiTag.Tag.PATROL)


func test_bug7_a_dart_whose_only_order_is_return_goes_auto_and_patrols_above_the_climb_height() -> void:
	var id: int = _docked(&"dart", 0.6)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_steps(1)
	var p: DartParams = DartParams.from_content(Ai14Kit.ap(&"dart"), Ai14Kit.ship(&"dart"), Ai14Kit.content())
	var pad_r: float = _w.view().pos(_pad).length()
	var agl_at_patrol: float = -1.0
	for _k: int in 60 * _hz:
		_steps(1)
		if _count(SimEvent.Kind.LAUNCHED, id) > 0 and _w.view().ai_tag(id) == AiTag.Tag.PATROL:
			agl_at_patrol = _w.view().pos(id).length() - pad_r
			break
	assert_int(_returns_done(id)).is_equal(1)
	assert_int(_w.view().control_state(id)).is_equal(ControlMachine.State.AUTO)
	assert_int(_head_kind(id)).is_equal(-1)
	assert_float(agl_at_patrol).override_failure_message("never tagged PATROL after the launch").is_greater_equal(p.launch_climb_agl)
	_steps(30 * _hz)
	assert_int(_count(SimEvent.Kind.DOCKED, id)).is_equal(0)
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)


func test_bug7_a_bomber_with_an_attack_queued_behind_its_return_launches_on_it_after_serviced() -> void:
	var id: int = _docked(&"bomber", 0.5)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	var tgt: Vector3 = DartKit.above(_w, Vector3(1, 0.35, 0), 0.0)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.ATTACK, 0, tgt, OrderSpec.FLAG_QUEUE))
	_steps(1)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.RETURN)
	var launched: int = -1
	for _k: int in 60 * _hz:
		_steps(1)
		if _count(SimEvent.Kind.LAUNCHED, id) > 0:
			launched = _first(SimEvent.Kind.LAUNCHED, id)
			break
	var serviced: int = _first(SimEvent.Kind.SERVICED, id)
	assert_int(serviced).override_failure_message("no SERVICED").is_greater(0)
	assert_int(launched).override_failure_message("the Bomber never left on its ATTACK").is_greater(serviced)
	assert_int(_returns_done(id)).is_equal(1)
	assert_int(_first(SimEvent.Kind.ORDER_DONE, id)).is_equal(serviced)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.ATTACK)


func test_bug7_the_bomber_leaves_on_any_order_head_and_a_return_waits_for_the_service() -> void:
	var id: int = _docked(&"bomber", 0.5)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))
	_steps(1)
	assert_bool(DockedMode.leaves(id, EntityId.slot(id), _w.view(), _d.state, true, -1.0)).override_failure_message("RETURN before service").is_false()
	assert_int(_run(id, 40 * _hz, SimEvent.Kind.SERVICED)).is_greater(0)
	assert_int(_head_kind(id)).is_equal(-1)                                       # completed by Docking
	assert_bool(DockedMode.leaves(id, EntityId.slot(id), _w.view(), _d.state, true, -1.0)).is_false()   # no head: stays (AUTO = DOCKED)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.RETURN, _pad))                 # a RETURN after SERVICED, the service full
	_steps(1)
	assert_bool(DockedMode.leaves(id, EntityId.slot(id), _w.view(), _d.state, true, -1.0)).is_true()
	assert_int(_run(id, 4 * _hz)).override_failure_message("the order head did not launch it").is_greater(0)
	assert_int(_returns_done(id)).is_equal(2)                                     # the second one at LAUNCHED


func test_bug7_a_bomber_with_a_head_of_another_kind_leaves_at_once_unserviced() -> void:
	var id: int = _docked(&"bomber", 0.5)
	_player_order(id, OrderSpec.make(OrderSpec.Kind.MOVE, 0, DartKit.above(_w, Vector3(1, 0.4, 0), 500.0)))
	_steps(1)
	assert_float(_w.view().service_progress(id).x).is_less(1.0)                    # the service is unfinished
	assert_bool(DockedMode.leaves(id, EntityId.slot(id), _w.view(), _d.state, true, -1.0)).is_true()
	assert_int(_run(id, 4 * _hz)).override_failure_message("a non-RETURN head must leave at once").is_greater(0)
	assert_int(_count(SimEvent.Kind.SERVICED, id)).is_equal(0)


func test_bug7_a_paused_fuel_exit_completes_the_return_at_launched_and_does_not_reland() -> void:
	_w._players.team_ore[0] = 0
	var id: int = _docked(&"dart", 0.6)
	_w.store().hp[EntityId.slot(id)] = float(Ai14Kit.ship(&"dart").hp) * (1.0 + Def.num((Ai14Kit.ap(&"dart")["rtb"] as Dictionary)["hp01"])) * 0.5
	_player_order(id, _patrol_spec())
	_system_return(id)
	var launched: int = -1
	for _k: int in 20 * _hz:
		_steps(1)
		if _count(SimEvent.Kind.LAUNCHED, id) > 0:
			launched = _first(SimEvent.Kind.LAUNCHED, id)
			break
	assert_int(launched).override_failure_message("the paused-fuel exit did not launch").is_greater(0)
	assert_int(_count(SimEvent.Kind.SERVICED, id)).is_equal(0)
	assert_int(_returns_done(id)).is_equal(1)
	assert_int(_first(SimEvent.Kind.ORDER_DONE, id)).is_equal(launched)
	_steps(60 * _hz)
	assert_int(_count(SimEvent.Kind.DOCKED, id)).override_failure_message("re-landed for the completed RETURN").is_equal(0)
	assert_int(_returns_done(id)).is_equal(1)
	assert_int(_head_kind(id)).is_equal(OrderSpec.Kind.PATROL)


# R0 B.34 "Not ruled here": a paused-fuel launch below rtb.hp01 returns to the same empty pool (A-119 as decided). Recorded:
# the RTB rule sends a new system RETURN after the launch, so every later DOCKED belongs to a new order, and each RETURN
# is completed at its own LAUNCHED (measured 2026-11-30: LAUNCHED + ORDER_DONE at +58, DOCKED at +1703, again at +1718).
func test_bug7_below_rtb_hp_each_relanding_is_a_new_return_completed_at_its_launch() -> void:
	_w._players.team_ore[0] = 0
	var id: int = _docked(&"dart", 0.6)
	_w.store().hp[EntityId.slot(id)] = float(Ai14Kit.ship(&"dart").hp) * Def.num((Ai14Kit.ap(&"dart")["rtb"] as Dictionary)["hp01"]) * 0.75
	_player_order(id, _patrol_spec())
	_system_return(id)
	_steps(60 * _hz)
	var launches: PackedInt32Array = PackedInt32Array()
	var dones: PackedInt32Array = PackedInt32Array()
	for e: SimEvent in _log:
		if e.a == id and e.kind == SimEvent.Kind.LAUNCHED:
			var _a: bool = launches.push_back(e.tick)
		elif e.a == id and e.kind == SimEvent.Kind.ORDER_DONE and roundi(e.value) == OrderSpec.Kind.RETURN:
			var _b: bool = dones.push_back(e.tick)
	assert_int(launches.size()).is_greater(0)
	assert_array(Array(dones)).is_equal(Array(launches))                     # one RETURN completed at each launch, none else
	assert_int(_count(SimEvent.Kind.DOCKED, id)).is_less(dones.size())        # every re-landing came on a newer RETURN
	assert_int(_count(SimEvent.Kind.SERVICED, id)).is_equal(0)


# --- AI-15: the Hauler runs DockedMode on a service pad (R0 B.24 A-119), never on a foreign one -------------------------

# The same world with the SHIPPED defs and a driver whose Hauler class runs HaulerBrain (Ai14Kit's fixtures have none).
func _hauler_world() -> void:
	_w = Ai15Kit.world(11)
	_d = Ai15Kit.driver(_w)
	_pad = DockingTestKit.pad(_w, &"pad", 0, 0)
	_w._players.team_ice[0] = 100000
	_w._players.team_ore[0] = 100000


func test_the_hauler_value_is_the_02_s2_3_fifty_percent_and_it_hears_the_pause() -> void:
	var p: DartParams = DartParams.from_content(Ai15Kit.ap(&"hauler"), Ai15Kit.ship(&"hauler"), Ai15Kit.content())
	assert_float(p.auto_launch_fuel01).is_equal(0.5)
	_hauler_world()
	assert_bool(Ai15Kit.brain_of(_d).hears_service_pause()).is_true()


func test_the_hauler_tags_docked_through_a_full_service_then_launches_once_along_the_pad_normal() -> void:
	_hauler_world()
	var id: int = _docked(&"hauler", 0.4)
	var tags: Dictionary = {}
	var serviced: int = 0
	var worst: float = 1.0
	var n: Vector3 = _w.store().up[EntityId.slot(_pad)]
	for k: int in 40 * _hz:
		_w.step()
		for e: SimEvent in _w.drain_events():
			_log.append(e)
			serviced = k + 1 if e.kind == SimEvent.Kind.SERVICED and e.a == id and serviced == 0 else serviced
		if serviced == 0:
			tags[_w.view().ai_tag(id)] = true
			assert_int(_count(SimEvent.Kind.LAUNCHED, id)).override_failure_message("launched before SERVICED").is_equal(0)
		if _docked_flag(id) and _w.view().ai_tag(id) == AiTag.Tag.LAUNCH:
			worst = minf(worst, _w.store().fwd[EntityId.slot(id)].dot(n))
		if _count(SimEvent.Kind.LAUNCHED, id) > 0:
			break
	assert_int(serviced).is_greater(0)
	assert_bool(tags.has(AiTag.Tag.DOCKED)).is_true()
	assert_bool(tags.has(AiTag.Tag.LAUNCH)).is_false()
	assert_int(_count(SimEvent.Kind.LAUNCHED, id)).is_equal(1)
	assert_float(worst).is_greater(0.9)   # LAUNCH held the nose on the pad normal (thrust 1.0 along basis(link).y)


func test_a_paused_ice_service_launches_the_hauler_at_half_fuel_and_not_before() -> void:
	_hauler_world()
	_w._players.team_ice[0] = 0
	var low: int = _docked(&"hauler", 0.3)
	assert_int(_run(low, 4 * _hz, SimEvent.Kind.ALERT)).is_greater(0)
	assert_int(_run(low, 20 * _hz)).override_failure_message("launched below auto_launch_fuel01").is_equal(0)
	assert_int(_w.view().ai_tag(low)).is_equal(AiTag.Tag.DOCKED)
	var pad2: int = DockingTestKit.pad(_w, &"pad", 0, 0, 900.0)
	var id2: int = DockingTestKit.ship_over(_w, &"hauler", 0, 0, pad2, DockingTestKit.HIGH)
	DockingTestKit.dock(_w, id2, pad2)
	_w.store().fuel[EntityId.slot(id2)] = DockingTestKit.ship_def(&"hauler").fuel_s * 0.5
	assert_int(_run(id2, 4 * _hz, SimEvent.Kind.ALERT)).is_greater(0)
	assert_int(_run(id2, 3 * _hz)).override_failure_message("a paused service at 50 % fuel must launch").is_greater(0)
	assert_int(_count(SimEvent.Kind.SERVICED, id2)).is_equal(0)


func test_a_capture_stay_on_another_teams_open_pad_never_takes_the_paused_fuel_exit() -> void:
	_hauler_world()
	_w._players.team_ice[0] = 0
	var relay: int = Ai15Kit.put_neutral(_w, &"relay_station", 1200.0)
	var id: int = Ai15Kit.hauler(_w, _d, 0, Ai15Kit.above(_w, Ai15Kit.dir_at(300.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	Ai15Kit.haul(_w, id, OrderSpec.HaulMode.CAPTURE, relay)
	var landed: int = 0
	for k: int in 120 * _hz:
		_w.step()
		_log.append_array(_w.drain_events())
		if _w.view().link(id) == relay:
			landed = k + 1
			break
	assert_int(landed).override_failure_message("never landed on the relay").is_greater(0)
	# Fuel is above 50 % and the pool is empty: on a service pad that is the paused-fuel exit; here no service ever comes.
	assert_float(_w.view().fuel01(id)).is_greater_equal(0.5)
	var left: int = _run(id, 12 * _hz)   # the capture takes 20 s
	assert_int(left).is_equal(0)
	assert_int(_w.view().link(id)).is_equal(relay)
	assert_int(_w.view().ai_tag(id)).is_equal(AiTag.Tag.DOCKED)


# R0 A-189 (AI-32): `leaves_launch_pad` frees an order-less ship (a Dart) docked on a launch_pad structure at once, never a
# Bomber waiting for its order; `leaves` itself is unchanged; `PadTables.launch` marks exactly the Shipyard.
func test_a189_leaves_launch_pad_leaves_at_once_except_a_bomber_without_an_order() -> void:
	var id: int = _docked(&"bomber", 0.5)
	var s: int = EntityId.slot(id)
	var yard: PackedByteArray = PadTables.launch(DartKit.content())
	var pad_def: int = _w.view().def_id(_w.view().link(id))
	assert_int(yard[pad_def]).is_equal(0)                                                              # the Core: a service pad
	assert_int(yard[DartKit.def_id(&"shipyard")]).is_equal(1)
	assert_bool(DockedMode.leaves(id, s, _w.view(), _d.state, false, -1.0)).is_false()                 # unserviced on a service pad: stays
	assert_bool(DockedMode.leaves_launch_pad(id, s, _w.view(), _d.state, false, -1.0, yard)).is_false()   # not a launch pad: as `leaves`
	var all_launch: PackedByteArray = yard.duplicate()
	all_launch[pad_def] = 1
	assert_bool(DockedMode.leaves_launch_pad(id, s, _w.view(), _d.state, false, -1.0, all_launch)).is_true()
	assert_bool(DockedMode.leaves_launch_pad(id, s, _w.view(), _d.state, true, -1.0, all_launch)).is_false()   # Bomber order rule unchanged
