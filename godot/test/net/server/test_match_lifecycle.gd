extends GdUnitTestSuite
## NET-22 (04 s8): the scripted lifecycle over ServerSession + LocalTransport with real ClientSessions: ALLOCATED ->
## LOBBY -> LOADING (bot slot filling, A-181 profile id) -> COUNTDOWN -> PLAYING -> ENDED -> REPORTED, the per-mode hard
## end from MatchConfig, the nobody-joins abort, the all-humans-gone abandon and MATCH_END on the wire.


class SpyDriver extends AiDriver:
	var forwarded: PackedStringArray = PackedStringArray()

	func add_bot(slot: int, profile_id: StringName) -> void:
		var _a: bool = forwarded.push_back("%d:%s" % [slot, profile_id])
		super.add_bot(slot, profile_id)


class Run:
	var content: ContentSet = WorldTestKit.content()
	var config: MatchConfig
	var ai: SpyDriver = SpyDriver.new()
	var rig: ServerRig
	var life: MatchLifecycle
	var phases: PackedInt32Array = PackedInt32Array()
	var nonces: int = 0
	var match_ends: Array[PackedByteArray] = []   ## every MATCH_END any client received

	func _init(cfg: MatchConfig) -> void:
		config = cfg
		rig = ServerRig.new(config.new_world(content, 7), content, ai)
		life = MatchLifecycle.new(rig.session, content)

	func join(slot: int) -> ClientSession:
		var cs: ClientSession = rig.add_client(slot, config.team_of(slot), false, content.content_hash,
				token(slot, config.match_id))
		var _c: int = rig.endpoints[-1].packet.connect(_on_packet)
		return cs

	func _on_packet(_conn: int, _channel: int, bytes: PackedByteArray) -> void:
		if not bytes.is_empty() and bytes[0] == Protocol.MATCH_END:
			match_ends.append(bytes)

	# A signed JoinToken (TEST KEYS ONLY) for `slot` of match `match_id`, fresh nonce each time.
	func token(slot: int, match_id: String) -> PackedByteArray:
		var t: JoinToken = JoinToken.new()
		t.role = Protocol.Role.PLAYER
		t.slot = slot
		t.team = config.team_of(slot)
		t.content_hash16 = content.content_hash.slice(0, JoinToken.HASH16_BYTES)
		t.issued_at = rig.session.tokens.now_s()
		t.expires_at = t.issued_at + JoinToken.LIFETIME_S
		t.match_id = JoinToken.uuid_bytes(match_id)
		t.user_id = JoinToken.uuid_bytes(match_id)
		t.user_id[0] = slot
		nonces += 1
		var _r: int = t.nonce.resize(JoinToken.FIELD_BYTES)
		t.nonce.fill(nonces)
		return t.encode(JoinTokenKit.key(JoinTokenKit.doc(), "current"))

	func step(n: int = 1) -> void:
		for _i: int in n:
			rig.clock.advance_tick()
			life.tick()
			rig.steps += 1
			for k: int in rig.clients.size():
				var cs: ClientSession = rig.clients[k]
				cs.tick()
				if cs.state == ClientSession.State.LOADING and rig.steps >= rig.load_at[k]:
					cs.mark_loaded(cs.welcome.map_hash)
			if phases.is_empty() or phases[-1] != life.phase:
				var _a: bool = phases.push_back(life.phase)

	func until(phase: int, max_steps: int = 600) -> bool:
		for _i: int in max_steps:
			if life.phase == phase:
				return true
			step()
		return life.phase == phase


func before_test() -> void:
	var keys: Dictionary = JoinTokenKit.doc()["keys"]
	OS.set_environment(JoinKeys.ENV_CURRENT, str(keys["current"]))


func after_test() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)


static func _user(n: int) -> String:
	return "%08x-0000-4000-8000-000000000000" % (n + 1)


static func _config(humans: PackedInt32Array, hard_end_s: float = 3.0) -> MatchConfig:
	var c: MatchConfig = MatchConfig.for_mode(&"pvp_1v1", "tiny_test", 2, WorldTestKit.content())
	c.match_id = str(JoinTokenKit.doc()["match_id"])
	c.bot_tier = &"hard"
	c.join_window_s = 2.0
	c.load_timeout_s = 3.0
	c.countdown_s = 1.0
	c.doctrine_pick_s = 0.0             # the pick window is test_lobby.gd's
	c.reconnect_grace_s = 2.0
	c.hard_end_s = hard_end_s
	for slot: int in humans:
		c.add_player(slot, c.team_of(slot), MatchConfig.DOCTRINE_PICK_IN_LOBBY, "p%d" % slot, _user(slot))
	return c


