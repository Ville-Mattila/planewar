extends GdUnitTestSuite
## NET-39 TEAM_DETAIL (0x92) and PLAYER_STATUS (0x8D) codecs (04 s2.3, s3.7): entry layout, split above 1,200 B with FULL
## on the first message only, the malformed table and the N5 fuzz sweeps (100,000 mutations per message id; a rejected
## message writes nothing, an accepted one re-encodes to the same bytes).


static func _b(a: Array) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	for v: int in a:
		var _r: bool = out.push_back(v)
	return out


## A message with one row of every section.
static func _sample() -> TeamDetailWire:
	var w: TeamDetailWire = TeamDetailWire.new()
	w.tick = 77
	w.add(TeamDetailWire.FACTORIES, _b([4, 0, 2, 0, 1, 3, 1, 1, 255, 128, 1, 2, 0, 1, 5, 2, 0, 7]))
	w.add(TeamDetailWire.ORDERS, _b([9, 0, 0, 255, 0, 1, 0xFF, 0xFF, 5, 0, 1, 2, 3, 4, 5, 6]))
	w.add(TeamDetailWire.ORDERS, _b([10, 0, 255, 0, 255, 0, 0xFF, 0xFF]))
	w.add(TeamDetailWire.PADS, _b([3, 0, 9, 0, 2, 10, 0, 11, 0]))
	w.add(TeamDetailWire.SUPPLY, _b([5, 0, 102, 1]))
	w.add(TeamDetailWire.FIELDS, _b([1, 0, 200]))
	w.add(TeamDetailWire.PLAYERS, _b([1, 4, 3, 2, 0, 5, 0, 0, 0, 0x20, 0x03]))
	return w


func _flat(w: TeamDetailWire) -> Array:
	var out: Array = []
	for s: int in TeamDetailWire.SECTIONS:
		for k: int in w.count(s):
			out.append([s, Array(w.entry(s, k))])
	return out


func test_layout_and_round_trip_of_every_section() -> void:
	var w: TeamDetailWire = _sample()
	var msgs: Array[PackedByteArray] = TeamDetailCodec.encode(w)
	assert_int(msgs.size()).is_equal(1)
	var m: PackedByteArray = msgs[0]
	assert_array(Array(m.slice(0, 6))).is_equal([0x92, 77, 0, 0, 0, 0])
	assert_int(m[6]).is_equal(1)                          # one factory
	assert_int(Protocol.channel_of(Protocol.TEAM_DETAIL)).is_equal(Protocol.CH_EVENTS)
	var got: TeamDetailWire = TeamDetailWire.new()
	assert_bool(TeamDetailCodec.decode(m, got)).is_true()
	assert_int(got.tick).is_equal(77)
	assert_bool(got.full).is_false()
	assert_array(_flat(got)).is_equal(_flat(w))
	w.full = true
	assert_int(TeamDetailCodec.encode(w)[0][5]).is_equal(Protocol.TEAM_DETAIL_FULL)


func test_an_empty_delta_is_no_message_and_an_empty_full_is_one() -> void:
	var w: TeamDetailWire = TeamDetailWire.new()
	w.tick = 3
	assert_int(TeamDetailCodec.encode(w).size()).is_equal(0)
	w.full = true
	var m: Array[PackedByteArray] = TeamDetailCodec.encode(w)
	assert_int(m.size()).is_equal(1)
	assert_int(m[0].size()).is_equal(12)
	assert_bool(TeamDetailCodec.decode(m[0], TeamDetailWire.new())).is_true()


func test_a_change_set_above_1200_bytes_splits_with_full_on_the_first_only() -> void:
	var w: TeamDetailWire = TeamDetailWire.new()
	w.tick = 5
	w.full = true
	for i: int in 600:
		w.add(TeamDetailWire.ORDERS, _b([i & 0xFF, i >> 8, 0, 255, 0, 0, 0xFF, 0xFF]))
	for i: int in 40:
		w.add(TeamDetailWire.SUPPLY, _b([i, 0, i, 0]))
	var msgs: Array[PackedByteArray] = TeamDetailCodec.encode(w)
	assert_int(msgs.size()).is_greater_equal(3)
	var all: Array = []
	for k: int in msgs.size():
		assert_int(msgs[k].size()).is_less_equal(Protocol.MAX_UNRELIABLE_BYTES)
		var got: TeamDetailWire = TeamDetailWire.new()
		assert_bool(TeamDetailCodec.decode(msgs[k], got)).is_true()
		assert_bool(got.full).is_equal(k == 0)
		assert_int(got.tick).is_equal(5)
		all.append_array(_flat(got))
	assert_array(all).is_equal(_flat(w))


