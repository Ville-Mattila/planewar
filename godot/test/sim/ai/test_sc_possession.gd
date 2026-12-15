extends GdUnitTestSuite
## AI-20 (05 s11.2 catalogue): the possession edge cases that had no scenario of their own, through SimWorld.step() with
## the real AiDriver (Dart and Lancer brains, overlays) on the flat datum: SC-13 release_resumes_saved_queue, SC-14
## pending_overrides_saved, SC-15 pending_invalid_falls_back, SC-24 double_possess_same_tick, SC-26
## last_command_wins_echo, SC-27 bot_respects_human_lock (the real CommanderBrain on cradle). The other ids of SC-13..SC-27
## live in their feature suites; `test_sc_possession_index.gd` maps all fifteen to them.
## Players: 0 and 3 humans on team 0 (A and B / the teammate), 1 human team 1, 2 bot team 0.
## SC-13 (R0 A-186.3): the Dart brain writes the PATROL leg index to the head (`set_head_progress`), no stand-in.

const A: int = 0
const B: int = ControlTestKit.MATE
const K: Variant = SimEvent.Kind

var _w: SimWorld
var _d: AiDriver


func before_test() -> void:
	_w = Ai14Kit.world(13)
	_w.add_player(B, 0, &"", PlayerTable.KIND_HUMAN)
	_d = Ai14Kit.driver(_w, false)


func _ok(cmd: Command) -> void:
	assert_int(_w.apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)


# Steps n ticks; returns the drained events.
func _run(n: int) -> Array[SimEvent]:
	var out: Array[SimEvent] = []
	for _k: int in n:
		_w.step()
		out.append_array(_w.drain_events())
	return out


# A Dart of player A at 600 m above the datum cruising east (the brain registers it at SPAWN).
func _dart(east: float = 0.0, def: StringName = &"dart") -> int:
	var p: Vector3 = OverlayKit.at(600.0, east)
	var fwd: Vector3 = OverlayKit.dive_dir(p, 0.0)
	return DartKit.spawn(_w, def, 0, p, fwd * Ai14Kit.ship(def).v_cruise, fwd)


func _patrol(points: int) -> OrderSpec:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.PATROL)
	spec.points = PackedVector3Array()
	for k: int in points:
		var _a: bool = spec.points.push_back(OverlayKit.at(600.0, 800.0 * float(k + 1)))
	return spec


func _to(player: int, id: int, spec: OrderSpec) -> void:
	_ok(Command.order(player, PackedInt32Array([id]), spec))


# A friendly Dart 1.5 km west: a valid GUARD target while it lives (killing a Core would end the match, C16).
func _guarded() -> int:
	return _dart(-1500.0)


func _of(ev: Array[SimEvent], kind: SimEvent.Kind) -> Array[SimEvent]:
	return OverlayKit.of_kind(ev, kind)


func _possess(player: int, id: int) -> void:
	_ok(Command.possess(player, id))
	var _e: Array[SimEvent] = _run(1)
	assert_int(_w.view().possessor(id)).is_equal(player)


# SC-13 release_resumes_saved_queue: Dart ORDERED PATROL leg 3 of 4 + a queued MOVE; possess 30 s; release.
# Pass: the Dart flies to leg 3 by itself (progress 3 on the head), head = PATROL with progress 3 after release, points[3]
# the first waypoint flown; the queue length is unchanged. The silent pilot is held by LINK_BRIDGE.
func test_sc13_release_resumes_saved_queue() -> void:
	var id: int = _dart()
	var s: int = EntityId.slot(id)
	_to(A, id, _patrol(4))
	var move: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE, 0, OverlayKit.at(700.0, -900.0), OrderSpec.FLAG_QUEUE)
	_to(A, id, move)
	var _e: Array[SimEvent] = _run(2)
	assert_int(ControlTestKit.standing(_w, id)).is_equal(2)
	var guard: int = 0
	while _w._orders.progress(s, OrderQueue.STANDING, 0) != 3 and guard < 120 * Ai14Kit.content().rules.tick_hz:
		_e = _run(1)
		guard += 1
	assert_int(_w._orders.progress(s, OrderQueue.STANDING, 0)).override_failure_message("the Dart flew to leg 3 by itself").is_equal(3)
	_possess(A, id)
	var ev: Array[SimEvent] = _run(30 * Ai14Kit.content().rules.tick_hz)
	assert_int(_w.view().possessor(id)).is_equal(A)
	assert_bool(_w.view().alive(id)).is_true()
	assert_int(_of(ev, K.RELEASED).size()).override_failure_message("possession dropped within 30 s").is_equal(0)
	_ok(Command.release(A))
	ev = _run(1)
	assert_int(_of(ev, K.RELEASED).size()).is_equal(1)
	assert_int(_w.view().possessor(id)).is_equal(-1)
	assert_int(_w.view().order_head(id).kind).is_equal(OrderSpec.Kind.PATROL)
	assert_int(_w._orders.progress(s, OrderQueue.STANDING, 0)).is_equal(3)
	var th: int = 8
	for _k: int in th:
		_e = _run(1)
	assert_int(_d.state.wp[s]).override_failure_message("the first waypoint flown after release is points[3]").is_equal(3)
	assert_vector(_d.state.guidance_point[s]).is_equal(_w.view().order_head(id).points[3])
	assert_int(ControlTestKit.standing(_w, id)).is_equal(2)
	assert_int(ControlTestKit.pending(_w, id)).is_equal(0)
	assert_int(ControlTestKit.state(_w, id)).is_equal(ControlMachine.State.ORDERED)
	assert_int(_w.view().order_head(id).points.size()).is_equal(4)


