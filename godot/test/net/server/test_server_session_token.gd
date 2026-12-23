extends GdUnitTestSuite
## NET-27: HELLO against a ServerSession with `tokens` set (server/token/MODULE.md): the token names the seat, a refusal
## carries the 04 s11.1 reason, and a token is only burnt once its player is seated.

var _d: Dictionary = JoinTokenKit.doc()
var _clock: LocalClock
var _server: LocalTransport
var _session: ServerSession
var _clients: Array[ClientSession] = []


func before_test() -> void:
	_clients.clear()
	_clock = LocalClock.new()
	_server = LocalTransport.new_server(_clock)
	_session = ServerSession.new(WorldTestKit.world(), WorldTestKit.content())
	_session.add_transport(_server)
	_session.tokens = JoinTokenKit.verifier(_d)
	var issued: int = _d["issued_at"]
	var at: int = issued + 10
	_session.tokens.unix_time = func() -> int: return at


func _connect(token: PackedByteArray) -> ClientSession:
	var cs: ClientSession = ClientSession.new(_server.connect_client(), 0)
	cs.configure(WorldTestKit.content(), _session.world().terrain())
	var hash32: PackedByteArray = PackedByteArray()
	var _r: int = hash32.resize(Protocol.HASH_BYTES)
	var _ok: bool = cs.hello(hash32, token, Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER, Protocol.Role.PLAYER)
	_clients.append(cs)
	for _i: int in 6:
		_clock.advance_tick()
		_session.tick()
		for c: ClientSession in _clients:
			c.tick()
	return cs


func test_the_token_names_the_seat_not_the_claim_order() -> void:
	_session.add_human_seat(0, 0)
	_session.add_human_seat(2, 1)
	var cs: ClientSession = _connect(JoinTokenKit.bytes(_d, "player"))
	assert_int(cs.welcome.slot).is_equal(2)
	assert_int(cs.welcome.team).is_equal(1)
	assert_int(cs.refuse_reason).is_equal(-1)


func test_expired_foreign_replayed_and_missing_tokens_are_refused_with_their_reasons() -> void:
	for slot: int in [0, 2, 4]:
		_session.add_human_seat(slot, 0)
	assert_int(_connect(JoinTokenKit.bytes(_d, "expired")).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_EXPIRED)
	assert_int(_connect(JoinTokenKit.bytes(_d, "foreign_match")).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(_connect(PackedByteArray()).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	var seated: ClientSession = _connect(JoinTokenKit.bytes(_d, "player"))
	assert_int(seated.refuse_reason).is_equal(-1)
	seated.mark_loaded(seated.welcome.map_hash)                      # LOADED burns the token (J4)
	assert_int(_connect(JoinTokenKit.bytes(_d, "player")).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)
	assert_int(_connect(JoinTokenKit.bytes(_d, "slot_thief")).refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)
	assert_int(_session.refused).is_equal(5)


func test_a_refusal_logs_the_outcome_name_and_nothing_secret() -> void:
	_session.add_human_seat(0, 0)
	var lines: PackedStringArray = PackedStringArray()
	Log.set_sink(func(_level: int, _tag: StringName, msg: String) -> void: var _a: bool = lines.push_back(msg))
	var _c: ClientSession = _connect(JoinTokenKit.bytes(_d, "foreign_match"))
	Log.set_sink(Callable())
	var said: String = "\n".join(lines)
	assert_str(said).contains("FOREIGN_MATCH")
	assert_bool(said.contains(String(_d["keys"]["current"]))).is_false()
	assert_bool(said.contains(String(JoinTokenKit.row(_d, "foreign_match")["hex"]).left(32))).is_false()


func test_the_match_process_refuses_a_missing_or_invalid_key_set() -> void:
	var good: String = _d["keys"]["current"]
	var match_id: PackedByteArray = JoinToken.uuid_bytes(_d["match_id"])
	var bad: Array[JoinTokenVerifier] = [null,
			JoinTokenVerifier.new(JoinKeys.parse("", ""), match_id),
			JoinTokenVerifier.new(JoinKeys.parse("zz".repeat(32), ""), match_id),
			JoinTokenVerifier.new(JoinKeys.parse(good, "zz".repeat(32)), match_id)]
	var errors: PackedStringArray = PackedStringArray()
	Log.set_sink(func(level: int, _tag: StringName, msg: String) -> void:
		if level == Log.Level.ERROR:
			var _a: bool = errors.push_back(msg))
	for v: JoinTokenVerifier in bad:
		_session.tokens = v
		var main: ServerMain = auto_free(ServerMain.new())
		main.start(_session, [])
		assert_str(ServerMain.refusal(_session)).is_not_empty()
		assert_object(main.session).is_null()
		assert_bool(main.is_physics_processing()).is_false()
	Log.set_sink(Callable())
	assert_int(errors.size()).is_equal(bad.size())
	assert_bool("\n".join(errors).contains("zzzz")).is_false()
	_session.tokens = JoinTokenKit.verifier(_d)
	var ok: ServerMain = auto_free(ServerMain.new())
	ok.start(_session, [])
	assert_str(ServerMain.refusal(_session)).is_empty()
	assert_object(ok.session).is_same(_session)


func test_a_spectator_token_takes_no_player_seat() -> void:
	_session.add_human_seat(0, 0)
	assert_int(_connect(JoinTokenKit.bytes(_d, "spectator")).refuse_reason).is_equal(Protocol.RefuseReason.TOKEN_INVALID)


func test_a_token_refused_for_want_of_a_seat_is_not_burnt() -> void:
	_session.add_human_seat(0, 0)
	var t: PackedByteArray = JoinTokenKit.bytes(_d, "player")
	assert_int(_connect(t).refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)
	_session.add_human_seat(2, 1)
	assert_int(_connect(t).refuse_reason).is_equal(-1)


func test_claim_slot() -> void:
	_session.add_human_seat(2, 1)
	var p: ServerPeer = ServerPeer.new(9, ClientLink.new(9, _server, _session.limits, 0))
	assert_int(_session.claim_slot(p, 0)).is_equal(ServerSession.NO_SEAT)
	assert_int(_session.claim_slot(p, 2)).is_equal(0)
	assert_int(_session.claim_slot(p, 2)).is_equal(ServerSession.NO_SEAT)