func test_scripted_lifecycle_fills_bots_runs_to_the_hard_end_and_sends_match_end() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0])))
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.POOLED)
	assert_bool(run.life.allocate(run.config)).is_true()
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.ALLOCATED)
	var cs: ClientSession = run.join(0)
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	assert_array(Array(run.ai.forwarded)).contains_exactly(["2:hard"])
	assert_array(Array(run.rig.session.bot_slot)).contains_exactly([2])
	assert_int(run.rig.session.world().view().player_state(2).team).is_equal(1)
	assert_bool(run.until(Protocol.SessionPhase.COUNTDOWN)).is_true()
	assert_int(run.rig.session.world().tick()).is_equal(0)          # no sim before PLAYING
	var countdown_from: int = run.rig.steps
	# tiny_test has a start slot for player 0 only: give the bot (team 1) a kit, then damage team 0, so team 1 wins
	assert_bool(run.rig.session.world().spawn_start_kit(2, Vector3(0.0, 0.0, 1.0), Vector3.ZERO)).is_true()
	var store: EntityStore = run.rig.session.world().store()
	for slot: int in store.structures:
		if store.team[slot] == 0:
			store.hp[slot] *= 0.5
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	assert_int(run.rig.steps - countdown_from).is_between(29, 31)
	assert_int(cs.phase).is_equal(Protocol.SessionPhase.COUNTDOWN)
	run.step(20)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_str(cs.welcome.player_name[0]).is_equal("p0")
	assert_bool(run.until(Protocol.SessionPhase.ENDED)).is_true()
	assert_array(Array(run.phases)).contains_exactly([Protocol.SessionPhase.LOBBY,
			Protocol.SessionPhase.LOADING, Protocol.SessionPhase.COUNTDOWN, Protocol.SessionPhase.PLAYING,
			Protocol.SessionPhase.ENDED])
	assert_int(run.life.end_reason).is_equal(Protocol.MatchEndReason.HARD_END_VALUE)
	assert_int(run.life.result.tick).is_equal(90)                   # hard_end_s 3.0 from MatchConfig at 30 Hz
	assert_int(run.life.result.players.size()).is_equal(2)
	run.step(3)
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)
	assert_int(cs.end_reason).is_equal(Protocol.MatchEndReason.HARD_END_VALUE)
	run.step(30)
	assert_int(run.match_ends.size()).is_equal(1)                   # once, to the one client
	assert_array(Array(run.match_ends[0])).is_equal(Array(run.life.match_end))
	assert_int(run.life.result.winner_team).is_equal(1)
	assert_int(run.match_ends[0][1]).is_equal(1)
	run.life.mark_reported()
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.REPORTED)
	assert_int(run.rig.session.phase).is_equal(Protocol.SessionPhase.REPORTED)


func test_the_hard_end_and_exposure_of_every_mode_come_from_the_config_into_the_sim_rules() -> void:
	var content: ContentSet = WorldTestKit.content()
	var expected: Dictionary = {&"pvp_1v1": [1200.0, 1800.0], &"pvp_2v2": [1500.0, 2100.0], &"pvp_team": [1800.0, 2400.0]}
	for mode: StringName in expected:
		var c: MatchConfig = MatchConfig.for_mode(mode, "tiny_test", 4, content)
		var want: Array = expected[mode]
		assert_float(c.core_exposure_s).is_equal(float(str(want[0])))
		assert_float(c.hard_end_s).is_equal(float(str(want[1])))
		c.hard_end_s += 60.0                                        # a custom host's edit travels with the match
		assert_float(c.match_rules(content).hard_end_s).is_equal(float(str(want[1])) + 60.0)


func test_nobody_joining_within_the_join_window_aborts() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var _ok: bool = run.life.allocate(run.config)
	assert_bool(run.until(Protocol.SessionPhase.ABORTED, 200)).is_true()
	assert_int(run.rig.steps).is_between(60, 63)                     # join_window_s 2.0
	assert_int(run.life.end_reason).is_equal(Protocol.MatchEndReason.ABANDONED)
	assert_int(run.life.match_end[1]).is_equal(MatchEndMsg.NO_WINNER)
	assert_int(run.rig.session.world().tick()).is_equal(0)
	var late: ClientSession = run.join(0)
	run.step(3)
	assert_int(late.refuse_reason).is_equal(Protocol.RefuseReason.MATCH_ENDED)


func test_a_missing_human_is_replaced_by_a_bot_and_a_stalled_loader_does_not_block_the_start() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var _ok: bool = run.life.allocate(run.config)
	var _cs: ClientSession = run.join(0)
	run.rig.load_at[0] = 100000                                      # never sends LOADED
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	assert_array(Array(run.ai.forwarded)).contains_exactly(["2:hard"])
	assert_array(Array(run.rig.session.seat_slot)).contains_exactly([0])


