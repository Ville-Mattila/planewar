extends GdUnitTestSuite
## NET-18 state machine of 04 s5.2 end to end (ServerSession + ClientSession over LocalTransport, 150 ms RTT, the
## server's own POSSESS_ACK / RELEASED, NET-19): a rejected or unanswered request falls back to NONE; a stale ACK or
## RELEASED is dropped; a server-side re-possession makes the old epoch's inputs die at the server (rejected_epoch) until
## the new ACK resets the stream; RELEASE pressed -> RELEASING + COMMAND(RELEASE); a DEATH holds 1.5 s; the ceiling is a
## forced release; a disconnect suspends and a new ACK of the same entity resumes; a stall reuses the last input under the A-44
## mask; a teleport is one hard snap.


static func _rtt150() -> FaultModel:
	var m: FaultModel = FaultModel.new()
	m.latency_ms = 75.0
	return m


func _flying() -> PredictionRig:
	var w: SimWorld = WorldTestKit.world()
	var id: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0), Vector3(0.0, 100.0, 0.0))
	var r: PredictionRig = PredictionRig.new(w, _rtt150())
	assert_bool(r.join()).is_true()
	assert_bool(r.possess(id)).is_true()
	for k: int in 20:
		r.fly(PredictionRig.stick(k))
	return r


func _steps_until(r: PredictionRig, s: int, n: int) -> int:
	for i: int in n:
		if r.cs.prediction.state == s:
			return i
		r.fly(PilotInput.new())
	return -1


func test_rejected_request_and_unanswered_request_fall_back_to_none() -> void:
	var w: SimWorld = WorldTestKit.world()
	var enemy: int = WorldTestKit.spawn(w, &"dart", 1, 1, WorldTestKit.at(700.0, 300.0), Vector3(0.0, 100.0, 0.0))
	var r: PredictionRig = PredictionRig.new(w, _rtt150())
	assert_bool(r.join()).is_true()
	var _seq: int = r.cs.send_command(Command.possess(0, enemy))
	assert_int(r.cs.prediction.state).is_equal(Prediction.State.REQUESTED)
	assert_int(_steps_until(r, Prediction.State.NONE, 20)).is_greater(0)          # COMMAND_RESULT rejected
	r.cs.prediction.request(999)                                                   # a COMMAND the server never answers
	assert_int(r.cs.prediction.state).is_equal(Prediction.State.REQUESTED)
	var n: int = _steps_until(r, Prediction.State.NONE, 90)
	assert_int(n).is_greater_equal(Prediction.REQUEST_TIMEOUT_TICKS)
	assert_int(r.rig.session.possessed_of(0)).is_equal(EntityId.NULL_ID)


func test_stale_ack_and_released_are_dropped() -> void:
	var r: PredictionRig = _flying()
	var p: Prediction = r.cs.prediction
	var e: int = p.epoch
	r.inject_ack(-1)
	r.inject_released(Protocol.ReleaseReason.PLAYER, (e - 1) & 0xFFFF)
	for _k: int in 10:
		r.fly(PilotInput.new())
	assert_int(p.stats.stale_dropped).is_equal(2)
	assert_int(p.state).is_equal(Prediction.State.PREDICTING)
	assert_int(p.epoch).is_equal(e)


func test_old_epoch_inputs_die_at_the_server_until_the_new_ack() -> void:
	var r: PredictionRig = _flying()
	var w: SimWorld = r.w
	var other: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0, 400.0), Vector3(0.0, 100.0, 0.0))
	r.fly(PilotInput.new())
	var ib: InputBuffer = r.rig.session.peer_of_slot(0).inputs
	var old_epoch: int = r.cs.prediction.epoch
	var _c: CommandResult = w.apply_command(Command.possess(0, other))             # server-side switch: epoch + 1
	r.unit = other
	for _k: int in 30:
		r.fly(PredictionRig.stick(5))
	assert_int(ib.rejected_epoch).is_greater(0)                                    # the old stream was dropped whole
	assert_int(r.cs.prediction.epoch).is_equal(old_epoch + 1)
	assert_int(r.cs.prediction.entity).is_equal(other)
	assert_int(r.cs.prediction.epoch).is_equal(r.rig.session.epoch_of(0))
	assert_int(r.cs.prediction.state).is_equal(Prediction.State.PREDICTING)
	var after: int = ib.rejected_epoch
	for _k: int in 30:
		r.fly(PredictionRig.stick(5))
	assert_int(ib.rejected_epoch).is_equal(after)                                  # the new stream is accepted
	assert_int(r.cs.prediction.stats.hard_snaps).is_equal(0)


