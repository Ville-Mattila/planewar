extends GdUnitTestSuite
## NET-46 client half: the LOBBY codec, ClientLobby, the MATCH_END tail decoder, Ore Field capacities after the map load
## and a WELCOME with an empty `config`.


static func _state() -> LobbyState:
	var s: LobbyState = LobbyState.new()
	s.revealed = true
	s.countdown_ticks = 7
	s.add(0, Protocol.LOBBY_SLOT_LOCKED | Protocol.LOBBY_SLOT_CONNECTED, 1)
	s.add(2, Protocol.LOBBY_SLOT_BOT, Protocol.DOCTRINE_HIDDEN)
	return s


static func _client() -> ClientSession:
	var rig: ServerRig = ServerRig.new(WorldTestKit.world(), WorldTestKit.content())
	return rig.add_client(0, 0)


func test_lobby_state_and_pick_round_trip_within_the_catalogue_limits() -> void:
	var b: PackedByteArray = LobbyState.encode(_state())
	assert_int(b.size()).is_equal(LobbyState.HEAD_BYTES + 2 * LobbyState.ENTRY_BYTES)
	var out: LobbyState = LobbyState.new()
	assert_bool(LobbyState.decode(b, out)).is_true()
	assert_bool(out.revealed).is_true()
	assert_int(out.countdown_ticks).is_equal(7)
	assert_array(Array(out.slot)).contains_exactly([0, 2])
	assert_array(Array(out.doctrine)).contains_exactly([1, Protocol.DOCTRINE_HIDDEN])
	assert_int(out.index_of(2)).is_equal(1)
	var full: LobbyState = LobbyState.new()
	for i: int in LobbyState.SLOTS_MAX:
		full.add(i, 0, 0)
	assert_int(LobbyState.encode(full).size()).is_less_equal(Protocol.max_bytes(Protocol.LOBBY_STATE))
	var pick: PackedInt64Array = PackedInt64Array()
	assert_bool(LobbyState.decode_pick(LobbyState.encode_pick(2, true), pick)).is_true()
	assert_array(Array(pick)).contains_exactly([2, 1])
	assert_array(Array(LobbyState.encode_pick(Protocol.DOCTRINE_HIDDEN, true))).is_empty()
	assert_array(Array(LobbyState.encode_pick(-1, false))).is_empty()


func test_malformed_lobby_messages_are_refused_and_change_nothing() -> void:
	var b: PackedByteArray = LobbyState.encode(_state())
	var bad: Array[PackedByteArray] = [PackedByteArray(), b.slice(0, b.size() - 1), b + PackedByteArray([0])]
	var copy: PackedByteArray = b.duplicate()
	copy[1] = 2                                       # an unknown flag
	bad.append(copy)
	copy = b.duplicate()
	copy[5] = LobbyState.SLOTS_MAX                    # no such slot
	bad.append(copy)
	copy = b.duplicate()
	copy[8] = copy[5]                                 # the same slot twice
	bad.append(copy)
	var out: LobbyState = LobbyState.new()
	for message: PackedByteArray in bad:
		assert_bool(LobbyState.decode(message, out)).is_false()
	assert_int(out.slot.size()).is_equal(0)
	var pick: PackedInt64Array = PackedInt64Array()
	assert_bool(LobbyState.decode_pick(PackedByteArray([Protocol.DOCTRINE_PICK, 0, 2]), pick)).is_false()
	assert_bool(LobbyState.decode_pick(PackedByteArray([Protocol.DOCTRINE_PICK, 0]), pick)).is_false()


func test_the_client_counts_the_window_down_locally() -> void:
	var lobby: ClientLobby = ClientLobby.new()
	assert_float(lobby.remaining_s(0.0, 30)).is_equal(-1.0)
	assert_int(lobby.doctrine_of(0)).is_equal(Protocol.DOCTRINE_HIDDEN)
	var s: LobbyState = _state()
	s.revealed = false
	s.countdown_ticks = 600
	var cs: ClientSession = _client()
	assert_bool(lobby.apply(LobbyState.encode(s), 1000.0, NetPlayers.new(), cs.prediction)).is_true()
	assert_float(lobby.remaining_s(6000.0, 30)).is_equal_approx(15.0, 0.001)
	assert_float(lobby.remaining_s(90000.0, 30)).is_equal(0.0)
	assert_int(lobby.flags_of(2)).is_equal(Protocol.LOBBY_SLOT_BOT)
	assert_bool(lobby.apply(PackedByteArray([Protocol.LOBBY_STATE]), 1000.0, NetPlayers.new(), cs.prediction)).is_false()
	assert_int(lobby.revision).is_equal(1)


func test_an_empty_welcome_config_is_accepted_and_match_end_reaches_the_session() -> void:
	var rig: ServerRig = ServerRig.new(WorldTestKit.world(), WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	var _n: int = rig.join_all()
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	assert_int(cs.welcome.config.size()).is_equal(0)
	assert_int(cs.malformed).is_equal(0)
	assert_object(cs.match_result).is_null()
	var r: MatchResult = MatchResult.new()
	r.winner_team = -1
	cs.receive(Protocol.CH_CONTROL, MatchEndMsg.encode(r, Protocol.MatchEndReason.ABANDONED, 2, PackedByteArray()))
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)
	assert_int(cs.match_result.winner_team).is_equal(-1)


func test_the_map_load_sets_the_ore_field_capacities_of_the_view() -> void:
	var rig: ServerRig = ServerRig.new(WorldTestKit.world(), WorldTestKit.content())
	rig.session.map_id = "cradle"
	var cs: ClientSession = rig.add_client(0, 0)
	rig.load_at[0] = 100000
	rig.step(3)
	assert_int(cs.state).is_equal(ClientSession.State.LOADING)
	assert_int(cs.view().detail.field_capacity.size()).is_equal(0)
	cs.mark_loaded(cs.welcome.map_hash)
	assert_int(cs.view().detail.field_capacity.size()).is_greater(0)
	for map: String in ["tiny_test", "cradle", "anvil", "rimewater"]:
		var fields: OreFields = OreFields.new()
		assert_int(fields.load_map_dir(MapFields.MAPS_ROOT + map)).is_greater(0)
		assert_array(Array(MapFields.capacities(map))).override_failure_message(map).is_equal(Array(fields.capacity))
	assert_array(Array(cs.view().detail.field_capacity)).is_equal(Array(MapFields.capacities("cradle")))
	assert_array(Array(MapFields.capacities("../maps/cradle"))).is_empty()
	assert_array(Array(MapFields.capacities("no_such_map"))).is_empty()
