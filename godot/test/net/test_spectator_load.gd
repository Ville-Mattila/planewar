extends GdUnitTestSuite
## NET-26, R0 B.42 A-202, A-203, A-206: the spectator stream under the 04 s4.5 load, what may be thinned, and who is
## delayed or served at all.

const DELAY: int = 300
const LOAD_TICKS: int = 900

var _d: Dictionary = JoinTokenKit.doc()


func _tokens() -> JoinTokenVerifier:
	var v: JoinTokenVerifier = JoinTokenKit.verifier(_d)
	var issued: int = _d["issued_at"]
	v.unix_time = func() -> int: return issued + 10
	return v


func _token(flags: int, user: PackedByteArray = PackedByteArray()) -> PackedByteArray:
	var t: JoinToken = JoinTokenKit.token_of(JoinTokenKit.row(_d, "spectator")["claims"])
	t.flags = flags
	if not user.is_empty():
		t.user_id = user
	return t.encode(JoinTokenKit.key(_d, "current"))


func test_the_canonical_scene_with_2000_live_slugs_keeps_the_link_and_even_gaps() -> void:
	var run: SpectatorLoad = SpectatorLoad.new(2000)
	var sink: DamageSink = run.canon.world.world._combat._sink
	var ticks: PackedInt32Array = PackedInt32Array()           # distinct snapshot ticks the client got
	var deaths: PackedInt32Array = PackedInt32Array([0, 0])    # DEATH events up to the end: [server, client]
	var ends: PackedInt32Array = PackedInt32Array([0])         # MATCH_END messages the client got
	var _c: int = run.s.endpoints[0].packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
		ends[0] += int(b[0] == Protocol.MATCH_END))
	var w: SimWorld = run.canon.world.world
	for i: int in LOAD_TICKS + DELAY + 2:
		if i >= DELAY and i < LOAD_TICKS - 60 and i % 30 == 0:   # units die all along the run
			var _k: bool = sink.destroy(EntityId.slot(w.view().structures()[w.view().structures().size() - 1]), 0, w.tick())
		if i < LOAD_TICKS:
			run.step()
		else:
			run.s.step()                                          # the world has stopped; the buffer drains
		assert_object(run.s.peer()).is_not_null()
		if run.s.peer() == null:
			return
		if i < LOAD_TICKS:
			for e: SimEvent in run.s.rig.session.last_events:
				deaths[0] += int(e.kind == SimEvent.Kind.DEATH)
		for e: WireEvent in run.cs.events:
			deaths[1] += int(e.kind == SimEvent.Kind.DEATH)
		if i == LOAD_TICKS - 1:                                   # as MatchLifecycle._finish sends it
			run.s.rig.session.phase = Protocol.SessionPhase.ENDED
			var result: MatchResult = w.match_result()
			run.s.peer().send(Protocol.CH_CONTROL, MatchEndMsg.encode(result, Protocol.MatchEndReason.HARD_END_VALUE, 8,
					MatchEndMsg.result_hash("3f2b8c1e-9a4d-4e6f-8b21-5c7d9e0a1b2c", result)))
		var newest: int = run.cs.decoder.store.newest_tick
		if newest > 0 and (ticks.is_empty() or newest != ticks[ticks.size() - 1]):
			ticks.append(newest)
	var p: ServerPeer = run.s.peer()
	var gap: int = 0
	var least: int = 1 << 30
	for i: int in range(1, ticks.size()):
		gap = maxi(gap, ticks[i] - ticks[i - 1])
		least = mini(least, ticks[i] - ticks[i - 1])
	print("NET-26 load 2000: peak %d B, gaps %d..%d, stale keyframes %d, deaths %d/%d" %
			[p.delayed.peak_bytes, least, gap, p.keyframes.sent_stale, deaths[1], deaths[0]])
	assert_int(run.cs.state).is_equal(ClientSession.State.ENDED)   # by MATCH_END
	assert_int(ticks.size()).is_greater(500)
	assert_int(gap).is_less_equal(DelayedTransport.MAX_SKIP_TICKS)
	assert_int(gap - least).is_less_equal(1)
	assert_int(p.keyframes.sent_stale).is_equal(0)
	assert_int(p.delayed.peak_bytes).is_less_equal(p.delayed.cap_bytes)
	assert_int(deaths[0]).is_greater(5)
	assert_int(deaths[1]).is_equal(deaths[0])
	assert_int(ends[0]).is_equal(1)


