extends GdUnitTestSuite
## NET-46 `lobby_test` (04 s2.3, s8; R0 C2-16, O-6): DOCTRINE_PICK / LOBBY_STATE over a real ServerSession and
## MatchLifecycle with ClientSessions on LocalTransport: blind lock flags until the reveal (checked on the bytes sent),
## early close, random fallback, the reveal in WELCOME, the "Auto economy" tag, map loading inside the window and
## LOADED as the app's explicit call.


class Run:
	var content: ContentSet = WorldTestKit.content()
	var config: MatchConfig
	var rig: ServerRig
	var life: MatchLifecycle
	var sent: Array[Array] = []          ## per client: [channel, bytes] in arrival order

	func _init(cfg: MatchConfig) -> void:
		config = cfg
		rig = ServerRig.new(config.new_world(content, 7), content)
		life = MatchLifecycle.new(rig.session, content)
		var _ok: bool = life.allocate(config)
		life.lobby.rng.seed = 5

	func join(slot: int) -> ClientSession:
		var cs: ClientSession = rig.add_client(slot, config.team_of(slot), false, content.content_hash)
		var log: Array = []
		sent.append(log)
		var _c: int = rig.endpoints[-1].packet.connect(func(_conn: int, ch: int, b: PackedByteArray) -> void: log.append([ch, b]))
		return cs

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

	func until(phase: int, max_steps: int = 900) -> bool:
		for _i: int in max_steps:
			if life.phase == phase:
				return true
			step()
		return life.phase == phase

	func doctrine_of(slot: int) -> StringName:
		return rig.session.world().view().player_state(slot).doctrine

	func packets(k: int, id: int) -> Array[PackedByteArray]:
		var out: Array[PackedByteArray] = []
		for entry: Array in sent[k]:
			var b: PackedByteArray = entry[1]
			if b[0] == id:
				out.append(b)
		return out


# No match_id: the config is a listen host's, so no JoinToken is needed.
static func _config(humans: PackedInt32Array, mode: StringName = &"pvp_1v1", slots: int = 2) -> MatchConfig:
	var c: MatchConfig = MatchConfig.for_mode(mode, "tiny_test", slots, WorldTestKit.content())
	c.join_window_s = 4.0
	c.countdown_s = 1.0
	for slot: int in humans:
		_seat(c, slot)
	return c


static func _user(slot: int) -> String:
	return "%08x-0000-4000-8000-000000000000" % (slot + 1)


# A human seat with a unique user_id: NET-28 (#337) adds `player_user_id` and requires one, in either merge order.
static func _seat(c: MatchConfig, slot: int, doctrine: int = MatchConfig.DOCTRINE_PICK_IN_LOBBY) -> void:
	c.add_player(slot, c.team_of(slot), doctrine, "p%d" % slot)
	if &"player_user_id" in c:
		var ids: PackedStringArray = c.get(&"player_user_id")
		ids[ids.size() - 1] = _user(slot)
		c.set(&"player_user_id", ids)


static func _state(b: PackedByteArray) -> LobbyState:
	var s: LobbyState = LobbyState.new()
	assert(LobbyState.decode(b, s))
	return s


static func _index_of(content: ContentSet, id: StringName) -> int:
	for i: int in content.doctrines.size():
		if content.doctrines[i].id == id:
			return i
	return -1


