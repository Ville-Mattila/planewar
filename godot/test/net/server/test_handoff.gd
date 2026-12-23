extends GdUnitTestSuite
## NET-19 handoff_test (04 s5.4, s5.5, s15.2; R0 C2-08, B.10 A-44 / A-45, B.11 A-61): the possess, release, death,
## hand-over, ceiling and disconnect flows through the real ServerSession, SimWorld and ClientSessions at 150 ms RTT.
## Every client's channel-3 messages are compared with the 04 s5.4 diagrams, in order; the POSSESS_ACK state is the
## server's at the end of the tick it names; the hand-over LINK_BRIDGE lasts at most one round trip, never replays the old
## pilot and keeps a diving ship off the ground; a silent pilot is decayed once (by the sim), bridged, stays POSSESSED and
## flies again on the first fresh input; a possession taken before the join KEYFRAME is acknowledged after it.

const A: int = 0                            ## client index = player slot 0
const B: int = 1                            ## client index of the teammate, player slot MATE
const MATE: int = ControlTestKit.MATE
const RR: Dictionary = Protocol.ReleaseReason
const LEGS_MS: float = 75.0                 ## one way: 150 ms RTT


static func _model() -> FaultModel:
	var m: FaultModel = FaultModel.new()
	m.latency_ms = LEGS_MS
	return m


## Two teammates at 150 ms RTT and a Dart of slot 0 at `alt` m, `deg` degrees below the horizon.
func _scene(alt: float = 700.0, deg: float = 0.0, model: FaultModel = _model()) -> HandoffRig:
	var w: SimWorld = ControlTestKit.world()
	var h: HandoffRig = HandoffRig.new(w, PackedInt32Array([0, MATE]), PackedInt32Array([0, 0]), model)
	assert_bool(h.join()).is_true()
	var p: Vector3 = OverlayKit.at(alt)
	var f: Vector3 = OverlayKit.dive_dir(p, deg)
	h.unit = OverlayKit.spawn(w, &"dart", p, f * OverlayKit.ship(&"dart").v_cruise, f)
	h.step(20 if deg == 0.0 else 2)
	h.clear_log()
	return h


func _flying(alt: float = 700.0) -> HandoffRig:
	var h: HandoffRig = _scene(alt)
	assert_bool(h.possess(A, h.unit)).is_true()
	h.pilots[A] = _stick(0.7, 0.0)
	h.step(30)
	h.clear_log()
	return h


static func _stick(thrust: float, pitch: float, buttons: int = 0) -> PilotInput:
	var i: PilotInput = PilotInput.new()
	i.thrust = thrust
	i.pitch = pitch
	i.buttons = buttons
	return i


func _assert_log(h: HandoffRig, k: int, want: Array) -> void:
	assert_array(Array(h.log[k])).override_failure_message("client %d got %s, wanted %s" % [k, str(h.log[k]), str(want)]).is_equal(want)


func _assert_ack_is_truth(h: HandoffRig, a: PossessAck) -> void:
	assert_int(a.entity).is_equal(h.unit)
	assert_vector(a.p).is_equal(h.pos_at[a.tick])
	assert_vector(a.v).is_equal(h.vel_at[a.tick])


func test_possess_sends_ack_to_the_pilot_and_possessed_to_the_team() -> void:
	var h: HandoffRig = _scene()
	assert_bool(h.possess(A, h.unit)).is_true()
	h.step(5)
	_assert_log(h, A, ["POSSESS_ACK", "EVENT POSSESSED"])
	_assert_log(h, B, ["EVENT POSSESSED"])
	assert_int(h.acks.size()).is_equal(1)
	var a: PossessAck = h.acks[0]
	_assert_ack_is_truth(h, a)
	assert_int(a.epoch).is_equal(h.rig.session.epoch_of(0))
	assert_int(a.fuel_s).is_equal(ceili(OverlayKit.ship(&"dart").fuel_s))     # rounded up: 0 is an empty tank
	assert_int(a.ammo).is_equal(h.w.view().ammo(h.unit))
	assert_int(a.hp).is_equal(roundi(float(OverlayKit.ship(&"dart").hp)))
	assert_int(a.saved_order_kind).is_equal(HandoffFlow.NO_ORDER)
	assert_int(h.rig.clients[A].prediction.epoch).is_equal(a.epoch)
	assert_int(h.rig.total_malformed()).is_equal(0)


