extends GdUnitTestSuite
## NET-22 (04 s2.3, s8, R0 C2-17): MATCH_END carries every field, and result_hash covers (match_id, tick, winner,
## per-player slot / score_pilot / score_commander).


static func _result() -> MatchResult:
	var r: MatchResult = MatchResult.new()
	r.winner_team = 1
	r.tick = 54321
	r.structure_value = PackedInt32Array([2500, 4100, 0, 0, 0, 0, 0, 0])
	for s: int in [0, 2]:
		var p: PlayerResult = PlayerResult.new()
		p.slot = s
		p.score_pilot = 100000 + s
		p.score_commander = 200000 + s
		p.kills = 11 + s
		p.deaths = 12 + s
		p.structures_built = 13 + s
		p.structures_destroyed = 14 + s
		p.manual_landings = 15 + s
		p.sorties = 16 + s
		p.ore_mined = 70000 + s
		p.ore_spent = 80000 + s
		p.ice_delivered = 90000 + s
		p.pilot_time_s = PackedInt32Array([21 + s, 22, 23, 24, 25])
		p.medals = PackedByteArray([1, 0, 1])
		r.players.append(p)
	return r


func test_every_field_round_trips() -> void:
	var r: MatchResult = _result()
	var h: PackedByteArray = MatchEndMsg.result_hash("m", r)
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = MatchEndMsg.encode(r, Protocol.MatchEndReason.SURRENDER, 2, h)
	assert_int(b.get_u8()).is_equal(Protocol.MATCH_END)
	assert_int(b.get_u8()).is_equal(1)
	assert_int(b.get_u8()).is_equal(Protocol.MatchEndReason.SURRENDER)
	assert_int(b.get_u32()).is_equal(54321)
	assert_array(Array(b.get_data(32)[1] as PackedByteArray)).is_equal(Array(h))
	assert_int(b.get_u8()).is_equal(2)
	assert_int(b.get_u32()).is_equal(2500)
	assert_int(b.get_u32()).is_equal(4100)
	assert_int(b.get_u8()).is_equal(2)
	for s: int in [0, 2]:
		assert_int(b.get_u8()).is_equal(s)
		assert_int(b.get_u32()).is_equal(100000 + s)
		assert_int(b.get_u32()).is_equal(200000 + s)
		for base: int in [11, 12, 13, 14, 15, 16]:
			assert_int(b.get_u16()).is_equal(base + s)
		for base: int in [70000, 80000, 90000]:
			assert_int(b.get_u32()).is_equal(base + s)
		for want: int in [21 + s, 22, 23, 24, 25]:
			assert_int(b.get_u16()).is_equal(want)
		assert_int(b.get_u8()).is_equal(3)
		assert_array(Array(b.get_data(3)[1] as PackedByteArray)).contains_exactly([1, 0, 1])
	assert_int(b.get_available_bytes()).is_equal(0)


func test_eight_players_with_long_medal_lists_fit_the_limit() -> void:
	var r: MatchResult = _result()
	r.players.clear()
	for s: int in 8:
		var p: PlayerResult = PlayerResult.new()
		p.slot = s
		p.medals = PackedByteArray()
		var _r: int = p.medals.resize(200)
		r.players.append(p)
	var bytes: PackedByteArray = MatchEndMsg.encode(r, 0, 8, PackedByteArray())
	assert_int(bytes.size()).is_less_equal(Protocol.max_bytes(Protocol.MATCH_END))


func test_the_hash_covers_match_id_tick_winner_and_the_scores() -> void:
	var base: PackedByteArray = MatchEndMsg.result_hash("m", _result())
	assert_int(base.size()).is_equal(32)
	assert_array(Array(MatchEndMsg.result_hash("m", _result()))).is_equal(Array(base))
	assert_bool(MatchEndMsg.result_hash("n", _result()) == base).is_false()
	for change: int in 4:
		var r: MatchResult = _result()
		match change:
			0: r.tick += 1
			1: r.winner_team = -1
			2: r.players[1].score_pilot += 1
			3: r.players[0].score_commander += 1
		assert_bool(MatchEndMsg.result_hash("m", r) == base).override_failure_message(str(change)).is_false()
	var other: MatchResult = _result()
	other.players[0].kills += 1
	assert_array(Array(MatchEndMsg.result_hash("m", other))).is_equal(Array(base))