func test_the_pick_time_is_the_def_and_only_modes_with_a_pick_have_a_window() -> void:
	var content: ContentSet = WorldTestKit.content()
	assert_float(content.match_rules.doctrine_pick_s).is_equal(20.0)
	for mode: StringName in [&"pvp_1v1", &"pvp_2v2", &"pvp_team", &"coop", &"custom"]:
		var c: MatchConfig = MatchConfig.for_mode(mode, "tiny_test", 4, content)
		assert_float(c.doctrine_pick_s).override_failure_message(String(mode)).is_equal(content.match_rules.doctrine_pick_s)
		assert_bool(c.doctrine_blind).is_equal(mode != &"coop")
	assert_float(MatchConfig.for_mode(&"campaign", "tiny_test", 2, content).doctrine_pick_s).is_equal(0.0)
	var allocation: Dictionary = {"mode": "pvp_1v1", "map_id": "cradle", "team_count": 2, "slots": [0, 2],
			"caps_profile": "standard", "core_exposure_s": 1200, "hard_end_s": 1800, "join_window_s": 60, "load_timeout_s": 60,
			"countdown_s": 5, "reconnect_grace_s": 120, "adjutant_policy": "economy", "bot_tier": "normal",
			"players": [{"slot": 0, "team": 0, "adjutant": "economy", "user_id": _user(0)}]}
	var parsed: MatchConfig = MatchConfig.from_dict(allocation, content)
	assert_float(parsed.doctrine_pick_s).is_equal(content.match_rules.doctrine_pick_s)
	assert_array(Array(parsed.player_adjutant)).contains_exactly(["economy"])
	assert_bool(parsed.doctrine_blind).is_true()
	allocation["mode"] = "coop"
	assert_bool(MatchConfig.from_dict(allocation, content).doctrine_blind).is_false()


func test_a_blind_pick_leaks_nothing_to_the_opponent_until_the_reveal() -> void:
	var streams: Array = []
	for choice: int in [0, 1]:
		var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
		var a: ClientSession = run.join(0)
		var _b: ClientSession = run.join(2)
		run.step(5)
		a.pick_doctrine(choice, false)
		run.step(5)
		a.pick_doctrine(choice, true)
		run.step(30)
		assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
		var seen: Array = []
		for entry: Array in run.sent[1]:
			var bytes: PackedByteArray = entry[1]
			if bytes[0] == Protocol.WELCOME:               # carries a random secret: check its doctrines instead
				var w: WelcomeInfo = WelcomeInfo.new()
				assert_bool(SessionCodec.decode_welcome(bytes, w)).is_true()
				for d: int in w.player_doctrine:
					assert_int(d).is_equal(Protocol.DOCTRINE_HIDDEN)
			else:
				seen.append(entry)
		streams.append(seen)
		var states: Array[PackedByteArray] = run.packets(1, Protocol.LOBBY_STATE)
		assert_int(states.size()).is_greater(1)
		for message: PackedByteArray in states:
			var s: LobbyState = _state(message)
			assert_bool(s.revealed).is_false()
			for d: int in s.doctrine:
				assert_int(d).is_equal(Protocol.DOCTRINE_HIDDEN)
		var last: LobbyState = _state(states[-1])
		assert_int(last.flags[last.index_of(0)] & Protocol.LOBBY_SLOT_LOCKED).is_not_equal(0)
		assert_int(last.flags[last.index_of(2)] & Protocol.LOBBY_SLOT_LOCKED).is_equal(0)
	# byte for byte, the opponent's stream is the same whichever doctrine the other player locked
	assert_bool(streams[0] == streams[1]).is_true()


func test_the_window_closes_early_when_every_connected_human_has_locked_and_reveals() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var a: ClientSession = run.join(0)
	var b: ClientSession = run.join(2)
	run.step(5)
	a.pick_doctrine(1, true)
	run.step(10)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_float(b.lobby.remaining_s(b.now_ms(), 30)).is_between(19.0, 20.0)
	b.pick_doctrine(2, true)
	run.step(3)
	assert_int(run.life.phase).is_greater(Protocol.SessionPhase.LOBBY)
	assert_int(run.rig.steps).is_less(60)
	assert_str(String(run.doctrine_of(0))).is_equal(String(run.content.doctrines[1].id))
	assert_str(String(run.doctrine_of(2))).is_equal(String(run.content.doctrines[2].id))
	for cs: ClientSession in [a, b]:
		assert_bool(cs.lobby.state.revealed).is_true()
		assert_int(cs.lobby.doctrine_of(0)).is_equal(1)
		assert_int(cs.lobby.doctrine_of(2)).is_equal(2)
		assert_str(String(cs.view().player_state(0).doctrine)).is_equal(String(run.content.doctrines[1].id))
	var reveals: int = 0
	for message: PackedByteArray in run.packets(0, Protocol.LOBBY_STATE):
		reveals += 1 if _state(message).revealed else 0
	assert_int(reveals).is_equal(1)