func test_the_ack_names_the_saved_order() -> void:
	var h: HandoffRig = _scene()
	var move: OrderSpec = OrderSpec.make(OrderSpec.Kind.PATROL)
	move.points = PackedVector3Array([OverlayKit.at(700.0, 2000.0), OverlayKit.at(700.0, 4000.0)])
	OverlayKit.ok(h.w, Command.order(0, PackedInt32Array([h.unit]), move))
	h.step(2)
	assert_bool(h.possess(A, h.unit)).is_true()
	assert_int(h.acks[0].saved_order_kind).is_equal(OrderSpec.Kind.PATROL)


func test_release_sends_released_player_and_the_old_epoch_flies_nothing() -> void:
	var h: HandoffRig = _flying()
	var epoch: int = h.rig.session.epoch_of(0)
	var _seq: int = h.rig.clients[A].send_command(Command.release(0))
	assert_int(h.client_state(A)).is_equal(Prediction.State.RELEASING)
	assert_int(h.until(A, Prediction.State.NONE, 20)).is_greater(0)
	h.step(5)
	_assert_log(h, A, ["RELEASED PLAYER", "EVENT RELEASED PLAYER"])
	_assert_log(h, B, ["EVENT RELEASED PLAYER"])
	var ev: SimEvent = OverlayKit.of_kind(h.events, SimEvent.Kind.RELEASED)[0]
	assert_array(Array(h.released[0])).is_equal([h.unit, epoch, ev.tick - 1, RR["PLAYER"], Protocol.SLOT_NONE])
	assert_int(h.w.view().possessor(h.unit)).is_equal(-1)


func test_switching_units_releases_the_old_one_before_the_new_ack() -> void:
	var h: HandoffRig = _flying()
	var old: int = h.unit
	var other: int = OverlayKit.spawn(h.w, &"dart", OverlayKit.at(700.0, 400.0), Vector3(0.0, 90.0, 0.0), Vector3(0.0, 1.0, 0.0))
	h.step(20)
	h.clear_log()
	assert_bool(h.possess(A, other)).is_true()
	h.step(5)
	_assert_log(h, A, ["RELEASED PLAYER", "POSSESS_ACK", "EVENT RELEASED PLAYER", "EVENT POSSESSED"])
	assert_int(h.released[0][0]).is_equal(old)
	assert_int(h.released[0][1]).is_equal(h.acks[0].epoch - 1)
	assert_int(h.acks[0].entity).is_equal(other)
	assert_int(h.acks[0].tick).is_equal(h.released[0][2] + 1)


func test_stale_epoch_inputs_are_dropped_after_a_switch() -> void:
	var h: HandoffRig = _flying()
	var ib: InputBuffer = h.rig.session.peer_of_slot(0).inputs
	assert_int(ib.rejected_epoch).is_equal(0)
	var other: int = OverlayKit.spawn(h.w, &"dart", OverlayKit.at(700.0, 400.0), Vector3(0.0, 90.0, 0.0), Vector3(0.0, 1.0, 0.0))
	h.pilots[A] = _stick(0.7, 1.0)
	h.step(10)
	OverlayKit.ok(h.w, Command.possess(0, other))                  # server side: the client still streams the old epoch
	h.unit = other
	h.step(4)
	assert_int(ib.rejected_epoch).is_greater(0)
	for t: int in range(h.w.tick() - 3, h.w.tick() + 1):
		assert_float(h.input_at[t].pitch).is_equal(0.0)            # no old-unit input reached the new unit
	h.step(20)
	assert_int(h.rig.clients[A].prediction.entity).is_equal(other)
	assert_float(h.input_at[h.w.tick()].pitch).is_equal_approx(1.0, 0.01)