func test_all_humans_gone_abandons_after_the_grace_window_and_a_return_resets_it() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0]), 600.0))
	var _ok: bool = run.life.allocate(run.config)
	var _a: ClientSession = run.join(0)
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	run.step(10)
	run.rig.endpoints[0].close(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	run.step(45)                                                     # 1.5 s of the 2 s window
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.PLAYING)
	var _b: ClientSession = run.join(0)
	run.step(45)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.PLAYING)
	run.rig.endpoints[1].close(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(run.until(Protocol.SessionPhase.ABORTED, 70)).is_true()
	assert_int(run.life.end_reason).is_equal(Protocol.MatchEndReason.ABANDONED)
	assert_int(run.life.result.winner_team).is_equal(-1)
	assert_int(run.life.result.tick).is_equal(run.rig.session.world().tick())


func test_a_human_who_leaves_in_the_lobby_still_lets_the_match_be_abandoned() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2]), 600.0))
	var _ok: bool = run.life.allocate(run.config)
	var _a: ClientSession = run.join(0)
	run.step(5)
	run.rig.endpoints[0].close(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(run.until(Protocol.SessionPhase.ABORTED, 250)).is_true()
	assert_array(Array(run.ai.forwarded)).contains_exactly(["2:hard"])          # 0 was seated: it keeps the seat (A-201)
	assert_int(run.rig.session.world().view().player_state(0).kind).is_equal(PlayerTable.KIND_HUMAN)
	assert_bool(run.rig.session.world().view().player_state(0).connected).is_false()
	assert_int(run.life.end_reason).is_equal(Protocol.MatchEndReason.ABANDONED)


func test_allocate_builds_the_join_token_verifier_from_the_env_keys_and_the_match_id() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var _ok: bool = run.life.allocate(run.config)
	assert_str(ServerMain.refusal(run.rig.session)).is_empty()
	assert_array(Array(run.rig.session.tokens.match_id)).is_equal(Array(JoinToken.uuid_bytes(run.config.match_id)))
	assert_array(Array(run.rig.session.tokens.content_hash)).is_equal(Array(run.content.content_hash))
	var good: ClientSession = run.join(2)                            # the token's slot, not the first free seat
	var foreign: ClientSession = run.rig.add_client(0, 0, false, run.content.content_hash,
			run.token(0, "00000000-0000-0000-0000-000000000001"))
	run.step(5)
	assert_int(good.welcome.slot).is_equal(2)
	assert_int(foreign.refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	var keyless: Run = Run.new(_config(PackedInt32Array([0])))
	var _a: bool = keyless.life.allocate(keyless.config)
	assert_str(ServerMain.refusal(keyless.rig.session)).contains(JoinKeys.ENV_CURRENT)   # ServerMain exits 3 (S10)
	var bad_id: MatchConfig = _config(PackedInt32Array([0]))
	bad_id.match_id = "not-a-uuid"
	var refused: Run = Run.new(bad_id)
	assert_bool(refused.life.allocate(bad_id)).is_false()


func test_allocate_sets_every_validator_and_session_field_from_the_config() -> void:
	for policy: StringName in [&"off", &"economy"]:
		var c: MatchConfig = _config(PackedInt32Array([0]))
		c.adjutant_policy = policy
		var run: Run = Run.new(c)
		assert_bool(run.life.allocate(c)).is_true()
		assert_str(String(run.rig.session.validator().adjutant_policy)).is_equal(String(policy))
		assert_bool(run.rig.session.validator().ranked).is_false()
		assert_bool(run.rig.session.validator().debug_commands).is_false()
	var ranked: MatchConfig = _config(PackedInt32Array([0]))
	ranked.ranked = true
	var r1: Run = Run.new(ranked)
	var _a: bool = r1.life.allocate(ranked)
	assert_bool(r1.rig.session.validator().ranked).is_true()
	var debug: MatchConfig = _config(PackedInt32Array([0]))
	debug.debug_commands = true
	assert_bool(Run.new(_config(PackedInt32Array([0]))).life.allocate(debug)).is_false()   # it has a match_id
	debug.match_id = ""
	var r2: Run = Run.new(debug)
	var _b: bool = r2.life.allocate(debug)
	assert_bool(r2.rig.session.validator().debug_commands).is_true()
	assert_array(Array(r2.rig.session.content_hash)).is_equal(Array(r2.content.content_hash))
	assert_str(r2.rig.session.map_id).is_equal("tiny_test")
	assert_int(r2.rig.session.map_hash.size()).is_equal(Protocol.HASH_BYTES)
	assert_int(r2.rig.session.limits.load_timeout_ms).is_equal(3000)
	assert_bool(r2.life.allocate(debug)).is_false()                  # only a POOLED process is allocatable


func test_a_long_multibyte_name_is_cut_between_characters_and_does_not_break_welcome() -> void:
	var c: MatchConfig = MatchConfig.for_mode(&"pvp_2v2", "tiny_test", 4, WorldTestKit.content())
	c.match_id = str(JoinTokenKit.doc()["match_id"])
	c.join_window_s = 2.0
	# 24 characters or fewer each, but byte 24 falls inside a 2-, 3- and 4-byte character
	var names: PackedStringArray = ["a" + "ä".repeat(23), "a" + "日".repeat(10), "a" + "😀".repeat(8)]
	var cut: PackedStringArray = ["a" + "ä".repeat(11), "a" + "日".repeat(7), "a" + "😀".repeat(5)]
	for i: int in names.size():
		c.add_player(c.slots[i], c.team_of(c.slots[i]), MatchConfig.DOCTRINE_PICK_IN_LOBBY, names[i], _user(i))
	var run: Run = Run.new(c)
	assert_bool(run.life.allocate(c)).is_true()
	var cs: ClientSession = run.join(c.slots[0])
	run.step(5)
	assert_int(cs.state).is_equal(ClientSession.State.LOADING)
	assert_int(cs.malformed).is_equal(0)
	for i: int in names.size():
		var at: int = cs.welcome.player_slot.find(c.slots[i])
		assert_str(cs.welcome.player_name[at]).is_equal(cut[i])


func test_every_shipped_map_has_a_start_kit_for_each_of_eight_slots() -> void:
	var core_def: int = WorldTestKit.def_id(&"core")
	for map: String in ["cradle", "anvil", "rimewater"]:
		var c: MatchConfig = MatchConfig.for_mode(&"pvp_team", map, 8, WorldTestKit.content())
		var run: Run = Run.new(c)
		assert_bool(run.life.allocate(c)).is_true()
		assert_bool(run.until(Protocol.SessionPhase.LOADING, 5)).is_true()   # no humans: the lobby closes at once
		run.step(1)
		var view: SimView = run.rig.session.world().view()
		var cores: PackedInt32Array = PackedInt32Array()
		for id: int in view.structures():
			if view.def_id(id) == core_def:
				var _a: bool = cores.push_back(view.owner(id))
		cores.sort()
		assert_array(Array(cores)).override_failure_message(map).contains_exactly([0, 1, 2, 3, 4, 5, 6, 7])


func test_server_main_ticks_the_match_lifecycle_not_the_bare_session() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	assert_bool(run.life.allocate(run.config)).is_true()
	var main: ServerMain = auto_free(ServerMain.new())
	main.start_match(run.life, [])
	assert_object(main.lifecycle).is_same(run.life)
	assert_object(main.session).is_same(run.rig.session)
	main._physics_process(0.0)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)   # ALLOCATED -> LOBBY is the lifecycle's step


func test_server_main_refuses_a_match_without_usable_join_keys() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	var run: Run = Run.new(_config(PackedInt32Array([0])))
	var _a: bool = run.life.allocate(run.config)
	Log.set_sink(func(_level: int, _tag: StringName, _message: String) -> void: pass)
	var main: ServerMain = auto_free(ServerMain.new())
	main.start_match(run.life, [])
	Log.set_sink(Callable())
	assert_object(main.lifecycle).is_null()
	assert_object(main.session).is_null()
	assert_bool(main.is_physics_processing()).is_false()


func test_the_reconnect_grace_is_the_match_configs() -> void:
	var c: MatchConfig = _config(PackedInt32Array([0]))
	c.reconnect_grace_s = 7.0
	var run: Run = Run.new(c)
	assert_int(run.rig.session.reconnect.grace_ticks).is_not_equal(210)
	assert_bool(run.life.allocate(c)).is_true()
	assert_int(run.rig.session.reconnect.grace_ticks).is_equal(7 * run.content.rules.tick_hz)


func test_the_adjutant_caretaker_waits_the_match_configs_grace() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var session: ServerSession = ServerSession.new(w, Ai29Kit.content(), hook.driver)
	var life: MatchLifecycle = MatchLifecycle.new(session, Ai29Kit.content())
	var c: MatchConfig = _config(PackedInt32Array([0]))
	c.reconnect_grace_s = 7.0
	var want: int = 7 * Ai29Kit.HZ
	assert_int(hook.driver.adjutant().prm.grace_ticks).is_not_equal(want)     # match_rules' differs
	assert_bool(life.allocate(c)).is_true()
	assert_int(hook.driver.adjutant().prm.grace_ticks).is_equal(want)
	assert_int(session.reconnect.grace_ticks).is_equal(want)
