extends GdUnitTestSuite
## NET-20: the client's MATCH_END decoder reads back every field `MatchEndMsg` writes, rejects anything else without
## writing, and `ClientSession` publishes it with the COMMAND_RESULT codes.


static func _result() -> MatchResult:
	var r: MatchResult = MatchResult.new()
	r.winner_team = 1
	r.tick = 4321
	r.structure_value = PackedInt32Array([700, 900])
	for slot: int in [0, 3]:
		var p: PlayerResult = PlayerResult.new()
		p.slot = slot
		var v: int = 100 * (slot + 1)
		p.score_pilot = v + 1
		p.score_commander = v + 2
		p.kills = v + 3
		p.deaths = v + 4
		p.structures_built = v + 5
		p.structures_destroyed = v + 6
		p.manual_landings = v + 7
		p.sorties = v + 8
		p.ore_mined = v + 9
		p.ore_spent = v + 10
		p.ice_delivered = v + 11
		p.pilot_time_s = PackedInt32Array([1, 2, 3, 4, 5])
		p.medals = PackedByteArray([slot, 9]) if slot > 0 else PackedByteArray()
		r.players.append(p)
	return r


static func _bytes(r: MatchResult) -> PackedByteArray:
	var hash_bytes: PackedByteArray = MatchEndMsg.result_hash("m", r)
	return MatchEndMsg.encode(r, Protocol.MatchEndReason.SURRENDER, 2, hash_bytes)


func test_round_trip_of_every_field() -> void:
	var r: MatchResult = _result()
	var out: MatchEndInfo = MatchEndInfo.new()
	assert_bool(MatchEndCodec.decode(_bytes(r), out)).is_true()
	assert_int(out.winner_team).is_equal(1)
	assert_int(out.reason).is_equal(Protocol.MatchEndReason.SURRENDER)
	assert_int(out.tick).is_equal(4321)
	assert_array(Array(out.result_hash)).is_equal(Array(MatchEndMsg.result_hash("m", r)))
	assert_array(Array(out.structure_value)).is_equal([700, 900])
	assert_int(out.players.size()).is_equal(2)
	for k: int in 2:
		var want: PlayerResult = r.players[k]
		var got: MatchEndRow = out.players[k]
		for field: String in ["slot", "score_pilot", "score_commander", "kills", "deaths", "structures_built",
				"structures_destroyed", "manual_landings", "sorties", "ore_mined", "ore_spent", "ice_delivered",
				"pilot_time_s", "medals"]:
			assert_that(got.get(field)).override_failure_message(field).is_equal(want.get(field))


func test_no_winner_and_a_damaged_message_is_rejected_untouched() -> void:
	var r: MatchResult = _result()
	r.winner_team = -1
	var good: PackedByteArray = _bytes(r)
	var out: MatchEndInfo = MatchEndInfo.new()
	assert_bool(MatchEndCodec.decode(good, out)).is_true()
	assert_int(out.winner_team).is_equal(-1)
	var longer: PackedByteArray = good.duplicate()
	var _a: bool = longer.push_back(0)
	for bad: PackedByteArray in [good.slice(0, good.size() - 1), longer, good.slice(0, SessionCodec.MATCH_END_HEAD_BYTES)]:
		var untouched: MatchEndInfo = MatchEndInfo.new()
		assert_bool(MatchEndCodec.decode(bad, untouched)).is_false()
		assert_int(untouched.tick).is_equal(0)
		assert_array(untouched.players).is_empty()


func test_every_truncation_is_rejected_and_an_empty_tail_is_a_whole_message() -> void:
	var good: PackedByteArray = _bytes(_result())
	for n: int in good.size():
		assert_bool(MatchEndCodec.decode(good.slice(0, n), MatchEndInfo.new())).override_failure_message(str(n)).is_false()
	var empty: MatchResult = MatchResult.new()
	empty.winner_team = -1
	var out: MatchEndInfo = MatchEndInfo.new()
	var bare: PackedByteArray = MatchEndMsg.encode(empty, Protocol.MatchEndReason.ABANDONED, 0, PackedByteArray())
	assert_bool(MatchEndCodec.decode(bare, out)).is_true()
	assert_array(Array(out.structure_value)).is_empty()
	assert_array(out.players).is_empty()


func test_the_session_publishes_the_result_and_command_results() -> void:
	var cs: ClientSession = ClientSession.new(LocalTransport.new_server(LocalClock.new()).connect_client(), 0)
	cs.receive(Protocol.CH_CONTROL, _bytes(_result()))
	assert_int(cs.state).is_equal(ClientSession.State.ENDED)
	assert_int(cs.match_result.winner_team).is_equal(1)
	assert_int(cs.match_result.players.size()).is_equal(2)
	var live: ClientSession = ClientSession.new(LocalTransport.new_server(LocalClock.new()).connect_client(), 0)
	live.state = ClientSession.State.PLAYING
	live.receive(Protocol.CH_CONTROL, PossessCodec.encode_result(7, Protocol.ResultCode.REJECTED_PLACEMENT, 2))
	assert_array(live.command_results).is_equal([Vector3i(7, Protocol.ResultCode.REJECTED_PLACEMENT, 2)])
	live.tick()
	assert_array(live.command_results).is_empty()


func test_send_command_returns_the_seq_its_result_names() -> void:
	var cs: ClientSession = ClientSession.new(LocalTransport.new_server(LocalClock.new()).connect_client(), 0)
	assert_int(cs.send_command(Command.release(0))).is_equal(0)
	assert_int(cs.send_command(Command.release(0))).is_equal(1)
	assert_int(cs.send_command(null)).is_equal(-1)
	cs.leave()
	assert_int(cs.send_command(Command.release(0))).is_equal(-1)