# SC-14 pending_overrides_saved: Dart PATROL; possess (A); the teammate (B) orders GUARD; release.
# Pass: head = GUARD (issuer B); ALERT(PENDING_ORDER) went to the pilot; the pilot stayed in control meanwhile.
func test_sc14_pending_overrides_saved() -> void:
	var id: int = _dart()
	var core: int = _guarded()
	_to(A, id, _patrol(2))
	_possess(A, id)
	_to(B, id, OrderSpec.make(OrderSpec.Kind.GUARD, core))
	var ev: Array[SimEvent] = _run(1)
	var alerts: Array[SimEvent] = _of(ev, K.ALERT)
	assert_int(alerts.size()).is_equal(1)
	assert_int(alerts[0].a).is_equal(AlertKind.Kind.PENDING_ORDER)
	assert_int(alerts[0].b).is_equal(id)
	assert_int(alerts[0].extra[0]).override_failure_message("alert goes to the pilot").is_equal(A)
	assert_int(_w.view().order_head(id).kind).override_failure_message("saved head until release").is_equal(OrderSpec.Kind.PATROL)
	assert_int(ControlTestKit.pending(_w, id)).is_equal(1)
	var _r: Array[SimEvent] = _run(2 * Ai14Kit.content().rules.tick_hz)
	assert_int(_w.view().possessor(id)).is_equal(A)
	_ok(Command.release(A))
	ev = _run(1)
	assert_int(_of(ev, K.ORDER_FAILED).size()).is_equal(0)
	assert_int(_w.view().order_head(id).kind).is_equal(OrderSpec.Kind.GUARD)
	assert_int(_w.view().order_head(id).target).is_equal(core)
	assert_int(_w.view().order_issuer(id)).is_equal(B)
	assert_int(ControlTestKit.pending(_w, id)).is_equal(0)
	assert_int(ControlTestKit.standing(_w, id)).is_equal(1)


# SC-15 pending_invalid_falls_back: as SC-14 but the guarded unit is destroyed before release.
# Pass: ORDER_FAILED(INVALID_ON_RESUME) (to the GUARD's issuer); head = PATROL, progress kept.
func test_sc15_pending_invalid_falls_back() -> void:
	var id: int = _dart()
	var core: int = _guarded()
	_to(A, id, _patrol(2))
	var _e: Array[SimEvent] = _run(1)
	assert_bool(_w._orders.set_progress(EntityId.slot(id), OrderQueue.STANDING, 0, 1)).is_true()
	_possess(A, id)
	_to(B, id, OrderSpec.make(OrderSpec.Kind.GUARD, core))
	_ok(CommandPayload.debug_set(A, core, CommandPayload.SET_KILL, 1.0))
	var ev: Array[SimEvent] = _run(2)
	assert_bool(_w.view().alive(core)).override_failure_message("the guarded unit must be dead").is_false()
	assert_int(_of(ev, K.ORDER_FAILED).size()).override_failure_message("nothing fails while possessed").is_equal(0)
	_ok(Command.release(A))
	ev = _run(1)
	var failed: Array[SimEvent] = _of(ev, K.ORDER_FAILED)
	assert_int(failed.size()).is_equal(1)
	assert_int(failed[0].a).is_equal(id)
	assert_int(failed[0].b).is_equal(B)
	assert_int(failed[0].extra[0]).is_equal(ControlMachine.OrderFail.INVALID_ON_RESUME)
	assert_int(_w.view().order_head(id).kind).is_equal(OrderSpec.Kind.PATROL)
	assert_int(_w._orders.progress(EntityId.slot(id), OrderQueue.STANDING, 0)).is_equal(1)
	assert_int(ControlTestKit.pending(_w, id)).is_equal(0)
	assert_int(_w.view().order_issuer(id)).is_equal(A)