## 04 s5.4 death: the RELEASED message, then the EVENTS in the sim's order. KNOWN GAP (needs sim): the diagram's first
## event, WRECK_SPAWNED, is emitted by the sim but cannot reach a team's client. Its scope is the roster (04 s3.6), and a
## wreck made in step 9 has no `hash_cell` before the next step 7, so Vision (step 11) never sees it in its spawn tick.
## Pinned here instead: when it is on the wire it comes first, and the wreck itself joins both rosters within Vision's
## period (6 ticks at most) plus one B tick, one leg and the 3-tick render delay.
func test_death_sends_released_death_then_the_events_in_sim_order() -> void:
	var h: HandoffRig = _flying()
	var near: Vector3 = h.w.view().pos(h.unit) + Vector3(0.0, 0.0, 60.0)
	var _escort: int = OverlayKit.spawn(h.w, &"dart", near, Vector3(0.0, 90.0, 0.0), Vector3(0.0, 1.0, 0.0))
	for k: int in 2:
		h.rig.endpoints[k].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, _hint(near), true)
	h.step(10)
	h.clear_log()
	var epoch: int = h.rig.session.epoch_of(0)
	OverlayKit.ok(h.w, CommandPayload.debug_set(0, h.unit, CommandPayload.SET_KILL, 1.0))
	assert_int(h.until(A, Prediction.State.DEAD_HOLD, 20)).is_greater(0)
	assert_int(h.rig.clients[A].prediction.release_reason).is_equal(RR["DEATH"])
	h.step(16)
	var order: Array[int] = []
	for e: SimEvent in h.events:
		if e.kind == SimEvent.Kind.WRECK_SPAWNED or e.kind == SimEvent.Kind.RELEASED or e.kind == SimEvent.Kind.DEATH:
			order.append(e.kind)
	assert_array(order).is_equal([SimEvent.Kind.WRECK_SPAWNED, SimEvent.Kind.RELEASED, SimEvent.Kind.DEATH])
	var death: SimEvent = OverlayKit.of_kind(h.events, SimEvent.Kind.DEATH)[0]
	var wreck: int = OverlayKit.of_kind(h.events, SimEvent.Kind.WRECK_SPAWNED)[0].a
	assert_array(Array(h.released[0])).is_equal([h.unit, epoch, death.tick, RR["DEATH"], Protocol.SLOT_NONE])
	for k: int in 2:
		var want: Array = ["RELEASED DEATH"] if k == A else []
		if h.at(k, "EVENT WRECK_SPAWNED") >= 0:
			want.append("EVENT WRECK_SPAWNED")
		want.append_array(["EVENT RELEASED DEATH", "EVENT DEATH"])
		_assert_log(h, k, want)
		assert_bool(h.rig.clients[k].view().alive(wreck)).is_true()
	assert_int(h.rig.session.possessed_of(0)).is_equal(EntityId.NULL_ID)


static func _hint(p: Vector3) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray([Protocol.INTEREST_HINT, InterestClient.CameraTier.TACTICAL, 0, 0, 0, 0, 0, 0])
	b.encode_u16(2, Codec.pos_cell(Codec.quantize_pos(p)))
	return b


func test_ceiling_forces_a_release_and_refuses_the_grab_back() -> void:
	var h: HandoffRig = _flying()
	var s: int = EntityId.slot(h.unit)
	h.w.store().pos[s] = h.w.store().pos[s].normalized() * (Sphere.PLANET_RADIUS + Sphere.CEILING_HARD + 1.0)
	h.step()
	assert_int(h.w.store().overlay[s]).is_equal(ControlMachine.Overlay.RECOVER_CEILING)
	assert_int(h.until(A, Prediction.State.FORCED_OUT, 10)).is_greater(0)
	h.step(5)
	_assert_log(h, A, ["RELEASED CEILING", "EVENT RELEASED CEILING", "EVENT CEILING_RELEASE"])
	_assert_log(h, B, ["EVENT RELEASED CEILING", "EVENT CEILING_RELEASE"])
	h.clear_log()
	var _seq: int = h.rig.clients[A].send_command(Command.possess(0, h.unit))
	h.step(12)
	assert_int(h.client_state(A)).is_equal(Prediction.State.NONE)   # COMMAND_RESULT REJECTED_UPLINK
	assert_int(h.acks.size()).is_equal(0)
	assert_int(h.w.view().possessor(h.unit)).is_equal(-1)


