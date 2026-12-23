extends GdUnitTestSuite
## NET-20 reconnect_test (04 s5.5, s5.7, s11.4; R0 B.19 A-101; NQ5): a lost link over LocalTransport with the
## MOBILE_SWITCH and TAB_STALL presets; the reconnect order; possession kept when the server had not timed the old link
## out; grace, BOT_TAKEOVER, LEAVE(QUIT); single-use secret; takeover of a live seat; kick ban; transport fallback.

const GRACE_TICKS: int = 3600


static func _world() -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 600.0))
	var _d0: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0, 0.0), Vector3(0.0, 40.0, 0.0))
	var _d1: int = WorldTestKit.spawn(w, &"dart", 1, 1, WorldTestKit.at(430.0, 100.0), Vector3(0.0, 40.0, 0.0))
	return w


static func _dart(w: SimWorld, owner: int) -> int:
	for id: int in w.view().ships():
		if w.view().owner(id) == owner:
			return id
	return 0


func _two(model: FaultModel = null) -> ReconnectRig:
	var r: ReconnectRig = ReconnectRig.new(_world(), model)
	var _a: ClientSession = r.add_client(0, 0)
	var _b: ClientSession = r.add_client(1, 0)
	var _n: int = r.rig.join_all(200)
	r.step(40)
	return r


## Full thrust, nose held near the horizon at about 300 m: survives any input latency for the length of a test.
static func _level(view: SimView, id: int) -> PilotInput:
	var input: PilotInput = ServerRig.hold_altitude(view, id, 300.0)
	var p: Vector3 = view.pos(id)
	var climb: float = 0.15 * clampf((300.0 - (p.length() - Sphere.PLANET_RADIUS)) * 0.01, -1.0, 1.0)
	input.thrust = 1.0
	input.pitch = clampf((climb + view.basis(id).z.dot(p.normalized())) * 1.5, -1.0, 1.0)
	return input


func _possess(r: ReconnectRig) -> int:
	var id: int = _dart(r.rig.world, 0)
	var _seq: int = r.rig.clients[0].send_command(Command.possess(0, id))
	for _i: int in 60:
		r.rig.send_input(0, ServerRig.hold_altitude(r.rig.world.view(), id, 120.0))
		r.step()
	assert_int(r.rig.clients[0].prediction.state).is_equal(Prediction.State.PREDICTING)
	return id


func test_a_reconnect_before_the_old_link_times_out_resumes_possession() -> void:
	var r: ReconnectRig = _two(FaultModel.preset(FaultModel.Preset.MOBILE_SWITCH))
	var cs: ClientSession = r.rig.clients[0]
	var id: int = _possess(r)
	var session_id: int = cs.welcome.session_id
	var secret: PackedByteArray = cs.welcome.secret.duplicate()
	var epoch: int = r.rig.session.epoch_of(0)
	while r.rig.steps < 900:                           # to the preset's loss window, the pilot holding the Dart up
		r.rig.send_input(0, _level(r.rig.world.view(), id))
		r.step()
	r.online[0] = 0
	r.sever(0)
	assert_int(cs.state).is_equal(ClientSession.State.RECONNECTING)
	assert_int(cs.prediction.state).is_equal(Prediction.State.SUSPENDED)
	r.step_to(1000)
	assert_int(r.rig.session.peers().size()).is_equal(2)       # the server still has the old link
	r.clear_log(0)
	r.online[0] = 1
	r.step_to(1020)                                    # the window ends
	var took: int = r.until_playing(0, 90)
	assert_int(took).is_less_equal(60)                 # within 2 s of connectivity
	r.step(20)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(cs.welcome.session_id).is_equal(session_id)
	assert_array(Array(cs.welcome.secret)).is_not_equal(Array(secret))
	assert_int(cs.prediction.state).is_equal(Prediction.State.PREDICTING)      # POSSESS_ACK came again
	assert_int(r.rig.world.view().possessor(id)).is_equal(0)
	assert_int(r.rig.session.epoch_of(0)).is_equal(epoch)
	assert_int(r.log[0].find(Protocol.POSSESS_ACK)).is_greater(0)
	assert_int(r.rig.session.peers().size()).is_equal(2)
	assert_bool(r.roster_complete(0)).is_true()
	assert_int(r.status_of(1, 0)).is_equal(Protocol.PlayerStatus.RECONNECTED)
	assert_int(r.log[1].find(Protocol.RELEASED)).is_equal(-1)
	assert_int(r.rig.total_malformed()).is_equal(0)