func test_malformed_messages_are_rejected_and_write_nothing() -> void:
	var good: PackedByteArray = TeamDetailCodec.encode(_sample())[0]
	var out: TeamDetailWire = TeamDetailWire.new()
	out.tick = 1234
	var bad: Array[PackedByteArray] = [PackedByteArray(), good.slice(0, 11), good.slice(0, good.size() - 1)]
	var extra: PackedByteArray = good.duplicate()
	var _a: bool = extra.push_back(0)
	bad.append(extra)
	for at_value: Array in [[0, 0x91], [1, 0], [5, 2], [8, 0x06], [8, 0x80], [9, 6], [6, 200]]:
		var b: PackedByteArray = good.duplicate()
		b[at_value[0]] = at_value[1]
		if at_value[0] == 1:
			b.encode_u32(1, 0)
		bad.append(b)
	for k: int in bad.size():
		assert_bool(TeamDetailCodec.decode(bad[k], out)).override_failure_message("case %d" % k).is_false()
	assert_int(out.tick).is_equal(1234)
	assert_int(out.count(TeamDetailWire.ORDERS)).is_equal(0)


func test_fuzz_100k_team_detail_mutations_never_error_and_stay_canonical() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 92
	var src: PackedByteArray = TeamDetailCodec.encode(_sample())[0]
	var out: TeamDetailWire = TeamDetailWire.new()
	var accepted: int = 0
	var broken: int = 0
	for _i: int in NetFuzz.MUTATIONS:
		var b: PackedByteArray = NetFuzz.mutate(rng, src, 12)
		out.tick = -1
		if TeamDetailCodec.decode(b, out):
			accepted += 1
			var again: Array[PackedByteArray] = TeamDetailCodec.encode(out)
			if again.is_empty():
				broken += 0 if _flat(out).is_empty() and not out.full else 1
			elif again.size() != 1 or again[0] != b:
				broken += 1
		elif out.tick != -1:
			broken += 1
	assert_int(broken).is_equal(0)
	assert_int(accepted).is_greater(1000)


func test_player_status_round_trip_and_fuzz() -> void:
	var out: PackedInt32Array = PackedInt32Array()
	var src: PackedByteArray = PlayerStatusCodec.encode(3, Protocol.PlayerStatus.DISCONNECTED_GRACE, 900, 3)
	assert_int(src.size()).is_equal(Protocol.max_bytes(Protocol.PLAYER_STATUS))
	assert_bool(PlayerStatusCodec.decode(src, out)).is_true()
	assert_array(Array(out)).is_equal([3, 1, 900, 3])
	assert_int(PlayerStatusCodec.encode(8, 0, 0, 0).size()).is_equal(0)
	assert_int(PlayerStatusCodec.encode(0, 6, 0, 0).size()).is_equal(0)
	assert_int(PlayerStatusCodec.encode(0, 0, 0, 8).size()).is_equal(0)
	var all: PackedInt32Array = PackedInt32Array()
	assert_bool(PlayerStatusCodec.decode(PlayerStatusCodec.encode(2, 0, 0, 7), all)).is_true()
	assert_int(all[3]).is_equal(Protocol.PSTATUS_AUTO_ECONOMY | Protocol.PSTATUS_ADJUTANT_ON | Protocol.PSTATUS_TEAM_OUT)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 141
	var broken: int = 0
	for _i: int in NetFuzz.MUTATIONS:
		var b: PackedByteArray = NetFuzz.mutate(rng, src, 2)
		if PlayerStatusCodec.decode(b, out) and PlayerStatusCodec.encode(out[0], out[1], out[2], out[3]) != b:
			broken += 1
	assert_int(broken).is_equal(0)