## A dives at 30 degrees with the nose held down and hands over to B. The bridge ticks are the ticks after the hand-over
## one whose input is not B's yet; the round trip is what B's clock measures from PONG (both legs, 30 Hz polling).
func test_handover_bridges_at_most_one_rtt_without_replay_or_terrain_contact() -> void:
	_handover_in_a_dive("rtt150", _model())


## The same at 04 s15.1 TARGET (100 ms RTT, jitter, 3 % loss, 1 % reorder).
func test_handover_at_the_target_preset() -> void:
	for seed_value: int in [11, 12, 13]:
		_handover_in_a_dive("target/%d" % seed_value, FaultModel.preset(FaultModel.Preset.TARGET, seed_value))


func _handover_in_a_dive(name: String, model: FaultModel) -> void:
	var h: HandoffRig = _scene(130.0, 30.0, model)
	h.pilots[A] = _stick(0.9, 0.0)
	assert_bool(h.possess(A, h.unit)).is_true()
	var _seq: int = h.rig.clients[B].send_command(CommandPayload.simple(MATE, Command.Kind.REQUEST_POSSESS, h.unit))
	h.step(8)
	assert_int(h.at(A, "EVENT POSSESS_REQUESTED")).is_greater(0)
	assert_int(h.at(B, "EVENT POSSESS_REQUESTED")).is_equal(-1)
	h.pilots[A] = _stick(0.9, -0.37)                                # a value the bridge law never writes by chance
	h.step(4)
	var epoch_a: int = h.rig.session.epoch_of(0)
	h.clear_log()
	var _seq2: int = h.rig.clients[A].send_command(CommandPayload.handover(0, h.unit, MATE))
	assert_int(h.client_state(A)).is_equal(Prediction.State.HANDING_OVER)
	h.pilots[B] = _stick(1.0, 0.8, PilotInput.BOOST)
	assert_int(h.until(B, Prediction.State.PREDICTING, 20)).is_greater(0)
	h.step(25)
	_assert_log(h, A, ["RELEASED HANDOVER", "EVENT RELEASED HANDOVER", "EVENT HANDOVER 0->%d" % MATE, "EVENT POSSESSED"])
	_assert_log(h, B, ["POSSESS_ACK", "EVENT RELEASED HANDOVER", "EVENT HANDOVER 0->%d" % MATE, "EVENT POSSESSED"])
	var t1: int = OverlayKit.of_kind(h.events, SimEvent.Kind.HANDOVER)[0].tick
	assert_array(Array(h.released[0])).is_equal([h.unit, epoch_a, t1 - 1, RR["HANDOVER"], MATE])   # T
	assert_int(h.acks[0].tick).is_equal(t1)                                                         # T + 1
	assert_int(h.acks[0].epoch).is_equal(h.rig.session.epoch_of(MATE))
	_assert_ack_is_truth(h, h.acks[0])
	assert_int(h.client_state(A)).is_equal(Prediction.State.NONE)
	var bridge: int = 0
	while h.overlay_at[t1 + 1 + bridge] == ControlMachine.Overlay.LINK_BRIDGE:
		bridge += 1
	for t: int in range(t1, t1 + 1 + bridge):
		assert_float(absf(h.input_at[t].pitch + 0.37)).is_greater(0.005)                             # A is never replayed
		assert_int(h.input_at[t].buttons).is_equal(0)
	assert_float(h.input_at[t1 + 1 + bridge].pitch).is_equal_approx(0.8, 0.01)                       # B's first input
	for t: int in range(t1 + 1 + bridge, h.w.tick() + 1):
		assert_int(h.overlay_at[t]).is_equal(ControlMachine.Overlay.NONE)
	var clock: ClientClock = h.rig.clients[B].clock
	var rtt_ticks: float = clock.rtt_ms / clock.tick_ms
	var what: String = "HANDOFF %s bridge=%d ticks after T+1 (%.0f ms), RTT=%.2f ticks (%.0f ms measured, %.0f configured), min AGL %.1f m" % [
			name, bridge, float(bridge) * clock.tick_ms, rtt_ticks, clock.rtt_ms, 2.0 * model.latency_ms, h.min_agl]
	print(what)
	assert_int(bridge).override_failure_message(what).is_between(1, ceili(rtt_ticks - 0.01))
	assert_float(h.min_agl).override_failure_message(what).is_greater(OverlayKit.ship(&"dart").bounding_radius)
	assert_float(h.w.view().hp01(h.unit)).is_equal(1.0)
	assert_int(h.count_events(SimEvent.Kind.ALERT)).is_equal(0)                                      # no LINK_WEAK: CM7
	assert_int(h.rig.clients[B].prediction.stats.hard_snaps).is_equal(0)
	assert_int(h.rig.total_malformed()).is_equal(0)