func test_a_link_over_its_cap_stays_up_and_keeps_its_snapshots_even() -> void:
	var run: SpectatorLoad = SpectatorLoad.new(300)
	run.s.peer().delayed.cap_bytes = 45000                      # far below what 300 ticks of this scene hold
	var skipped: int = 0
	var paused: int = 0
	for i: int in DELAY + 300:
		run.step()
		assert_object(run.s.peer()).is_not_null()
		if run.s.peer() == null:
			return
		skipped += int(run.s.peer().delayed.stride > 1)
		paused += int(run.s.peer().delayed.paused)
	var p: ServerPeer = run.s.peer()
	print("NET-26 forced cap 45 kB: peak %d B, strided %d ticks, paused %d, stale %d, keyframes %d" %
			[p.delayed.peak_bytes, skipped, paused, p.keyframes.sent_stale, p.keyframes_sent])
	assert_int(skipped).is_greater(0)
	assert_int(paused).is_greater(0)
	assert_int(p.keyframes.sent_stale).is_equal(0)             # the stale rule is held in the pause
	assert_int(p.keyframes_sent).is_greater(1)                 # it resumes with a KEYFRAME(ALL)
	assert_int(run.cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(run.cs.decoder.malformed + run.cs.keyframes.malformed + run.cs.malformed).is_equal(0)
	assert_int(run.cs.held).is_equal(0)


func test_shots_come_only_from_tier_a_and_b_shooters_and_once_on_a_delayed_link() -> void:
	var run: SpectatorLoad = SpectatorLoad.new(300)
	var batches: Array[PackedByteArray] = []
	var _c: int = run.s.endpoints[0].packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
		if b[0] == Protocol.PROJECTILE_BATCH:
			batches.append(b))
	for _i: int in DELAY + 100:
		run.step()
	var p: ServerPeer = run.s.peer()
	assert_object(p.audience.near).is_same(p.interest)
	assert_bool(p.audience.resend_shots).is_false()
	assert_int(batches.size()).is_greater(0)
	for i: int in range(1, batches.size()):
		assert_bool(batches[i] == batches[i - 1]).is_false()
	var aud: EventAudience = EventAudience.new(p.roster)
	aud.near = InterestClient.new(0, -1)                        # tiers nothing
	var shots: ShotBuffer = ShotBuffer.new()
	shots.add_q(run.canon.world.ships[0], 0, 0, 0, 0, 0)
	ShotRouter.new().route(1, shots, aud)
	assert_int(aud.shot_out.size()).is_equal(0)


func test_a_spectator_with_no_hint_that_follows_nothing_gets_no_shots() -> void:
	var canon: ServerCanon = ServerCanon.new()
	assert_bool(canon.build(1)).is_true()
	var s: SpectatorRig = SpectatorRig.new(canon.rig)
	var _c: ClientSession = s.add()
	for _i: int in DELAY + 60:
		canon.world.top_up()
		s.step()
	assert_int(int(s.ids().get(Protocol.PROJECTILE_BATCH, 0))).is_equal(0)
	assert_int(int(s.ids().get(Protocol.SNAPSHOT, 0))).is_greater(0)


# A delay buffer whose skipped snapshot ticks the test chooses.
class Skipper extends DelayedTransport:
	var skip: bool = false

	func snapshot_due() -> bool:
		return not skip


