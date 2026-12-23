extends GdUnitTestSuite
## NET-68: online pilot input for a possessed tower and ground unit on the real server path (HandoffRig: ServerSession +
## ClientSessions over LocalTransport, 04 s15.1 TARGET link). The client accepts their POSSESS_ACK, sends INPUT every tick
## with the acked epoch (04 s2.4 per-entity meaning) and predicts nothing; the unit is never bridged on a healthy link.

const A: int = 0                            ## client index = player slot 0
const B: int = 1
const MATE: int = ControlTestKit.MATE

var _turret: int = 0
var _crawler: int = 0
var _dart: int = 0
var _foe: int = 0


# Two teammates at TARGET; a powered autocannon turret, a Siege Crawler and a Dart of slot 0 and a hostile Dart held
# aside. All spawned before the join: a spawn steps the server alone and would put the client clocks behind.
func _scene() -> HandoffRig:
	var w: SimWorld = ControlTestKit.world()
	CombatTestKit.power(w, 0, 0)
	w.economy().supply.refill = false                                        # else 10 rounds / s hide the shots
	_turret = CombatTestKit.spawn(w, &"autocannon_turret", 0, 0, WorldTestKit.at(0.0, 300.0))
	_crawler = WorldTestKit.spawn(w, &"siege_crawler", 0, 0, WorldTestKit.at(7.0, -300.0))
	_dart = ControlTestKit.dart(w, 0, 0, 700.0)
	_foe = CombatTestKit.spawn(w, &"dart", 1, 1, WorldTestKit.at(1500.0, -1500.0))
	var h: HandoffRig = HandoffRig.new(w, PackedInt32Array([0, MATE]), PackedInt32Array([0, 0]), NetPresets.model("TARGET"))
	assert_bool(h.join()).is_true()
	return h


static func _stick_of(thrust: float, yaw: float = 0.0, pitch: float = 0.0, buttons: int = 0) -> PilotInput:
	var i: PilotInput = PilotInput.new()
	i.thrust = thrust
	i.yaw = yaw
	i.pitch = pitch
	i.buttons = buttons
	return i