# The reveal of a match whose configured human of slot 2 (preference economy) is absent: a declared bot everywhere.
func _assert_bot_at_reveal(run: Run, a: ClientSession) -> void:
	assert_int(a.lobby.flags_of(2) & Protocol.LOBBY_SLOT_BOT).is_not_equal(0)
	assert_int(a.lobby.flags_of(2) & Protocol.LOBBY_SLOT_AUTO_ECONOMY).is_equal(0)
	assert_int(a.view().player_state(2).kind).is_equal(PlayerTable.KIND_BOT)
	assert_int(run.rig.session.world().view().player_state(2).kind).is_equal(PlayerTable.KIND_BOT)
	assert_int(run.rig.session.validator().auto_economy_slots & (1 << 2)).is_equal(0)


func test_a_human_who_never_joins_is_listed_as_an_untagged_bot_after_the_reveal() -> void:
	var c: MatchConfig = _config(PackedInt32Array([0, 2]))
	c.set_adjutant(2, "economy")
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(0)
	run.step(5)
	assert_int(a.view().player_state(2).kind).is_equal(PlayerTable.KIND_HUMAN)
	a.pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	run.step(2)
	_assert_bot_at_reveal(run, a)


func test_a_human_who_leaves_during_the_window_is_listed_as_an_untagged_bot_after_the_reveal() -> void:
	var c: MatchConfig = _config(PackedInt32Array([0, 2]))
	c.set_adjutant(2, "economy")
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(0)
	var _b: ClientSession = run.join(2)
	run.step(5)
	assert_int(a.lobby.flags_of(2) & Protocol.LOBBY_SLOT_AUTO_ECONOMY).is_not_equal(0)
	run.rig.endpoints[1].send(1, Protocol.CH_CONTROL, PackedByteArray([Protocol.LEAVE, 0]), true)
	run.rig.frozen[1] = 1
	run.step(3)
	a.pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	run.step(2)
	_assert_bot_at_reveal(run, a)


func test_a_pick_locked_in_the_last_tick_of_the_window_counts() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0])))
	var a: ClientSession = run.join(0)
	for _i: int in 900:
		run.step()
		if a.lobby.revision > 0 and a.lobby.state.countdown_ticks != LobbyState.NOT_STARTED:
			break
	run.step(20 * 30 - 3)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	a.pick_doctrine(2, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING, 6)).is_true()
	assert_str(String(run.doctrine_of(0))).is_equal(String(run.content.doctrines[2].id))