func test_release_button_then_released_player_returns_to_none() -> void:
	var r: PredictionRig = _flying()
	var i: PilotInput = PilotInput.new()
	i.buttons = PilotInput.RELEASE
	r.fly(i)
	assert_int(r.cs.prediction.state).is_equal(Prediction.State.RELEASING)
	assert_int(_steps_until(r, Prediction.State.NONE, 12)).is_greater(0)            # COMMAND(RELEASE) out, RELEASED back
	assert_int(r.rig.session.possessed_of(0)).is_equal(EntityId.NULL_ID)
	assert_int(r.cs.prediction.release_reason).is_equal(Protocol.ReleaseReason.PLAYER)


func test_death_holds_then_none_and_ceiling_is_forced() -> void:
	var r: PredictionRig = _flying()
	var _k: CommandResult = r.w.apply_command(CommandPayload.debug_set(0, r.unit, CommandPayload.SET_KILL, 1.0))
	assert_int(_steps_until(r, Prediction.State.DEAD_HOLD, 10)).is_greater(0)
	assert_int(r.cs.prediction.release_reason).is_equal(Protocol.ReleaseReason.DEATH)
	var n: int = _steps_until(r, Prediction.State.NONE, 60)
	assert_int(n).is_between(Prediction.DEAD_HOLD_TICKS - 2, Prediction.DEAD_HOLD_TICKS + 1)
	var q: PredictionRig = _flying()
	var s: int = EntityId.slot(q.unit)
	q.w.store().pos[s] = q.w.store().pos[s].normalized() * (Sphere.PLANET_RADIUS + Sphere.CEILING_HARD + 1.0)
	assert_int(_steps_until(q, Prediction.State.FORCED_OUT, 10)).is_greater(0)
	assert_int(q.cs.prediction.release_reason).is_equal(Protocol.ReleaseReason.CEILING)
	assert_int(_steps_until(q, Prediction.State.NONE, 3)).is_greater_equal(0)


func test_suspend_then_ack_of_the_same_entity_resumes() -> void:
	var r: PredictionRig = _flying()
	r.cs.prediction.suspend()
	assert_int(r.cs.prediction.state).is_equal(Prediction.State.SUSPENDED)
	r.rig.session.peer_of_slot(0).acked_epoch = HandoffFlow.NOT_ACKED               # what a new connection starts with (NET-20)
	assert_int(_steps_until(r, Prediction.State.PREDICTING, 10)).is_greater(0)


func test_a_stall_reuses_the_last_input_under_the_a44_mask() -> void:
	var r: PredictionRig = _flying()
	var i: PilotInput = PilotInput.new()
	i.pitch = 0.5
	i.buttons = PilotInput.BOOST | PilotInput.BRAKE | PilotInput.FLIP | PilotInput.FIRE1 | PilotInput.FIRE2 | PilotInput.DOCK
	r.fly(i)
	var p: Prediction = r.cs.prediction
	var o: PilotInput = PilotInput.new()
	p.ring.input_of(p.newest, o)
	assert_int(o.buttons).is_equal(i.buttons)
	for _k: int in 3:
		r.cs.set_pilot_input(null)
		r.rig.step()
		p.ring.input_of(p.newest, o)
		assert_int(o.buttons).is_equal(PilotInput.BOOST | PilotInput.BRAKE)
		assert_float(o.pitch).is_equal_approx(0.5, 0.01)


func test_a_teleport_is_one_hard_snap() -> void:
	var r: PredictionRig = _flying()
	var s: int = EntityId.slot(r.unit)
	r.w.store().pos[s] += r.w.store().up[s] * 30.0
	for k: int in 40:
		r.fly(PredictionRig.stick(k))
	var p: Prediction = r.cs.prediction
	assert_int(p.stats.hard_snaps).is_equal(1)
	var scratch: ShipState = ShipState.new()
	var t: int = p.stats.error_ticks[p.stats.error_ticks.size() - 1]
	assert_float(r.truth_error(t, scratch)).is_less(1.0)