func test_the_silent_pilot_window_is_one_constant() -> void:
	assert_int(ControlMachine.DECAY_TICKS).is_equal(10)                    # NQ10 (A-45)
	assert_int(InputBuffer.DECAY_TICKS).is_equal(ControlMachine.DECAY_TICKS)
	assert_float(InputBuffer.DECAY_FACTOR).is_equal(ControlMachine.DECAY_FACTOR)
	assert_int(InputBuffer.KEEP_BUTTONS).is_equal(ControlMachine.KEEP_BUTTONS)


## 05 C13 / C14 with the link up: the tab stalls for 70 silent ticks. One decay (0.5 per tick, A-61: not two), ten ticks,
## then LINK_BRIDGE with one LINK_WEAK; POSSESSED throughout, no RELEASED; the first fresh input flies again.
func test_silent_pilot_decays_once_bridges_stays_possessed_and_recovers() -> void:
	var h: HandoffRig = _flying()
	h.pilots[A] = _stick(0.7, 0.5, PilotInput.BRAKE | PilotInput.FIRE1)
	h.step(20)
	h.clear_log()
	var ctl: ControlMachine = ControlTestKit.control(h.w)
	h.rig.frozen[A] = 1
	var guard: int = 0
	while ctl.silent_ticks(0) == 0 and guard < 30:                          # inputs in flight and the input lead run out
		h.step()
		guard += 1
	assert_int(ctl.silent_ticks(0)).is_equal(1)
	var first: int = h.w.tick()
	h.step(69)
	var last: PilotInput = h.input_at[first - 1]
	assert_float(last.pitch).is_equal_approx(0.5, 0.01)
	for j: int in range(1, ControlMachine.DECAY_TICKS + 1):
		var i: PilotInput = h.input_at[first + j - 1]
		assert_float(i.pitch).is_equal_approx(last.pitch * pow(0.5, j), 1.0e-6)
		assert_float(i.thrust).is_equal(last.thrust)
		assert_int(i.buttons).is_equal(PilotInput.BRAKE)
		assert_int(h.overlay_at[first + j - 1]).is_equal(ControlMachine.Overlay.NONE)
	for t: int in range(first + ControlMachine.DECAY_TICKS, h.w.tick() + 1):
		assert_int(h.overlay_at[t]).is_equal(ControlMachine.Overlay.LINK_BRIDGE)
	assert_int(h.w.view().possessor(h.unit)).is_equal(0)
	assert_int(h.count_events(SimEvent.Kind.RELEASED)).is_equal(0)
	assert_int(h.count_events(SimEvent.Kind.ALERT)).is_equal(1)
	_assert_log(h, B, ["EVENT LINK_WEAK"])
	h.rig.frozen[A] = 0
	h.pilots[A] = _stick(0.8, 0.25)
	guard = 0
	while ctl.silent_ticks(0) != 0 and guard < 60:
		h.step()
		guard += 1
	print("HANDOFF silent pilot back under control %d ticks after its tab resumed" % guard)
	assert_int(guard).is_less_equal(8)                                             # one leg and the input lead, no clock left behind
	assert_int(h.overlay_at[h.w.tick()]).is_equal(ControlMachine.Overlay.NONE)     # cleared by the first fresh input
	h.step(60)
	assert_float(h.input_at[h.w.tick()].pitch).is_equal_approx(0.25, 0.01)
	assert_int(h.overlay_at[h.w.tick()]).is_equal(ControlMachine.Overlay.NONE)
	assert_int(h.client_state(A)).is_equal(Prediction.State.PREDICTING)
	assert_int(h.count_events(SimEvent.Kind.ALERT)).is_equal(1)
	assert_int(h.acks.size() + h.released.size()).is_equal(0)                      # the same possession all along


