extends GdUnitTestSuite
## NET-26 (04 s13.3, s11.1; R0 A-194): the spectator role. A token role and `delayed` flag, no seat, the whole world,
## no commands or possession (never a POSSESS_ACK), every message but WELCOME / REFUSE / ADMIN_NOTICE / PONG 300 ticks
## late, at most `spectators_max` of them, a delay buffer of at most 240 KB.

const DELAY: int = 300

var _d: Dictionary = JoinTokenKit.doc()


static func _world() -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 900.0))
	var _d0: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0, 0.0), Vector3(0.0, 40.0, 0.0))
	var _d1: int = WorldTestKit.spawn(w, &"dart", 1, 1, WorldTestKit.at(430.0, 100.0), Vector3(0.0, 40.0, 0.0))
	return w


static func _match(tokens: JoinTokenVerifier = null) -> SpectatorRig:
	var rig: ServerRig = ServerRig.new(_world(), WorldTestKit.content())
	rig.session.tokens = tokens
	return SpectatorRig.new(rig)


static func _dart(w: SimWorld, owner: int) -> int:
	for id: int in w.view().ships():
		if w.view().owner(id) == owner:
			return id
	return 0


func _tokens() -> JoinTokenVerifier:
	var v: JoinTokenVerifier = JoinTokenKit.verifier(_d)
	var issued: int = _d["issued_at"]
	v.unix_time = func() -> int: return issued + 10
	return v


## A signed spectator token like the fixture's, with its own nonce and flags.
func _token(nonce: int, flags: int = JoinToken.Flag.DELAYED, role: int = Protocol.Role.SPECTATOR,
		slot: int = JoinToken.SPECTATOR_SLOT) -> PackedByteArray:
	var t: JoinToken = JoinTokenKit.token_of(JoinTokenKit.row(_d, "spectator")["claims"])
	t.nonce[0] = nonce
	t.flags = flags
	t.role = role
	t.slot = slot
	return t.encode(JoinTokenKit.key(_d, "current"))


func test_the_spectator_stream_is_delayed_300_ticks_and_the_join_takes_no_seat() -> void:
	var s: SpectatorRig = _match()
	var _a: ClientSession = s.rig.add_client(0, 0)
	var _b: ClientSession = s.rig.add_client(1, 1)
	var _j: int = s.rig.join_all(100)
	s.step(20)
	var cs: ClientSession = s.add()
	s.step(4)
	assert_int(cs.welcome.slot).is_equal(Protocol.SLOT_SPECTATOR)
	assert_int(cs.welcome.session_id).is_equal(0)
	assert_int(s.peer().delayed.delay_ticks).is_equal(DELAY)
	assert_int(s.rig.session.seat_key.size()).is_equal(2)
	var joined_at: int = s.rig.world.tick()
	s.step(20)
	s.rig.clients[0].send_command(Command.possess(0, _dart(s.rig.world, 0)))
	s.step(DELAY - 30)
	assert_int(cs.state).is_equal(ClientSession.State.LOADING)
	for row: PackedInt32Array in s.got[0]:
		assert_int(row[0]).is_equal(Protocol.WELCOME if row[0] != Protocol.PONG else Protocol.PONG)
	s.step(400)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	var least: int = 1 << 30
	var most: int = 0
	var seen: Dictionary = {}
	for row: PackedInt32Array in s.got[0]:
		if row[2] >= 0:
			least = mini(least, row[3] - row[2])
			most = maxi(most, row[3] - row[2])
			seen[row[0]] = true
		elif row[0] != Protocol.WELCOME and row[0] != Protocol.PONG:
			assert_int(row[3] - joined_at).is_greater_equal(DELAY - 1)
		if row[0] == Protocol.SNAPSHOT:
			assert_int(row[1]).is_equal(Protocol.CH_EVENTS)       # reliable and ordered, so self-acked deltas hold
	print("NET-26 delay: %d..%d ticks over %d messages" % [least, most, s.got[0].size()])
	assert_int(least).is_greater_equal(DELAY - 1)
	assert_int(most).is_less_equal(DELAY + 1)
	for id: int in [Protocol.SNAPSHOT, Protocol.KEYFRAME, Protocol.EVENTS, Protocol.TEAM_DETAIL]:
		assert_bool(seen.has(id)).override_failure_message("id %d never arrived" % id).is_true()
	assert_int(int(s.ids().get(Protocol.TEAM_STATE, 0))).is_equal(0)
	assert_int(int(s.ids().get(Protocol.POSSESS_ACK, 0))).is_equal(0)
	assert_int(int(s.ids().get(Protocol.PLAYER_STATUS, 0))).is_greater(0)
	assert_int(cs.malformed + cs.decoder.malformed + cs.keyframes.malformed + cs.held).is_equal(0)
	assert_int(cs.snapshots_ok).is_greater(300)
	var p: ServerPeer = s.peer()
	assert_bool(p.store.acked_tick >= s.rig.world.tick() - 2).is_true()
	assert_int(p.keyframes_sent).is_equal(1)                       # no stale keyframe without client acks