# [epoch, base_tick] of every INPUT the server receives from client k from now on.
func _tap(h: HandoffRig, k: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var conn: int = h.rig.session.peer_of_slot(h.rig.slots[k]).link.conn
	var _c: int = h.rig.server.packet.connect(func(from: int, channel: int, b: PackedByteArray) -> void:
		if from == conn and channel == Protocol.CH_INPUT and b.size() > 0 and b[0] == Protocol.INPUT:
			out.append(Vector2i(InputCodec.epoch_of(b), InputCodec.base_tick_of(b))))
	return out


func _inputs(h: HandoffRig, slot: int = 0) -> InputBuffer:
	return h.rig.session.peer_of_slot(slot).inputs


func _assert_never_bridged(h: HandoffRig) -> void:
	for t: int in h.overlay_at:
		assert_int(h.overlay_at[t]).override_failure_message("unit %d overlay %d at tick %d" % [h.unit, h.overlay_at[t], t]) \
				.is_not_equal(ControlMachine.Overlay.LINK_BRIDGE)
	for k: int in h.log.size():
		assert_bool(h.log[k].has("EVENT LINK_WEAK")).is_false()


func _assert_input_only(h: HandoffRig, k: int) -> void:
	var p: Prediction = h.rig.clients[k].prediction
	assert_int(p.state).is_equal(Prediction.State.PREDICTING)
	assert_bool(p.predicted).is_false()
	assert_object(p.render_state(0.5)).is_null()
	assert_bool(p.state_at(p.newest, ShipState.new())).is_false()
	assert_int(p.epoch).is_equal(h.rig.session.epoch_of(h.rig.slots[k]))


func test_a_possessed_tower_slews_and_fires_from_the_client_input() -> void:
	var h: HandoffRig = _scene()
	var id: int = _turret
	assert_bool(h.possess(A, id)).is_true()
	var sent: Array[Vector2i] = _tap(h, A)
	var s: int = EntityId.slot(id)
	var fwd0: Vector3 = h.w.store().fwd[s]
	h.pilots[A] = _stick_of(0.0, 1.0)
	h.step(30)
	_assert_input_only(h, A)
	assert_int(sent.size()).is_between(27, 31)                               # one INPUT per tick, TARGET loses 3 %
	for v: Vector2i in sent:
		assert_int(v.x).is_equal(h.rig.session.epoch_of(0))
	assert_float(fwd0.angle_to(h.w.store().fwd[s])).is_greater(0.5)
	assert_float(fwd0.angle_to(-h.rig.clients[A].view().basis(id).z)).is_greater(0.3)   # drawn from NetSimView
	h.pilots[A] = _stick_of(0.0, 0.0, 1.0)                                   # elevate, then hold
	h.step(8)
	h.pilots[A] = _stick_of(0.0)
	h.step(12)
	assert_float(h.w.store().fwd[s].dot(h.w.store().pos[s].normalized())).is_greater(0.2)
	# A hostile held on the boresight (a possessed gun fires only at a target in its cone, 02 s4.4): FIRE1 spends rounds.
	var spot: Vector3 = h.w.store().pos[s] + h.w.store().fwd[s] * 300.0
	CombatTestKit.move(h.w, _foe, spot)
	var ammo0: int = h.w.view().ammo(id)
	h.pilots[A] = _stick_of(0.0, 0.0, 0.0, PilotInput.FIRE1)
	for _k: int in 30:
		CombatTestKit.move(h.w, _foe, spot)
		h.step()
	assert_int(h.w.view().ammo(id)).is_less(ammo0)
	assert_int(_inputs(h).rejected_epoch).is_equal(0)
	assert_int(_inputs(h).accepted).is_greater(25)
	_assert_never_bridged(h)
	assert_int(h.rig.total_malformed()).is_equal(0)


func test_a_possessed_ground_unit_drives_elevates_and_stops() -> void:
	var h: HandoffRig = _scene()
	var id: int = _crawler
	assert_bool(h.possess(A, id)).is_true()
	assert_int(h.acks[0].fuel_s).is_equal(0)                                 # no tank: must not zero the thrust
	var from: Vector3 = h.w.view().pos(id)
	var barrel0: float = h.w.view().barrel_elevation(id)
	h.pilots[A] = _stick_of(1.0, 0.0, 1.0)
	h.step(60)
	_assert_input_only(h, A)
	assert_float(h.w.view().pos(id).distance_to(from)).is_greater(5.0)
	assert_float(h.w.view().barrel_elevation(id)).is_greater(barrel0 + 0.05)
	h.pilots[A] = _stick_of(0.0, 0.0, 0.0, PilotInput.BRAKE)
	h.step(10)
	h.pilots[A] = _stick_of(0.0)
	h.step(10)
	var parked: Vector3 = h.w.view().pos(id)
	h.step(20)
	assert_float(h.w.view().pos(id).distance_to(parked)).is_less(0.05)
	_assert_never_bridged(h)


func test_release_by_the_button_sends_nothing_afterwards() -> void:
	var h: HandoffRig = _scene()
	var id: int = _crawler
	assert_bool(h.possess(A, id)).is_true()
	h.pilots[A] = _stick_of(0.5)
	h.step(20)
	var sent: Array[Vector2i] = _tap(h, A)
	h.pilots[A] = _stick_of(0.0, 0.0, 0.0, PilotInput.RELEASE)
	assert_int(h.until(A, Prediction.State.NONE, 40)).is_greater(0)
	assert_int(h.rig.session.possessed_of(0)).is_equal(EntityId.NULL_ID)
	h.step(10)                                                               # packets in flight land
	var n: int = sent.size()
	h.step(30)
	assert_int(sent.size()).is_equal(n)
	assert_int(_inputs(h).rejected_epoch).is_equal(0)
	_assert_never_bridged(h)


func test_hand_over_of_a_tower_moves_the_input_stream_to_the_new_epoch() -> void:
	var h: HandoffRig = _scene()
	var id: int = _turret
	assert_bool(h.possess(A, id)).is_true()
	h.pilots[A] = _stick_of(0.0, 0.3)
	h.step(20)
	var _seq: int = h.rig.clients[B].send_command(ControlTestKit.request(MATE, id))
	h.step(10)
	var _seq2: int = h.rig.clients[A].send_command(CommandPayload.handover(0, id, MATE))
	h.pilots[B] = _stick_of(0.0, -0.3)
	assert_int(h.until(B, Prediction.State.PREDICTING, 40)).is_greater(0)
	assert_int(h.until(A, Prediction.State.NONE, 40)).is_greater_equal(0)
	h.step(10)
	var from_a: Array[Vector2i] = _tap(h, A)
	var from_b: Array[Vector2i] = _tap(h, B)
	h.clear_log()
	h.overlay_at.clear()
	h.step(30)
	assert_int(from_a.size()).is_equal(0)
	assert_int(from_b.size()).is_between(27, 31)                             # one INPUT per tick, TARGET loses 3 %
	for v: Vector2i in from_b:
		assert_int(v.x).is_equal(h.rig.session.epoch_of(MATE))
	assert_int(_inputs(h, MATE).rejected_epoch).is_equal(0)
	_assert_input_only(h, B)
	_assert_never_bridged(h)                                                 # the hand-over LINK_BRIDGE is over


func test_ship_tower_ship_re_seeds_the_prediction() -> void:
	var h: HandoffRig = _scene()
	var turret: int = _turret
	var dart: int = _dart
	var p: Prediction = h.rig.clients[A].prediction
	assert_bool(h.possess(A, dart)).is_true()
	h.pilots[A] = _stick_of(0.8, 0.0, 0.1)
	h.step(30)
	assert_bool(p.predicted).is_true()
	var first_epoch: int = p.epoch
	h.pilots[A] = _stick_of(0.0, 0.5)
	assert_bool(h.possess(A, turret)).is_true()
	h.step(20)
	_assert_input_only(h, A)
	assert_int(p.epoch).is_equal(first_epoch + 1)
	h.pilots[A] = _stick_of(0.8, 0.0, 0.1)
	assert_bool(h.possess(A, dart)).is_true()
	var snaps: int = p.stats.hard_snaps
	h.step(30)
	assert_bool(p.predicted).is_true()
	assert_int(p.epoch).is_equal(first_epoch + 2)
	assert_int(p.ack_tick).is_equal(h.acks[h.acks.size() - 1].tick)
	assert_object(p.render_state(1.0)).is_not_null()
	var st: ShipState = ShipState.new()
	assert_bool(p.state_at(h.w.tick(), st)).is_true()
	assert_float(st.p.distance_to(h.w.view().pos(dart))).is_less(1.0)
	assert_int(p.stats.hard_snaps).is_equal(snaps)
	assert_int(_inputs(h).rejected_epoch).is_equal(0)


func test_a_refused_switch_keeps_flying_the_held_unit() -> void:
	var h: HandoffRig = _scene()
	var id: int = _turret
	var taken: int = _crawler
	assert_bool(h.possess(B, taken)).is_true()
	h.pilots[B] = _stick_of(0.0)
	assert_bool(h.possess(A, id)).is_true()
	h.pilots[A] = _stick_of(0.0, 0.5)
	h.step(20)
	h.unit = id
	h.clear_log()
	var _seq: int = h.rig.clients[A].send_command(Command.possess(0, taken))                 # piloted by the teammate: refused
	assert_int(h.client_state(A)).is_equal(Prediction.State.REQUESTED)
	assert_int(h.until(A, Prediction.State.PREDICTING, 40)).is_greater(0)
	h.step(50)                                                               # the refusal window is asserted too
	_assert_input_only(h, A)
	assert_int(h.rig.session.possessed_of(0)).is_equal(id)
	_assert_never_bridged(h)                                                 # silent only for the refusal's round trip