func _assert_order(log: PackedInt32Array, order: PackedInt32Array) -> void:
	var at: int = -1
	for want: int in order:
		var found: int = log.find(want, at + 1)
		assert_int(found).override_failure_message("0x%02X after index %d in %s" % [want, at, str(log)]).is_greater(at)
		at = found


func test_the_reconnect_sends_meta_keyframe_detail_team_state_match_state_in_order() -> void:
	var r: ReconnectRig = _two()
	r.cut(0)
	r.clear_log(0)
	assert_int(r.until_playing(0, 60)).is_less(60)
	r.step(2)
	_assert_order(r.log[0], PackedInt32Array([Protocol.WELCOME, Protocol.ENTITY_META, Protocol.KEYFRAME,
			Protocol.TEAM_DETAIL, Protocol.TEAM_STATE, Protocol.MATCH_STATE]))


func test_mobile_switch_after_the_server_timed_out_sends_meta_keyframe_detail_state_in_order() -> void:
	var r: ReconnectRig = _two(FaultModel.preset(FaultModel.Preset.MOBILE_SWITCH))
	var cs: ClientSession = r.rig.clients[0]
	var id: int = _possess(r)
	r.step_to(900)
	r.online[0] = 0
	r.cut(0)
	r.step(12)
	assert_int(r.rig.world.view().possessor(id)).is_equal(-1)                  # C12: released at once
	# (channel 0 to the teammate is held until the loss window ends)
	assert_int(r.rig.session.reconnect.status[0]).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	r.step_to(1000)
	r.clear_log(0)
	var kf: int = cs.keyframes_applied
	r.online[0] = 1
	assert_int(r.until_playing(0, 150)).is_less_equal(80)
	r.step(30)
	# channel 3 is ordered; the whole order across channels is the clean-link test's
	_assert_order(r.log[0], PackedInt32Array([Protocol.ENTITY_META, Protocol.KEYFRAME, Protocol.TEAM_DETAIL]))
	assert_int(r.log[0].find(Protocol.POSSESS_ACK)).is_equal(-1)
	assert_int(cs.prediction.state).is_equal(Prediction.State.NONE)
	assert_int(cs.keyframes_applied).is_greater(kf - 1)
	assert_int(cs.keyframes_applied).is_greater(0)
	assert_bool(cs.view().detail.received).is_true()
	assert_bool(r.roster_complete(0)).is_true()
	assert_bool(r.rig.world.view().player_state(0).connected).is_true()
	assert_int(r.status_of(0, 0)).is_equal(Protocol.PlayerStatus.RECONNECTED)
	assert_int(r.rig.total_malformed()).is_equal(0)


func test_tab_stall_with_the_link_up_resumes_from_a_keyframe() -> void:
	var r: ReconnectRig = _two(FaultModel.preset(FaultModel.Preset.TAB_STALL))
	var cs: ClientSession = r.rig.clients[0]
	r.step_to(1200)
	var kf: int = cs.keyframes_applied
	var until: int = 1200 + 45 * 30
	r.step_to(until + 60)                              # 2 s after the 45 s stall ends
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(cs.keyframes_applied).is_greater(kf)
	assert_int(cs.ack_tick()).is_greater(until)
	assert_bool(r.roster_complete(0)).is_true()
	assert_int(r.connects[0]).is_equal(0)
	assert_int(r.rig.total_malformed()).is_equal(0)


func test_tab_stall_past_the_server_timeout_reconnects_when_the_tab_wakes() -> void:
	var r: ReconnectRig = _two(FaultModel.preset(FaultModel.Preset.TAB_STALL))
	var cs: ClientSession = r.rig.clients[0]
	r.step_to(1200)
	r.rig.frozen[0] = 1
	r.step_to(1200 + 20 * 30)
	r.cut(0)
	r.step_to(1200 + 45 * 30)
	r.rig.frozen[0] = 0
	assert_int(r.until_playing(0, 90)).is_less_equal(60)
	r.step(30)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_bool(r.roster_complete(0)).is_true()
	assert_int(r.connects[0]).is_equal(1)
	assert_int(r.rig.total_malformed()).is_equal(0)