func test_a_spectator_sees_the_whole_world_and_every_teams_events() -> void:
	var s: SpectatorRig = _match()
	var _a: ClientSession = s.rig.add_client(0, 0)
	var _j: int = s.rig.join_all(100)
	var cs: ClientSession = s.add()
	var id: int = _dart(s.rig.world, 0)
	s.step(20)
	s.rig.clients[0].send_command(Command.possess(0, id))
	s.step(DELAY + 80)
	var roster: Roster = cs.roster_sync.roster
	for list: PackedInt32Array in [s.rig.world.view().ships(), s.rig.world.view().structures()]:
		for e: int in list:
			assert_bool(roster.has(EntityId.slot(e))).is_true()
	assert_int(cs.view().possessor(id)).is_equal(0)


func test_a_spectator_link_cannot_command_possess_or_send_input() -> void:
	var s: SpectatorRig = _match()
	var _a: ClientSession = s.rig.add_client(0, 0)
	var _j: int = s.rig.join_all(100)
	var cs: ClientSession = s.add()
	s.step(DELAY + 20)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	var id: int = _dart(s.rig.world, 0)
	var applied: int = s.rig.session.commands_applied
	cs.send_command(Command.possess(0, id))
	var input: PackedByteArray = InputSender.new().build(0)
	if not input.is_empty():
		s.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_INPUT, input, false)
	for msg: PackedByteArray in [RosterCodec.encode_request_keyframe(Protocol.KeyframeRequest.DESYNC),
			PackedByteArray([Protocol.DOCTRINE_PICK, 0, 1])]:
		s.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, msg, true)
	var keyframes: int = s.peer().keyframes_sent
	s.step(DELAY + 20)
	assert_int(s.rig.session.commands_applied).is_equal(applied)
	assert_int(s.rig.world.view().possessor(id)).is_equal(-1)
	assert_int(s.rig.session.possessed_of(Protocol.SLOT_SPECTATOR)).is_equal(EntityId.NULL_ID)
	assert_int(int(s.ids().get(Protocol.POSSESS_ACK, 0))).is_equal(0)
	assert_int(int(s.ids().get(Protocol.RELEASED, 0))).is_equal(0)
	assert_int(int(s.ids().get(Protocol.COMMAND_RESULT, 0))).is_equal(1)
	assert_int(s.peer().keyframes_sent).is_equal(keyframes)


func test_follow_and_free_camera_hints_steer_the_interest() -> void:
	var s: SpectatorRig = _match()
	var cs: ClientSession = s.add()
	s.step(4)
	var id: int = _dart(s.rig.world, 1)
	cs.spectate(id)
	s.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL,
			PackedByteArray([Protocol.INTEREST_HINT, InterestClient.CameraTier.TACTICAL, 7, 0, 0, 0, 0, 0]), true)
	s.step(20)
	var p: ServerPeer = s.peer()
	assert_int(p.interest.follow).is_equal(EntityId.slot(id))
	assert_int(p.interest.focus_cell).is_equal(7)
	assert_int(p.interest.camera_tier).is_equal(InterestClient.CameraTier.TACTICAL)
	cs.spectate(EntityId.make(EntityId.slot(id), EntityId.gen(id) + 1))   # a stale generation follows nothing
	s.step(2)
	assert_int(p.interest.follow).is_equal(InterestClient.NONE)
	cs.spectate(0)
	s.step(2)
	assert_int(p.follow_id).is_equal(EntityId.NULL_ID)