func test_a_closed_transport_releases_with_disconnect_in_the_same_tick() -> void:
	var h: HandoffRig = _flying()
	h.rig.endpoints[A].close(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	h.rig.frozen[A] = 1
	var guard: int = 0
	while h.rig.session.peer_of_slot(0) != null and guard < 10:
		h.step()
		guard += 1
	assert_int(h.count_events(SimEvent.Kind.RELEASED)).is_equal(1)                  # the tick that saw the close
	assert_int(h.w.view().possessor(h.unit)).is_equal(-1)
	assert_int(h.w.store().overlay[EntityId.slot(h.unit)]).is_equal(ControlMachine.Overlay.SAFETY)
	assert_bool(h.w.view().player_state(0).connected).is_false()
	h.step(5)
	_assert_log(h, B, ["EVENT RELEASED DISCONNECT"])
	assert_int(h.released.size()).is_equal(0)                                       # nobody left to tell
	# The seat's next connection is a connected player again: its possession is not released by C12.
	var again: ClientSession = h.add_client(0, 0, false)
	var held: WelcomeInfo = h.rig.clients[A].welcome                              # a seat in grace needs its secret
	again.set_credentials(held.session_id, held.secret.duplicate())
	h.step(30)
	assert_int(again.state).is_equal(ClientSession.State.PLAYING)
	assert_bool(h.w.view().player_state(0).connected).is_true()
	assert_bool(h.possess(2, h.unit)).is_true()
	h.pilots[2] = _stick(0.7, 0.0)
	h.step(30)
	assert_int(h.w.view().possessor(h.unit)).is_equal(0)


func test_leave_releases_with_disconnect() -> void:
	var h: HandoffRig = _flying()
	h.rig.endpoints[A].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, PackedByteArray([Protocol.LEAVE, 0]), true)
	h.step(12)
	_assert_log(h, B, ["EVENT RELEASED DISCONNECT"])
	assert_bool(h.w.view().player_state(0).connected).is_false()


func test_a_possession_older_than_the_join_is_acked_after_the_keyframe() -> void:
	var w: SimWorld = ControlTestKit.world()
	var id: int = OverlayKit.spawn(w, &"dart", OverlayKit.at(700.0), Vector3(0.0, 90.0, 0.0), Vector3(0.0, 1.0, 0.0))
	OverlayKit.ok(w, Command.possess(0, id))
	var h: HandoffRig = HandoffRig.new(w, PackedInt32Array([0]), PackedInt32Array([0]), _model())
	h.unit = id
	h.step(60)
	assert_array(Array(h.log[A].slice(0, 4))).is_equal(["KEYFRAME", "TEAM_DETAIL", "EVENT POSSESSED", "POSSESS_ACK"])
	assert_int(h.acks.size()).is_equal(1)
	_assert_ack_is_truth(h, h.acks[0])
	assert_int(h.client_state(A)).is_equal(Prediction.State.PREDICTING)
	assert_int(h.rig.session.handoff.acks_sent).is_equal(1)
	assert_int(h.rig.total_malformed()).is_equal(0)


func test_admin_release_and_last_flown_tick() -> void:
	var h: HandoffRig = _flying()
	h.w.admin_release(0)
	assert_int(h.until(A, Prediction.State.FORCED_OUT, 10)).is_greater(0)
	h.step(2)
	_assert_log(h, A, ["RELEASED ADMIN", "EVENT RELEASED ADMIN"])
	assert_int(h.rig.session.handoff.released_sent).is_equal(1)
	for r: int in RR.values():
		var flown: bool = r == RR["DEATH"] or r == RR["MATCH"]
		assert_int(HandoffFlow.last_flown_tick(50, r)).is_equal(50 if flown else 49)