func test_a_secret_works_once() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var session_id: int = cs.welcome.session_id
	var secret: PackedByteArray = cs.welcome.secret.duplicate()
	r.cut(0)
	assert_int(r.until_playing(0, 60)).is_less(60)
	assert_array(Array(cs.welcome.secret)).is_not_equal(Array(secret))
	var replay: ClientSession = r.hello_as(session_id, secret)
	assert_int(replay.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	var wrong: PackedByteArray = cs.welcome.secret.duplicate()
	wrong[0] = wrong[0] ^ 1
	assert_int(r.hello_as(session_id, wrong).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(r.hello_as(session_id + 1, cs.welcome.secret).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)


func test_the_secret_takes_a_seat_whose_link_is_still_up_instead_of_match_full() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var other: ClientSession = r.hello_as(cs.welcome.session_id, cs.welcome.secret)
	assert_int(other.refuse_reason).is_equal(-1)
	assert_int(other.welcome.slot).is_equal(0)
	r.step(4)
	assert_bool(r.rig.world.view().player_state(0).connected).is_true()


func test_a_new_token_of_the_same_user_takes_the_live_seat() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var r: ReconnectRig = ReconnectRig.new(_world())
	r.rig.session.add_human_seat(2, 1)
	r.rig.session.tokens = JoinTokenKit.verifier(d)
	var at: int = int(d["issued_at"]) + 10
	r.rig.session.tokens.unix_time = func() -> int: return at
	var first: ClientSession = r.hello_as(0, PackedByteArray(), JoinTokenKit.bytes(d, "player"), 30)
	assert_int(first.welcome.slot).is_equal(2)
	var claims: JoinToken = JoinToken.decode(JoinTokenKit.bytes(d, "player"))
	claims.nonce[0] = claims.nonce[0] ^ 1
	var second: ClientSession = r.hello_as(0, PackedByteArray(), claims.encode(JoinTokenKit.key(d, "current")), 30)
	assert_int(second.refuse_reason).is_equal(-1)
	assert_int(second.welcome.slot).is_equal(2)
	assert_int(r.rig.session.peers().size()).is_equal(1)
	assert_bool(r.rig.world.view().player_state(2).connected).is_true()


func test_grace_runs_out_into_bot_takeover_and_the_player_can_still_return() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	r.online[0] = 0
	r.cut(0)
	r.step(10)
	var flow: ReconnectFlow = r.rig.session.reconnect
	var since: int = r.rig.world.view().player_state(0).disconnect_tick
	assert_int(flow.grace_until[0]).is_equal(since + GRACE_TICKS)
	var sent: int = r.rig.clients[1].view().players.status_tick[0]
	assert_int(sent).is_greater(0)
	while r.rig.world.tick() < since + GRACE_TICKS - 1:
		r.step()
	assert_int(r.status_of(1, 0)).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	assert_array(r.takeovers).is_empty()
	r.step(3)
	assert_int(r.status_of(1, 0)).is_equal(Protocol.PlayerStatus.BOT_TAKEOVER)
	assert_array(r.takeovers).is_equal([Vector2i(0, 0)])
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)      # its own 120 s window closed
	var back: ClientSession = r.hello_as(cs.welcome.session_id, cs.welcome.secret, PackedByteArray(), 30)
	assert_int(back.refuse_reason).is_equal(-1)
	assert_int(back.state).is_equal(ClientSession.State.LOADING)


func test_leave_quit_hands_over_at_once_and_to_menu_keeps_the_grace() -> void:
	var r: ReconnectRig = _two()
	var a: ClientSession = r.rig.clients[0]
	var b: ClientSession = r.rig.clients[1]
	var secret: PackedByteArray = a.welcome.secret.duplicate()
	a.leave(Protocol.LeaveReason.QUIT)
	r.rig.frozen[0] = 1
	r.step(3)
	assert_array(r.takeovers).is_equal([Vector2i(0, 1)])
	assert_int(r.status_of(1, 0)).is_equal(Protocol.PlayerStatus.LEFT)
	assert_bool(r.rig.world.view().player_state(0).connected).is_false()
	assert_int(r.hello_as(a.welcome.session_id, secret).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	b.leave()
	r.rig.frozen[1] = 1
	r.step(3)
	assert_int(r.rig.session.reconnect.status[1]).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	assert_array(r.takeovers).is_equal([Vector2i(0, 1)])


func test_a_kicked_player_is_refused_for_a_minute() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var p: ServerPeer = r.rig.session.peer_of_slot(0)
	r.rig.frozen[0] = 1
	p.link.add_strike(r.rig.session.limits.strike_limit, r.rig.session.now_ms())
	r.step(30)
	assert_int(r.rig.session.reconnect.status[0]).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	var again: ClientSession = r.hello_as(cs.welcome.session_id, cs.welcome.secret)
	assert_int(again.refuse_reason).is_equal(Protocol.RefuseReason.RATE_LIMIT)
	r.step(61 * 30)
	assert_int(r.hello_as(cs.welcome.session_id, cs.welcome.secret).refuse_reason).is_equal(-1)


func test_the_fallback_transport_is_tried_when_the_first_one_stays_dead() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var dead: Array[int] = [0]
	var fallback: Callable = cs.reconnect.connectors[0]
	cs.reconnect.connectors.assign([func() -> Transport:
		dead[0] += 1
		return Transport.new(), fallback])
	r.cut(0)
	assert_int(r.until_playing(0, 200)).is_less(200)
	assert_int(dead[0]).is_equal(1)
	assert_int(cs.reconnect.used).is_equal(1)
	assert_int(r.connects[0]).is_equal(1)


func test_the_client_gives_up_after_the_window() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	r.online[0] = 0
	r.cut(0)
	r.step(GRACE_TICKS - 30)
	assert_int(cs.state).is_equal(ClientSession.State.RECONNECTING)
	r.step(90)
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)


func test_leave_quit_starts_the_adjutant_caretaker_at_once_and_the_return_stops_it() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var rig: ServerRig = ServerRig.new(w, Ai29Kit.content(), hook.driver)
	var a: ClientSession = rig.add_client(0, 0)
	var _b: ClientSession = rig.add_client(2, 1)
	assert_int(rig.join_all(300)).is_less(300)
	var adj: Adjutant = hook.driver.adjutant()
	a.leave(Protocol.LeaveReason.QUIT)
	rig.step(10)
	rig.frozen[0] = 1
	assert_bool(adj.caretaker(0)).is_true()            # no 120 s grace for a quitter
	assert_bool(adj.caretaker(2)).is_false()
	var back: ClientSession = rig.add_client(0, 0, false)
	for _i: int in 300:
		if back.state != ClientSession.State.PLAYING:
			rig.step()
	assert_int(back.state).is_equal(ClientSession.State.PLAYING)
	rig.step(PlayerTable.SLOTS + 2)
	assert_bool(adj.caretaker(0)).is_false()
	assert_int(adj.profile_of(0)).is_equal(-1)         # the profile it ran before


func test_a_dropped_link_keeps_the_adjutant_waiting_for_the_grace() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var rig: ServerRig = ServerRig.new(w, Ai29Kit.content(), hook.driver)
	var a: ClientSession = rig.add_client(0, 0)
	assert_int(rig.join_all(300)).is_less(300)
	a.leave(Protocol.LeaveReason.TO_MENU)
	rig.step(60)
	assert_int(rig.session.reconnect.status[0]).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	assert_bool(hook.driver.adjutant().caretaker(0)).is_false()


func test_a_welcome_lost_with_its_link_once_or_twice_does_not_lock_the_player_out() -> void:
	for losses: int in [1, 2]:
		var r: ReconnectRig = _two()
		var cs: ClientSession = r.rig.clients[0]
		var first: PackedByteArray = cs.welcome.secret.duplicate()
		r.sever(0)
		for _k: int in losses:
			assert_bool(r.lose_next_welcome(0, 0)).is_true()
			assert_array(Array(cs.welcome.secret)).is_equal(Array(first))     # the client never saw the new one
		assert_int(r.until_playing(0, 400)).is_less(400)
		assert_int(cs.refuse_reason).is_equal(-1)
		assert_array(Array(cs.welcome.secret)).is_not_equal(Array(first))
		r.rig.frozen[0] = 1
		assert_int(r.hello_as(cs.welcome.session_id, first).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)


func test_a_welcome_received_but_not_loaded_leaves_that_secret_valid() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var first: PackedByteArray = cs.welcome.secret.duplicate()
	r.sever(0)
	for _i: int in 200:                                        # the WELCOME arrives, LOADED is never sent
		if cs.state == ClientSession.State.LOADING:
			break
		r.rig.load_at[0] = 1 << 30
		r.step()
	var second: PackedByteArray = cs.welcome.secret.duplicate()
	assert_array(Array(second)).is_not_equal(Array(first))
	r.sever(0)
	r.rig.load_at[0] = 0
	assert_int(r.until_playing(0, 400)).is_less(400)
	r.rig.frozen[0] = 1
	for old: PackedByteArray in [first, second]:
		assert_int(r.hello_as(cs.welcome.session_id, old).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)


func test_the_kick_ban_holds_while_the_kicked_link_is_still_closing() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	var secret: PackedByteArray = cs.welcome.secret.duplicate()
	var p: ServerPeer = r.rig.session.peer_of_slot(0)
	r.rig.frozen[0] = 1
	p.link.add_strike(r.rig.session.limits.strike_limit, r.rig.session.now_ms())
	r.step(1)
	assert_int(r.rig.session.peers().size()).is_equal(2)      # still CLOSING
	assert_int(r.hello_as(cs.welcome.session_id, secret).refuse_reason).is_equal(Protocol.RefuseReason.RATE_LIMIT)


func test_a_second_kick_after_the_first_ban_ran_out_bans_again_while_closing() -> void:
	var r: ReconnectRig = _two()
	var cs: ClientSession = r.rig.clients[0]
	r.rig.session.limits.kick_ban_ms = 1000
	r.rig.session.peer_of_slot(0).link.add_strike(r.rig.session.limits.strike_limit, r.rig.session.now_ms())
	r.rig.frozen[0] = 1
	r.step(60)                                                 # closed, dropped, and the 1 s ban is over
	r.rig.frozen[0] = 0
	cs.reconnect.connectors.clear()
	var back: ClientSession = r.hello_as(cs.welcome.session_id, cs.welcome.secret.duplicate())
	back.mark_loaded(back.welcome.map_hash)
	for _i: int in 30:
		r.rig.clock.advance_tick()
		r.rig.session.tick()
		back.tick()
	assert_int(back.state).is_equal(ClientSession.State.PLAYING)
	var p: ServerPeer = r.rig.session.peer_of_slot(0)
	p.link.add_strike(r.rig.session.limits.strike_limit, r.rig.session.now_ms())
	r.rig.clock.advance_tick()
	r.rig.session.tick()
	assert_int(r.hello_as(back.welcome.session_id, back.welcome.secret.duplicate()).refuse_reason) \
			.is_equal(Protocol.RefuseReason.RATE_LIMIT)


func test_a_seat_in_its_grace_is_not_taken_by_a_stranger_without_a_token_match() -> void:
	var r: ReconnectRig = ReconnectRig.new(WorldTestKit.world())
	var cs: ClientSession = r.add_client(2, 1, PackedByteArray([1, 2, 3]))
	assert_int(r.until_playing(0, 100)).is_less(100)
	r.online[0] = 0
	r.cut(0)
	r.step(5)
	var stranger: ClientSession = r.hello_as(0, PackedByteArray())
	assert_int(stranger.refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)
	r.online[0] = 1
	assert_int(r.until_playing(0, 400)).is_less(400)
	assert_int(cs.welcome.slot).is_equal(2)


func test_without_a_token_a_lost_first_welcome_does_not_hold_the_seat_against_the_retry() -> void:
	var r: ReconnectRig = ReconnectRig.new(WorldTestKit.world())
	var cs: ClientSession = r.add_client(2, 1, PackedByteArray([1, 2, 3]))
	r.rig.frozen[0] = 1
	r.step(1)                                                   # connected, HELLO not yet read
	r.rig.frozen[0] = 0
	cs.tick()
	var conn: int = r.rig.endpoints[0].server_conn_of()
	assert_bool(r.lose_next_welcome(0, 2)).is_true()
	r.rig.server.close(conn, Transport.DisconnectReason.TIMEOUT)   # both ends know the link is gone
	assert_int(r.until_playing(0, 600)).is_less(600)
	assert_int(cs.refuse_reason).is_equal(-1)
	assert_int(cs.welcome.slot).is_equal(2)