func test_a_late_joiner_gets_the_time_that_is_left_and_can_still_lock() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var _a: ClientSession = run.join(0)
	run.step(300)                                             # the 4 s join window expired, the pick runs
	var b: ClientSession = run.join(2)
	run.step(5)
	assert_float(b.lobby.remaining_s(b.now_ms(), 30)).is_between(1.0, 15.0)
	b.pick_doctrine(1, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	assert_str(String(run.doctrine_of(2))).is_equal(String(run.content.doctrines[1].id))


func test_a_client_that_never_picks_gets_a_random_doctrine_at_the_end_of_the_window() -> void:
	var rolled: Dictionary = {}
	for seed_value: int in [1, 2, 3, 4, 5, 6]:
		var run: Run = Run.new(_config(PackedInt32Array([0])))
		run.life.lobby.rng.seed = seed_value
		var a: ClientSession = run.join(0)
		run.step(2)
		a.pick_doctrine(1, false)                        # provisional is not a pick (04 s8: unlocked = random)
		var opened: int = run.rig.steps
		assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
		assert_int(run.rig.steps - opened).is_between(20 * 30 - 4, 20 * 30 + 4)
		run.step(2)
		var index: int = _index_of(run.content, run.doctrine_of(0))
		assert_int(index).is_between(0, run.content.doctrines.size() - 1)
		assert_int(a.lobby.doctrine_of(0)).is_equal(index)
		assert_int(_index_of(run.content, run.doctrine_of(2))).is_between(0, 2)     # the bot gets one too
		assert_int(a.lobby.flags_of(2) & Protocol.LOBBY_SLOT_BOT).is_not_equal(0)
		assert_int(a.view().player_state(2).kind).is_equal(PlayerTable.KIND_BOT)
		assert_int(a.view().player_state(2).team).is_equal(1)
		rolled[index] = true
	assert_int(rolled.size()).is_greater(1)


func test_a_lock_is_final_and_a_bad_or_late_pick_is_ignored_without_a_strike() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0, 2])))
	var a: ClientSession = run.join(0)
	var _b: ClientSession = run.join(2)
	run.step(5)
	a.pick_doctrine(run.content.doctrines.size(), true)        # no such doctrine
	run.step(20)
	assert_bool(run.life.lobby.locked(0)).is_false()
	a.pick_doctrine(1, true)
	run.step(20)
	a.pick_doctrine(2, true)
	run.step(30)
	a.pick_doctrine(2, false)
	run.step(20)
	assert_bool(run.life.lobby.locked(0)).is_true()
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	assert_str(String(run.doctrine_of(0))).is_equal(String(run.content.doctrines[1].id))
	run.step(2)
	a.pick_doctrine(0, true)                                    # after the reveal
	run.step(5)
	assert_str(String(run.doctrine_of(0))).is_equal(String(run.content.doctrines[1].id))
	assert_int(run.rig.session.peer_of_slot(0).link.strikes).is_equal(0)


func test_a_custom_host_locked_doctrine_needs_no_pick() -> void:
	var c: MatchConfig = _config(PackedInt32Array([]), &"custom")
	_seat(c, 0, 2)
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(0)
	run.step(5)
	assert_int(run.life.phase).is_greater(Protocol.SessionPhase.LOBBY)
	assert_str(String(run.doctrine_of(0))).is_equal(String(run.content.doctrines[2].id))
	assert_int(a.lobby.flags_of(0) & Protocol.LOBBY_SLOT_LOCKED).is_not_equal(0)


func test_coop_picks_are_shown_without_blindness() -> void:
	var c: MatchConfig = _config(PackedInt32Array([]), &"coop", 4)
	var one: int = c.slots[0]
	var two: int = c.slots[1]
	for slot: int in [one, two]:
		_seat(c, slot)
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(one)
	var b: ClientSession = run.join(two)
	run.step(5)
	a.pick_doctrine(2, false)
	run.step(5)
	assert_int(b.lobby.doctrine_of(one)).is_equal(2)
	assert_int(b.lobby.doctrine_of(two)).is_equal(Protocol.DOCTRINE_HIDDEN)


