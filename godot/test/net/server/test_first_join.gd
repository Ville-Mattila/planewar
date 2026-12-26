extends GdUnitTestSuite
## NET-26, R0 A-194: a seat's credential is retired when its successor is confirmed, and LOADED is the confirmation. A
## first WELCOME lost with its link locks nobody out: the same token takes the seat again until LOADED or LEAVE(QUIT).

var _d: Dictionary = JoinTokenKit.doc()
var _at: int = 0


func _rig(load: bool = true) -> ReconnectRig:
	var r: ReconnectRig = ReconnectRig.new(WorldTestKit.world())
	r.rig.session.tokens = JoinTokenKit.verifier(_d)
	var issued: int = _d["issued_at"]
	_at = issued + 10
	r.rig.session.tokens.unix_time = func() -> int: return _at
	var _c: ClientSession = r.add_client(2, 1, JoinTokenKit.bytes(_d, "player"))
	r.rig.load_at[0] = 0 if load else 1 << 30
	return r


func _outcome(r: ReconnectRig, name: String = "player") -> JoinTokenVerifier.Outcome:
	return r.rig.session.tokens.check(JoinTokenKit.bytes(_d, name), _at)


## A second, connector-less client presenting `token` with no secret.
func _hello(r: ReconnectRig, token: String) -> ClientSession:
	return r.hello_as(0, PackedByteArray(), JoinTokenKit.bytes(_d, token))


func _until_loading(r: ReconnectRig) -> void:
	for _i: int in 200:
		if r.rig.clients[0].state == ClientSession.State.LOADING:
			return
		r.step()
	fail("never LOADING")


func test_a_first_welcome_lost_once_or_three_times_in_a_row_ends_in_playing() -> void:
	for losses: int in [1, 3]:
		var r: ReconnectRig = _rig()
		var cs: ClientSession = r.rig.clients[0]
		for _k: int in losses:
			assert_bool(r.lose_next_welcome(0, 2)).is_true()
			assert_int(cs.welcome.session_id).is_equal(0)          # the client never saw a WELCOME
		assert_int(r.until_playing(0, 600)).is_less(600)
		assert_int(cs.refuse_reason).is_equal(-1)
		assert_int(cs.welcome.slot).is_equal(2)
		assert_int(r.rig.session.peers().size()).is_equal(1)       # the replaced links are gone
		assert_bool(r.rig.world.view().player_state(2).connected).is_true()
		assert_int(_outcome(r)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)


func test_the_same_token_after_loaded_is_replayed() -> void:
	var r: ReconnectRig = _rig()
	assert_int(r.until_playing(0, 100)).is_less(100)
	assert_int(_outcome(r)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)
	assert_int(_hello(r, "player").refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(r.rig.clients[0].state).is_equal(ClientSession.State.PLAYING)


func test_a_rejoin_by_secret_that_loads_burns_the_token_too() -> void:
	var r: ReconnectRig = _rig(false)
	var cs: ClientSession = r.rig.clients[0]
	_until_loading(r)
	var first: PackedByteArray = cs.welcome.secret.duplicate()
	assert_int(_outcome(r)).is_equal(JoinTokenVerifier.Outcome.OK)        # WELCOME sent, not LOADED: pending
	r.sever(0)
	r.rig.load_at[0] = 0
	assert_int(r.until_playing(0, 400)).is_less(400)
	assert_array(Array(cs.welcome.secret)).is_not_equal(Array(first))
	assert_int(_outcome(r)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)


func test_another_users_token_for_the_claimed_slot_is_slot_taken() -> void:
	var r: ReconnectRig = _rig(false)
	_until_loading(r)
	assert_int(_outcome(r, "slot_thief")).is_equal(JoinTokenVerifier.Outcome.SLOT_TAKEN)
	assert_int(_hello(r, "slot_thief").refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)


func test_leave_quit_before_loaded_burns_the_token_and_to_menu_does_not() -> void:
	for reason: int in [Protocol.LeaveReason.QUIT, Protocol.LeaveReason.TO_MENU]:
		var r: ReconnectRig = _rig(false)
		_until_loading(r)
		r.rig.clients[0].leave(reason)
		r.step(8)
		var quit: bool = reason == Protocol.LeaveReason.QUIT
		assert_int(_outcome(r)).is_equal(JoinTokenVerifier.Outcome.REPLAYED if quit else JoinTokenVerifier.Outcome.OK)
		assert_int(_hello(r, "player").refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID if quit else -1)


func test_an_expired_token_on_a_pending_seat_is_refused_while_the_pending_secret_is_accepted() -> void:
	var r: ReconnectRig = _rig(false)
	var cs: ClientSession = r.rig.clients[0]
	_until_loading(r)
	_at += 600
	assert_int(_hello(r, "player").refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_EXPIRED)
	r.sever(0)                                                 # the client retries with the token and the secret
	r.rig.load_at[0] = 0
	assert_int(r.until_playing(0, 400)).is_less(400)
	assert_int(cs.refuse_reason).is_equal(-1)


func test_a_link_lost_before_any_welcome_ends_a_client_without_a_way_back() -> void:
	var r: ReconnectRig = _rig()
	var cs: ClientSession = r.rig.clients[0]
	cs.reconnect.connectors.clear()
	assert_bool(r.lose_next_welcome(0, 2)).is_true()
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)