func test_a_tier_that_falls_on_a_skipped_tick_goes_out_on_the_next_one() -> void:
	for period: int in [InterestClient.B_PERIOD, InterestClient.C_PERIOD]:
		var run: SpectatorLoad = SpectatorLoad.new(100)
		var p: ServerPeer = run.s.peer()
		var skipper: Skipper = Skipper.new(p.delayed.inner, DELAY, p.delayed.cap_bytes)
		p.delayed = skipper
		p.link.transport = skipper
		var w: SimWorld = run.canon.world.world
		for _i: int in 30:
			run.step()
		var from: int = w.tick()
		for _i: int in 90:                                      # every tick of this tier is skipped
			skipper.skip = posmod(w.tick() + 1 + p.interest.key, period) == 0
			run.step()
		var tier: int = InterestClient.Tier.B if period == InterestClient.B_PERIOD else InterestClient.Tier.C
		var frame: BaselineFrame = p.store.frame_at(p.store.acked_tick)
		var members: int = 0
		var fresh: int = 0
		for id: int in w.view().ships():
			var slot: int = EntityId.slot(id)
			if p.interest.tier_of(slot) != tier:
				continue
			members += 1
			fresh += int(frame.etick[slot] > from + 45)
		print("NET-26 skipped period %d: %d of %d ships updated" % [period, fresh, members])
		assert_int(members).is_greater(10)
		assert_int(fresh).is_greater(members >> 1)


func test_an_enet_like_link_that_stops_acknowledging_is_closed() -> void:
	var run: SpectatorLoad = SpectatorLoad.new(300)
	for _i: int in DELAY + 60:
		run.step()
	var p: ServerPeer = run.s.peer()
	assert_int(p.delayed.unacked_bytes()).is_less(p.delayed.cap_bytes >> 2)    # its SNAPSHOT_ACKs are counted
	assert_object(p.wire()).is_same(p.delayed.inner)                           # what the governor observes
	p.delayed.cap_bytes = 60000
	var model: FaultModel = FaultModel.new()
	model.bandwidth_kbps = 8.0                                                 # about 30 B a tick
	run.s.rig.server.set_fault_model(model, true, false)
	for _i: int in 300:
		run.step()
		if run.s.peer() == null:
			return
	fail("the link that cannot keep up stayed open")


func test_a_pvp_match_delays_every_spectator_and_custom_does_not() -> void:
	for mode: StringName in [&"pvp_1v1", &"custom"]:
		var run: LobbyRig = LobbyRig.new(LobbyRig.config_of(PackedInt32Array([0, 2]), mode))
		assert_bool(run.rig.session.spectators.force_delay).is_equal(mode == &"pvp_1v1")
		run.rig.session.tokens = _tokens()
		var spectators: SpectatorRig = SpectatorRig.new(run.rig)
		var _s: ClientSession = spectators.add(_token(JoinToken.Flag.CHAT_ALLOWED), run.content.content_hash)   # no `delayed` flag
		for _i: int in 6:
			run.step()
			spectators.clients[0].tick()
		assert_bool(spectators.peer().delayed != null).is_equal(mode == &"pvp_1v1")


func test_a_second_account_is_served_delayed_and_a_config_player_is_refused() -> void:
	var rig: ServerRig = ServerRig.new(WorldTestKit.world(), WorldTestKit.content())
	rig.session.tokens = _tokens()
	var player: JoinToken = JoinTokenKit.token_of(JoinTokenKit.row(_d, "player")["claims"])
	rig.session.tokens.reserve(player.user_id)
	assert_int(rig.session.tokens.check(_token(JoinToken.Flag.DELAYED, player.user_id), rig.session.tokens.now_s())) \
			.is_equal(JoinTokenVerifier.Outcome.SEATED_USER)
	var other: PackedByteArray = player.user_id.duplicate()
	other[0] ^= 0x55
	var spectators: SpectatorRig = SpectatorRig.new(rig)
	var cs: ClientSession = spectators.add(_token(JoinToken.Flag.DELAYED, other))
	spectators.step(6)
	assert_int(cs.refuse_reason).is_equal(-1)
	assert_object(spectators.peer().delayed).is_not_null()