# SC-16 possess_during_final_approach: a Dart on RETURN (autopilot) to a friendly Core pad until L5 HOVER; the player then
# possesses and holds DOCK every tick (the sim's AutoDock flies it). Pass: LANDING (grade AUTO) and DOCKED events, no overlay
# on any possessed tick, no hull damage, no altitude gain over the pad axis beyond 1 m.
func test_sc16_possess_during_final_approach() -> void:
	var east: Vector3 = Vector3(1, 0, 0)
	var core: int = Ai14Kit.core(_w, DartKit.offset(east, 2500.0, 0.0), 0)
	var p0: Vector3 = DartKit.above(_w, east, 300.0)
	var fwd: Vector3 = DartKit.heading(p0, _w.view().pos(core))
	var id: int = DartKit.spawn(_w, &"dart", 0, p0, fwd * Ai14Kit.ship(&"dart").v_cruise, fwd)
	var s: int = EntityId.slot(id)
	DartKit.order(_w, id, OrderSpec.make(OrderSpec.Kind.RETURN))
	var hz: int = Ai14Kit.content().rules.tick_hz
	var guard: int = 0
	while _d.state.land_phase[s] != LandingController.Phase.HOVER and guard < 120 * hz:
		_w.step()
		_w.drain_events()
		guard += 1
	assert_int(_d.state.land_phase[s]).override_failure_message("never reached L5 (%d ticks)" % guard).is_equal(LandingController.Phase.HOVER)
	_ok(Command.possess(A, id))
	var up: Vector3 = _w.view().basis(core).y
	var h0: float = (_w.view().pos(id) - _w.view().pos(core)).dot(up)
	var h_max: float = h0
	var overlay_ticks: int = 0
	var landing: SimEvent = null
	var docked: bool = false
	for _k: int in 90 * hz:
		_ok(Command.pilot(A, _w.tick() + 1, _dock_input()))
		_w.step()
		for e: SimEvent in _w.drain_events():
			if e.kind == K.LANDING and e.a == id:
				landing = e
			docked = docked or (e.kind == K.DOCKED and e.a == id)
		if _w.view().alive(id) and _w.view().possessor(id) == A:
			overlay_ticks += 1 if OverlayKit.overlay(_w, id) != ControlMachine.Overlay.NONE else 0
			h_max = maxf(h_max, (_w.view().pos(id) - _w.view().pos(core)).dot(up))
		if docked:
			break
	assert_bool(landing != null).override_failure_message("no LANDING event").is_true()
	assert_int(landing.extra[0]).is_equal(LandingGrade.Grade.AUTO)
	assert_bool(docked).is_true()
	assert_int(overlay_ticks).override_failure_message("an overlay ran while possessed").is_equal(0)
	assert_float(_w.view().hp01(id)).is_equal(1.0)
	assert_float(h_max - h0).override_failure_message("altitude gain %.2f m" % (h_max - h0)).is_less_equal(1.0)
	assert_int(_w.view().possessor(id)).is_equal(A)


func _dock_input() -> PilotInput:
	var inp: PilotInput = PilotInput.new()
	inp.buttons = PilotInput.DOCK
	return inp


# SC-24 double_possess_same_tick: two players POSSESS the same Dart in one tick. Pass: the first to arrive (slot 3, before slot 0) is accepted, the
# second is REJECTED_ALREADY_POSSESSED; one POSSESSED event, for the first; the loser possesses nothing.
func test_sc24_double_possess_same_tick() -> void:
	var id: int = _dart()
	var first: CommandResult = _w.apply_command(Command.possess(B, id))     # arrival order, not slot order: slot 3 first
	var second: CommandResult = _w.apply_command(Command.possess(A, id))
	assert_int(first.code).is_equal(CommandResult.Code.ACCEPTED)
	assert_int(second.code).is_equal(CommandResult.Code.REJECTED_ALREADY_POSSESSED)
	var ev: Array[SimEvent] = _run(1)
	var got: Array[SimEvent] = _of(ev, K.POSSESSED)
	assert_int(got.size()).is_equal(1)
	assert_int(got[0].a).is_equal(id)
	assert_int(got[0].b).is_equal(B)
	assert_int(_w.view().possessor(id)).is_equal(B)
	assert_int(_w.view().player_state(A).possessed).is_equal(0)
	assert_int(_w.apply_command(Command.possess(A, id)).code).override_failure_message("still refused next tick").is_equal(
		CommandResult.Code.REJECTED_ALREADY_POSSESSED)