# A matchmade lobby of humans 0 and 2 with the fixture's verifier; slot 2 joins with the fixture's player token.
func _lobby_match() -> LobbyRig:
	var run: LobbyRig = LobbyRig.new(LobbyRig.config_of(PackedInt32Array([0, 2])))
	run.rig.session.tokens = JoinTokenKit.verifier(_d)
	var issued: int = _d["issued_at"]
	run.rig.session.tokens.unix_time = func() -> int: return issued + 10
	return run


func test_a_first_welcome_lost_in_the_lobby_returns_by_the_pending_token() -> void:
	var run: LobbyRig = _lobby_match()
	var cs: ClientSession = run.join(2, JoinTokenKit.bytes(_d, "player"))
	for _i: int in 10:                              # the server alone: the WELCOME is built and never read
		run.rig.clock.advance_tick()
		run.life.tick()
		if run.rig.session.peers().size() == 1 and run.rig.session.peers()[0].link.state == ClientLink.State.LOADING:
			break
		cs.tick()
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_int(cs.welcome.session_id).is_equal(0)
	run.drop(0)
	assert_bool(run.come_back(0)).is_true()
	assert_int(run.life.phase).is_equal(Protocol.SessionPhase.LOBBY)
	assert_int(cs.refuse_reason).is_equal(-1)
	assert_int(cs.welcome.slot).is_equal(2)
	assert_int(run.rig.session.peers().size()).is_equal(1)


func test_a_newcomer_without_a_token_gets_an_unused_seat_before_one_in_its_grace() -> void:
	var r: ReconnectRig = ReconnectRig.new(WorldTestKit.world())
	var _a: ClientSession = r.add_client(2, 1)
	r.rig.session.add_human_seat(1, 1)
	r.rig.load_at[0] = 1 << 30
	_until_loading(r)
	r.cut(0)                                                   # lost before LOADED: in grace, not held
	r.rig.frozen[0] = 1
	r.step(3)
	assert_int(r.rig.session.reconnect.status[2]).is_equal(Protocol.PlayerStatus.DISCONNECTED_GRACE)
	var b: ClientSession = r.hello_as(0, PackedByteArray(), PackedByteArray([1, 2, 3]))
	assert_int(b.welcome.slot).is_equal(1)
	var c: ClientSession = r.hello_as(0, PackedByteArray(), PackedByteArray([1, 2, 3]))
	assert_int(c.welcome.slot).is_equal(2)                     # no unused seat left: the grace one is open