func test_at_most_spectators_max_spectators_and_they_hold_no_seat() -> void:
	var s: SpectatorRig = _match()
	assert_int(s.rig.session.spectators.max_count).is_equal(4)
	for _k: int in 5:
		var _c: ClientSession = s.add()
	s.step(6)
	assert_int(s.rig.session.spectators.live(s.rig.session)).is_equal(4)
	assert_int(s.clients[4].refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)
	s.clients[0].leave()
	s.step(4)
	var again: ClientSession = s.add()
	s.step(6)
	assert_int(again.refuse_reason).is_equal(-1)


func test_the_token_role_and_the_hello_role_must_agree() -> void:
	var s: SpectatorRig = _match(_tokens())
	s.rig.session.add_human_seat(2, 1)
	for t: PackedByteArray in [JoinTokenKit.bytes(_d, "player"), _token(1, JoinToken.Flag.DELAYED, Protocol.Role.PLAYER),
			_token(2, JoinToken.Flag.DELAYED, Protocol.Role.SPECTATOR, 2), PackedByteArray()]:
		var cs: ClientSession = s.add(t)
		s.step(6)
		assert_int(cs.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(s.rig.session.seat_key[0]).is_equal(0)


func test_an_undelayed_token_is_served_live_with_client_acks() -> void:
	var s: SpectatorRig = _match(_tokens())
	var cs: ClientSession = s.add(_token(3, JoinToken.Flag.CHAT_ALLOWED))
	s.step(30)
	assert_object(s.peer().delayed).is_null()
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(s.peer().store.acked_tick).is_greater(s.rig.world.tick() - 6)   # its acks arrive: a delta base
	assert_int(int(s.ids().get(Protocol.POSSESS_ACK, 0))).is_equal(0)


func test_the_same_token_replaces_the_link_until_loaded_then_is_replayed() -> void:
	var s: SpectatorRig = _match(_tokens())
	var token: PackedByteArray = JoinTokenKit.bytes(_d, "spectator")
	var first: ClientSession = s.add(token)
	s.rig.clock.advance_tick()
	first.tick()
	s.rig.session.tick()                                       # WELCOME sent, never read: pending
	s.endpoints[0].sever()
	var second: ClientSession = s.add(token)
	s.step(8)
	assert_int(second.refuse_reason).is_equal(-1)
	assert_int(second.welcome.slot).is_equal(Protocol.SLOT_SPECTATOR)
	assert_int(s.rig.session.spectators.live(s.rig.session)).is_equal(1)
	var third: ClientSession = s.add(token)                     # LOADED was sent: burnt
	s.step(6)
	assert_int(third.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)


func test_a_quitting_spectator_forfeits_its_pending_token() -> void:
	var s: SpectatorRig = _match(_tokens())
	var token: PackedByteArray = JoinTokenKit.bytes(_d, "spectator")
	var cs: ClientSession = s.add(token)
	for _i: int in 6:
		s.rig.clock.advance_tick()
		s.rig.session.tick()
		cs.tick()                                              # no LOADED
	cs.leave(Protocol.LeaveReason.QUIT)
	s.rig.step(6)
	cs.tick()
	s.rig.step(6)
	assert_int(s.rig.session.tokens.check(token, s.rig.session.tokens.now_s())) \
			.is_equal(JoinTokenVerifier.Outcome.REPLAYED)


# `n` server ticks in which the spectator never sends LOADED.
func _server_ticks(s: SpectatorRig, cs: ClientSession, n: int) -> void:
	for _i: int in n:
		s.rig.clock.advance_tick()
		s.rig.session.tick()
		cs.tick()


func test_a_kicked_spectator_cannot_come_back_with_its_pending_token() -> void:
	var s: SpectatorRig = _match(_tokens())
	var token: PackedByteArray = JoinTokenKit.bytes(_d, "spectator")
	var cs: ClientSession = s.add(token)
	_server_ticks(s, cs, 6)
	s.peer().link.add_strike(s.rig.session.limits.strike_limit, s.rig.session.now_ms())
	var back: ClientSession = s.add(token)                      # the kicked link is still closing
	_server_ticks(s, back, 4)
	assert_int(back.refuse_reason).is_equal(Protocol.RefuseReason.RATE_LIMIT)
	_server_ticks(s, back, 60)                                  # dropped: the token is burnt
	assert_int(s.rig.session.tokens.check(token, s.rig.session.tokens.now_s())) \
			.is_equal(JoinTokenVerifier.Outcome.REPLAYED)


func test_a_seated_player_gets_no_spectator_view_of_its_own_match() -> void:
	var s: SpectatorRig = _match(_tokens())
	var player: JoinToken = JoinTokenKit.token_of(JoinTokenKit.row(_d, "player")["claims"])
	var mine: JoinToken = JoinTokenKit.token_of(JoinTokenKit.row(_d, "spectator")["claims"])
	mine.user_id = player.user_id
	var token: PackedByteArray = mine.encode(JoinTokenKit.key(_d, "current"))
	s.rig.session.spectators.seated_users.append(player.user_id)   # allocated, not yet joined
	var early: ClientSession = s.add(token)
	s.step(6)
	assert_int(early.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	s.rig.session.spectators.seated_users.clear()
	var _a: ClientSession = s.rig.add_client(2, 1, true, PackedByteArray(), JoinTokenKit.bytes(_d, "player"))
	var _j: int = s.rig.join_all(100)
	var late: ClientSession = s.add(token)
	s.step(6)
	assert_int(late.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)


func test_pong_and_welcome_carry_the_delayed_tick_and_do_not_show_the_end_early() -> void:
	var s: SpectatorRig = _match()
	var w: SimWorld = s.rig.world
	s.step(DELAY + 60)
	var cs: ClientSession = s.add()
	s.step(2)
	assert_int(cs.welcome.tick).is_between(w.tick() - DELAY - 4, w.tick() - DELAY)
	var pongs: Array[Vector2i] = []                             # (PONG tick, session steps since the end)
	var since: PackedInt32Array = [-1]
	var _c: int = s.endpoints[0].packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
		if b[0] == Protocol.PONG and since[0] >= 0:
			pongs.append(Vector2i(b.decode_u32(5), since[0])))
	s.step(100)
	var end: int = w.tick()
	s.rig.session.phase = Protocol.SessionPhase.ENDED           # the world stops
	for i: int in DELAY + 60:
		since[0] = i + 1
		s.step()
	assert_int(pongs.size()).is_greater(3)
	for pong: Vector2i in pongs:
		assert_int(pong.x).is_between(mini(end - DELAY + pong.y - 2, end), mini(end - DELAY + pong.y + 2, end))
	assert_int(pongs[pongs.size() - 1].x).is_equal(end)


func test_the_delay_buffer_holds_every_server_message_but_the_four_immediate_ones() -> void:
	var inner: DelayedProbe = DelayedProbe.new()
	var d: DelayedTransport = DelayedTransport.new(inner, DELAY)
	var held: int = 0
	for id: int in 256:
		if not Protocol.is_known(id) or Protocol.is_client_to_server(id):
			continue
		var before: int = inner.sent.size()
		d.send(1, Protocol.CH_CONTROL, PackedByteArray([id, 0]), true)
		var now: bool = DelayedTransport.IMMEDIATE.has(id)
		assert_int(inner.sent.size()).is_equal(before + int(now))
		held += int(not now)
	assert_int(d.held()).is_equal(held)
	assert_array(Array(DelayedTransport.IMMEDIATE)).contains_exactly(
			[Protocol.WELCOME, Protocol.REFUSE, Protocol.ADMIN_NOTICE, Protocol.PONG])
	var sent: int = inner.sent.size()
	for _i: int in DELAY - 1:
		d.advance()
	assert_int(inner.sent.size()).is_equal(sent)
	d.advance()
	assert_int(inner.sent.size()).is_equal(sent + held)
	assert_int(d.buffered_bytes).is_equal(0)


func test_the_delay_buffer_keeps_order_paces_snapshots_and_never_passes_240_kb() -> void:
	var inner: DelayedProbe = DelayedProbe.new()
	var d: DelayedTransport = DelayedTransport.new(inner, DELAY)
	var snap: PackedByteArray = PackedByteArray([Protocol.SNAPSHOT])
	var _r: int = snap.resize(1200)
	var built: int = 0
	for _i: int in 2000:
		d.advance()
		if d.snapshot_due():
			d.send(1, Protocol.CH_SNAPSHOT, snap, false)
			built += 1
	assert_int(built).is_between(990, 1010)                       # 600 B a tick: every other 1,200 B snapshot
	assert_int(d.peak_bytes).is_less_equal(DelayedTransport.STREAM_BYTES_PER_TICK * (DELAY + 4))
	assert_array(Array(inner.sent[0])).contains_exactly([Protocol.SNAPSHOT, Protocol.CH_EVENTS, 1])
	assert_bool(d.overflowed).is_false()
	var big: PackedByteArray = PackedByteArray([Protocol.EVENTS])
	_r = big.resize(1200)
	for _i: int in 300:
		d.send(1, Protocol.CH_EVENTS, big, true)
	assert_bool(d.overflowed).is_true()
	assert_int(d.peak_bytes).is_less_equal(DelayedTransport.MAX_BYTES)


func test_an_overflowed_buffer_closes_the_spectator_link() -> void:
	var s: SpectatorRig = _match()
	var _c: ClientSession = s.add()
	s.step(4)
	var p: ServerPeer = s.peer()
	var big: PackedByteArray = PackedByteArray([Protocol.EVENTS])
	var _r: int = big.resize(60000)
	for _i: int in 5:
		p.send(Protocol.CH_EVENTS, big)
	s.step(3)
	assert_int(s.rig.session.peers().size()).is_equal(0)


func test_match_end_reaches_a_spectator_after_the_delay() -> void:
	var s: SpectatorRig = _match()
	var _c: ClientSession = s.add()
	s.step(DELAY + 20)
	var w: SimWorld = s.rig.world
	var msg: PackedByteArray = SessionCodec.encode_match_state(Protocol.SessionPhase.ENDED, w.tick(), 0, 0)
	s.peer().send(Protocol.CH_CONTROL, msg)                     # MatchLifecycle._finish sends through the same peer
	var at: int = w.tick()
	s.step(DELAY - 2)
	assert_int(s.clients[0].phase).is_not_equal(Protocol.SessionPhase.ENDED)
	s.step(3)
	assert_int(s.clients[0].phase).is_equal(Protocol.SessionPhase.ENDED)
	assert_int(w.tick() - at).is_less_equal(DELAY + 1)


func test_an_all_seeing_audience_gets_every_teams_events_but_keeps_the_roster_rules() -> void:
	var team_event: SimEvent = SimEvent.new()
	team_event.kind = SimEvent.Kind.LOW_POWER
	team_event.team = 1
	var unknown: SimEvent = SimEvent.new()
	unknown.kind = SimEvent.Kind.DEATH
	unknown.a = EntityId.make(9, 1)
	var aud: EventAudience = EventAudience.new()
	aud.team = 255
	var list: Array[EventAudience] = [aud]
	var events: Array[SimEvent] = [team_event, unknown]
	var router: EventRouter = EventRouter.new()
	router.route(5, events, list)
	assert_int(aud.outbox.size()).is_equal(0)
	aud.all_seeing = true
	router.route(5, events, list)
	assert_int(router.events_sent).is_equal(1)


func test_the_canonical_scene_fits_the_delay_buffer() -> void:
	var canon: ServerCanon = ServerCanon.new()
	assert_bool(canon.build(1)).is_true()
	var s: SpectatorRig = SpectatorRig.new(canon.rig)
	var cs: ClientSession = s.add()
	s.step(4)
	s.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, ServerCanon.hint(0), true)
	var peak: int = 0
	var at_end: int = 0
	for _i: int in 720:
		canon.world.top_up()
		s.step()
		assert_object(s.peer()).is_not_null()
		if s.peer() == null:
			return
		peak = maxi(peak, s.peer().delayed.buffered_bytes)
		at_end = s.peer().delayed.buffered_bytes
	var p: ServerPeer = s.peer()
	print("NET-26 canonical: peak %d B, end %d B, snapshot ticks %d of 720, roster %d" % [p.delayed.peak_bytes, at_end,
			p.snapshot_ticks, p.roster.count()])
	assert_int(peak).is_less_equal(DelayedTransport.MAX_BYTES)
	assert_bool(p.delayed.overflowed).is_false()
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(cs.decoder.malformed + cs.keyframes.malformed + cs.malformed).is_equal(0)
