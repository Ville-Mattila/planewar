extends GdUnitTestSuite
## NET-46, R0 B.41 A-201: the reconnect grace applies in the lobby. A seated human whose link drops keeps the seat, the
## early close waits for it only while it has no lock, it rejoins the lobby or the running match by its secret, the
## caretaker takes the slot once the grace is over and LEAVE(QUIT) frees the seat at once.

const BOT: int = Protocol.LOBBY_SLOT_BOT
const LOCKED: int = Protocol.LOBBY_SLOT_LOCKED
const TAG: int = Protocol.LOBBY_SLOT_AUTO_ECONOMY


# Humans 0 and 2 seated and listed, slot 2 with the "Auto economy" preference.
func _two() -> LobbyRig:
	var c: MatchConfig = LobbyRig.config_of(PackedInt32Array([0, 2]))
	c.set_adjutant(2, "economy")
	var run: LobbyRig = LobbyRig.new(c)
	var _a: ClientSession = run.join(0)
	var _b: ClientSession = run.join(2)
	run.step(5)
	return run


func _kind(run: LobbyRig, slot: int) -> int:
	return run.rig.session.world().view().player_state(slot).kind


func test_a_dropped_human_without_a_lock_holds_the_window_open_and_keeps_the_seat() -> void:
	var run: LobbyRig = _two()
	var a: ClientSession = run.rig.clients[0]
	run.drop(1)
	run.step(3)
	a.pick_doctrine(0, true)
	run.step(30)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_bool(run.until(Protocol.SessionPhase.LOADING)).is_true()
	assert_int(run.rig.steps).is_greater(20 * 30 - 4)
	run.step(2)
	var ps: PlayerStateView = run.rig.session.world().view().player_state(2)
	assert_int(ps.kind).is_equal(PlayerTable.KIND_HUMAN)
	assert_bool(ps.connected).is_false()
	assert_int(ps.disconnect_tick).is_equal(0)
	assert_str(String(ps.doctrine)).is_not_empty()          # the random fallback, as for a connected one
	assert_int(a.lobby.flags_of(2) & BOT).is_equal(0)
	assert_int(a.lobby.flags_of(2) & TAG).is_not_equal(0)
	assert_int(a.view().player_state(2).kind).is_equal(PlayerTable.KIND_HUMAN)


func test_a_dropped_human_with_a_lock_does_not_hold_the_window_open() -> void:
	var run: LobbyRig = _two()
	run.rig.clients[1].pick_doctrine(2, true)
	run.step(3)
	run.drop(1)
	run.step(3)
	run.rig.clients[0].pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING, 5)).is_true()
	assert_int(_kind(run, 2)).is_equal(PlayerTable.KIND_HUMAN)
	assert_str(String(run.doctrine_of(2))).is_equal(String(run.content.doctrines[2].id))


func test_a_reconnect_in_the_lobby_keeps_the_lock_and_gets_the_current_lobby_state() -> void:
	var run: LobbyRig = _two()
	var b: ClientSession = run.rig.clients[1]
	b.pick_doctrine(2, true)
	run.step(3)
	run.drop(1)
	run.step(10)
	assert_bool(run.come_back(1)).is_true()
	run.step(5)
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_bool(b.lobby.state.revealed).is_false()
	assert_int(b.lobby.flags_of(2) & LOCKED).is_not_equal(0)
	assert_int(b.lobby.flags_of(2) & Protocol.LOBBY_SLOT_CONNECTED).is_not_equal(0)
	run.rig.clients[0].pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	assert_str(String(run.doctrine_of(2))).is_equal(String(run.content.doctrines[2].id))


func test_an_unlocked_pick_can_still_be_made_after_a_rejoin() -> void:
	var run: LobbyRig = _two()
	run.drop(1)
	run.step(10)
	assert_bool(run.come_back(1)).is_true()
	run.rig.clients[0].pick_doctrine(0, true)
	run.rig.clients[1].pick_doctrine(1, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING, 5)).is_true()
	assert_str(String(run.doctrine_of(2))).is_equal(String(run.content.doctrines[1].id))


func test_a_rejoin_into_the_running_match_and_player_status_keeps_the_auto_economy_tag() -> void:
	var run: LobbyRig = _two()
	run.drop(1)
	run.rig.clients[0].pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	run.step(10)
	assert_bool(run.come_back(1)).is_true()
	run.step(30)
	var b: ClientSession = run.rig.clients[1]
	assert_int(b.state).is_equal(ClientSession.State.PLAYING)
	assert_bool(run.rig.session.world().view().player_state(2).connected).is_true()
	assert_int(b.view().player_state(2).doctrine.length()).is_greater(0)
	var flags: int = -1
	for message: PackedByteArray in run.packets(0, Protocol.PLAYER_STATUS):
		var out: PackedInt32Array = PackedInt32Array()
		if PlayerStatusCodec.decode(message, out) and out[0] == 2:
			flags = out[3]
	assert_int(flags & Protocol.PSTATUS_AUTO_ECONOMY).is_not_equal(0)


func test_quit_in_the_lobby_frees_the_seat_at_once() -> void:
	var run: LobbyRig = _two()
	var a: ClientSession = run.rig.clients[0]
	run.rig.clients[1].leave(Protocol.LeaveReason.QUIT)
	run.step(3)
	a.pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.LOADING, 5)).is_true()
	run.step(2)
	assert_int(_kind(run, 2)).is_equal(PlayerTable.KIND_BOT)
	assert_int(a.lobby.flags_of(2) & BOT).is_not_equal(0)
	assert_int(a.lobby.flags_of(2) & TAG).is_equal(0)


func test_the_caretaker_runs_a_slot_dropped_in_the_lobby_once_the_grace_is_over() -> void:
	var content: ContentSet = Ai29Kit.content()
	var c: MatchConfig = MatchConfig.for_mode(&"pvp_1v1", "cradle", 2, content)
	c.join_window_s = 4.0
	c.countdown_s = 1.0
	c.reconnect_grace_s = 2.0
	LobbyRig.seat(c, 0)
	LobbyRig.seat(c, 2)
	var made: Array[AiDriver] = []
	var run: LobbyRig = LobbyRig.new(c, func(w: SimWorld) -> AiDriver:
		made.append(Ai29Kit.driver(w))
		return made[0], content)
	var a: ClientSession = run.join(0)
	var _b: ClientSession = run.join(2)
	run.step(5)
	run.drop(1)
	a.pick_doctrine(0, true)
	assert_bool(run.until(Protocol.SessionPhase.PLAYING)).is_true()
	var adj: Adjutant = made[0].adjutant()
	run.step(30)
	assert_bool(adj.caretaker(2)).is_false()               # the grace counts from the start of the match
	run.step(60)
	assert_bool(adj.caretaker(2)).is_true()
	assert_bool(adj.caretaker(0)).is_false()


func test_a_loaded_call_made_while_reconnecting_is_not_lost() -> void:
	var run: LobbyRig = LobbyRig.new(LobbyRig.config_of(PackedInt32Array([0])))
	var a: ClientSession = run.join(0)
	run.rig.load_at[0] = 100000                             # the rig's app stays quiet: the call below is the only one
	run.step(5)
	var map_hash: PackedByteArray = a.welcome.map_hash.duplicate()
	run.drop(0)
	assert_int(a.state).is_equal(ClientSession.State.RECONNECTING)
	a.mark_loaded(map_hash)
	assert_bool(run.come_back(0)).is_true()
	run.step(5)
	assert_int(run.rig.session.peer_of_slot(0).link.state).is_equal(ClientLink.State.PLAYING)