func test_the_auto_economy_tag_is_shown_permits_set_adjutant_and_starts_the_profile() -> void:
	var c: MatchConfig = _config(PackedInt32Array([]))
	_seat(c, 0)
	_seat(c, 2)
	c.set_adjutant(0, "economy")
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(0)
	var b: ClientSession = run.join(2)
	run.step(5)
	assert_int(b.lobby.flags_of(0) & Protocol.LOBBY_SLOT_AUTO_ECONOMY).is_not_equal(0)    # the opponent sees it
	assert_int(a.lobby.flags_of(2) & Protocol.LOBBY_SLOT_AUTO_ECONOMY).is_equal(0)
	assert_int(run.rig.session.validator().auto_economy_slots).is_equal(1)
	a.pick_doctrine(0, true)
	b.pick_doctrine(1, true)
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	run.step(15)
	var view: SimView = run.rig.session.world().view()
	assert_int(view.player_state(0).adjutant_profile).is_equal(ProtocolValidator.PROFILE_ECONOMY)
	assert_int(view.player_state(2).adjutant_profile).is_equal(-1)
	# ServerSession's validator: the tagged player may toggle the profile, the other may not
	var rejected: int = run.rig.session.commands_rejected
	a.send_command(Command.set_adjutant(0, false, ProtocolValidator.PROFILE_ECONOMY, 0))
	run.step(5)
	assert_int(view.player_state(0).adjutant_profile).is_equal(-1)
	a.send_command(Command.set_adjutant(0, true, ProtocolValidator.PROFILE_ECONOMY, 0))
	run.step(5)
	assert_int(view.player_state(0).adjutant_profile).is_equal(ProtocolValidator.PROFILE_ECONOMY)
	assert_int(run.rig.session.commands_rejected).is_equal(rejected)
	b.send_command(Command.set_adjutant(2, true, ProtocolValidator.PROFILE_ECONOMY, 0))
	run.step(5)
	assert_int(view.player_state(2).adjutant_profile).is_equal(-1)
	assert_int(run.rig.session.commands_rejected).is_equal(rejected + 1)


func test_loaded_waits_for_the_apps_call_and_the_load_timeout_still_applies() -> void:
	var c: MatchConfig = _config(PackedInt32Array([0, 2]))
	c.load_timeout_s = 3.0
	var run: Run = Run.new(c)
	var a: ClientSession = run.join(0)
	var b: ClientSession = run.join(2)
	run.rig.load_at[0] = 100000                               # neither app ever says its view is warm
	run.rig.load_at[1] = 100000
	run.step(5)
	a.pick_doctrine(0, true)
	b.pick_doctrine(1, true)
	run.step(20)
	assert_int(run.rig.session.peer_of_slot(0).link.state).is_equal(ClientLink.State.LOADING)
	assert_int(a.state).is_equal(ClientSession.State.LOADING)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOADING)   # revealed, still waiting for LOADED
	b.mark_loaded(b.welcome.map_hash)
	run.step(3)
	assert_int(run.rig.session.peer_of_slot(2).link.state).is_equal(ClientLink.State.PLAYING)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOADING)
	run.step(90)                                              # WELCOME + load_timeout_s passed for the silent one
	assert_object(run.rig.session.peer_of_slot(0)).is_null()
	assert_int(run.life.phase).is_greater(Protocol.SessionPhase.LOADING)


func test_map_loading_overlaps_the_window_and_welcome_after_the_reveal_names_every_doctrine() -> void:
	var run: Run = Run.new(_config(PackedInt32Array([0])))
	var a: ClientSession = run.join(0)
	run.step(60)                                              # LOADED long sent; the window still runs
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_int(run.rig.session.peer_of_slot(0).link.state).is_equal(ClientLink.State.PLAYING)
	a.pick_doctrine(1, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING, 5)).is_true()
	run.step(1)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.COUNTDOWN)    # no wall clock added by loading
	assert_int(run.rig.session.doctrine_index(0)).is_equal(1)
	assert_int(run.rig.session.doctrine_index(2)).is_between(0, 2)


func test_a_session_past_the_lobby_writes_the_worlds_doctrines_into_welcome() -> void:
	var content: ContentSet = WorldTestKit.content()
	var c: MatchConfig = _config(PackedInt32Array([0]))
	var world: SimWorld = c.new_world(content, 7)
	world.add_player(0, 0, content.doctrines[2].id, PlayerTable.KIND_HUMAN)
	var rig: ServerRig = ServerRig.new(world, content)
	var cs: ClientSession = rig.add_client(0, 0)
	rig.step(3)
	assert_array(Array(cs.welcome.player_doctrine)).contains_exactly([2])
	rig.session.phase = Protocol.SessionPhase.LOBBY
	assert_int(rig.session.doctrine_index(0)).is_equal(Protocol.DOCTRINE_HIDDEN)