# SC-26 last_command_wins_echo: humans A then B order the same Lancer 2 s apart. Pass: head = B's order; ORDER_FAILED
# (OVERRIDDEN, by B) went to A, once; the order B replaced is gone, the queue holds one entry.
func test_sc26_last_command_wins_echo() -> void:
	var id: int = _dart(0.0, &"lancer")
	_to(A, id, OrderSpec.make(OrderSpec.Kind.MOVE, 0, OverlayKit.at(800.0, 2500.0)))
	var ev: Array[SimEvent] = _run(2 * Ai14Kit.content().rules.tick_hz)
	assert_int(_of(ev, K.ORDER_FAILED).size()).is_equal(0)
	assert_int(_w.view().order_issuer(id)).is_equal(A)
	_to(B, id, OrderSpec.make(OrderSpec.Kind.HOLD))
	ev = _run(1)
	var failed: Array[SimEvent] = _of(ev, K.ORDER_FAILED)
	assert_int(failed.size()).is_equal(1)
	assert_int(failed[0].a).is_equal(id)
	assert_int(failed[0].b).override_failure_message("to A").is_equal(A)
	assert_array(Array(failed[0].extra)).is_equal([ControlMachine.OrderFail.OVERRIDDEN, B])
	assert_int(_w.view().order_head(id).kind).is_equal(OrderSpec.Kind.HOLD)
	assert_int(_w.view().order_issuer(id)).is_equal(B)
	assert_int(ControlTestKit.standing(_w, id)).is_equal(1)
	assert_int(_of(_run(3 * Ai14Kit.content().rules.tick_hz), K.ORDER_FAILED).size()).is_equal(0)


# --- SC-27 ---------------------------------------------------------------------------------------------------------

const HZ: int = Ai23Kit.HZ


func _bot_world() -> SimWorld:
	var w: SimWorld = Ai23Kit.world(27, &"cradle", false)
	w.add_player(1, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	return w


func _book() -> OpeningBook:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "sc27_raid", "doctrine": "vanguard",
		"steps": [{"do": "order", "kind": "move", "unit": "dart", "to": "contested_field"}]}, Ai23Kit.content(), errs)
	assert_object(b).is_not_null()
	return b


# One bot-owned Dart (slot 0) at home; the bot's book wants a Dart for an `order move` (the raid stand-in until AI-27).
# `human` true: the human teammate (slot 1) orders HOLD on it first. Returns the Dart and runs `ticks`.
func _sc27(human: bool, ticks: int) -> int:
	var w: SimWorld = _bot_world()
	var home: Vector3 = Ai23Kit.sites().slot_dir(0)
	var id: int = IntelKit.spawn(w, &"dart", 0, 0, IntelKit.at(w, home, 100.0, 100.0, 250.0))
	if human:
		var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HOLD)
		assert_int(w.apply_command(Command.order(1, PackedInt32Array([id]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)
	var cb: CommanderBrain = Ai23Kit.commander(&"cradle", [_book()])
	var d: AiDriver = Ai14Kit.driver(w, true, 3)
	d.set_brain(15, cb, true)
	d.schedule_bot(0, 1)
	_w = w
	var _e: Array[SimEvent] = Ai23Kit.run(w, ticks)
	return id


# SC-27 bot_respects_human_lock: control first (no human order: the bot orders the Dart within 4 s), then the human's HOLD
# stands for 60 s: no command from the bot reaches the Dart (head, issuer and issue tick are the human's).
func test_sc27_bot_respects_human_lock() -> void:
	var control: int = _sc27(false, 4 * HZ)
	assert_int(_w.view().order_issuer(control)).override_failure_message("control: the bot wants this Dart").is_equal(0)
	assert_int(_w.view().order_head(control).kind).is_equal(OrderSpec.Kind.MOVE)
	var id: int = _sc27(true, 2)
	var tick0: int = _w._orders.head_tick(EntityId.slot(id))
	var open_at: int = tick0 + roundi(Ai23Kit.params().lock_s * float(HZ))
	while _w.tick() < open_at - 1:
		_w.step()
		var _e: Array[SimEvent] = _w.drain_events()
		assert_int(_w.view().order_issuer(id)).override_failure_message("the bot ordered the locked Dart at tick %d" % _w.tick()).is_equal(1)
		assert_int(_w.view().order_head(id).kind).is_equal(OrderSpec.Kind.HOLD)
	assert_int(_w._orders.head_tick(EntityId.slot(id))).is_equal(tick0)
	assert_int(ControlTestKit.standing(_w, id)).is_equal(1)
	var _after: Array[SimEvent] = Ai23Kit.run(_w, 5 * HZ)   # the lock has run out: the pending book step takes the Dart
	assert_int(_w.view().order_issuer(id)).override_failure_message("the bot still leaves the Dart alone after the lock").is_equal(0)
