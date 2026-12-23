extends GdUnitTestSuite
## NET-18 PossessCodec (04 s2.3 rows 0x89 POSSESS_ACK 60 B, 0x8A RELEASED 13 B, 0x83 COMMAND_RESULT 5 B): layouts and sizes
## against the catalogue, round trips of every field, the malformed table, the u16 epoch order across the wrap, and the
## N5 fuzz sweep: 100,000 mutations per message id, never an error; an accepted message re-encodes to the identical
## bytes, a rejected one writes nothing.


func _ack() -> PossessAck:
	var a: PossessAck = PossessAck.new()
	a.entity = 0x00120034
	a.epoch = 0xFFFE
	a.tick = 0x01020304
	a.p = Vector3(6012.25, -3.5, 17.125)
	a.v = Vector3(-110.5, 0.25, 33.0)
	a.rot = Quaternion(Vector3(0.3, 0.9, -0.2).normalized(), 1.1)
	a.fuel_s = 400
	a.ammo = 1200
	a.bombs = 4
	a.rockets = 12
	a.hp = 65535
	a.saved_order_kind = 3
	return a


func _same(a: PossessAck, b: PossessAck) -> bool:
	return a.entity == b.entity and a.epoch == b.epoch and a.tick == b.tick and a.p == b.p and a.v == b.v \
			and a.rot.is_equal_approx(b.rot) and a.fuel_s == b.fuel_s and a.ammo == b.ammo and a.bombs == b.bombs \
			and a.rockets == b.rockets and a.hp == b.hp and a.saved_order_kind == b.saved_order_kind


func test_sizes_match_the_catalogue() -> void:
	assert_int(PossessCodec.encode_ack(_ack()).size()).is_equal(Protocol.max_bytes(Protocol.POSSESS_ACK))
	assert_int(PossessCodec.ACK_BYTES).is_equal(60)
	assert_int(PossessCodec.encode_released(5, 1, 2, 0, 255).size()).is_equal(Protocol.max_bytes(Protocol.RELEASED))
	assert_int(PossessCodec.encode_result(1, 0, 0).size()).is_equal(Protocol.max_bytes(Protocol.COMMAND_RESULT))
	assert_int(Protocol.channel_of(Protocol.POSSESS_ACK)).is_equal(Protocol.CH_EVENTS)
	assert_int(Protocol.channel_of(Protocol.RELEASED)).is_equal(Protocol.CH_EVENTS)


func test_ack_round_trips_every_field_and_offsets() -> void:
	var a: PossessAck = _ack()
	var b: PackedByteArray = PossessCodec.encode_ack(a)
	assert_int(b[0]).is_equal(Protocol.POSSESS_ACK)
	assert_int(b.decode_u32(1)).is_equal(a.entity)
	assert_int(b.decode_u16(5)).is_equal(a.epoch)
	assert_int(b.decode_u32(7)).is_equal(a.tick)
	assert_float(b.decode_float(11)).is_equal(6012.25)
	assert_float(b.decode_float(23)).is_equal(-110.5)
	assert_int(b.decode_u16(51)).is_equal(400)
	assert_int(b[59]).is_equal(3)
	var out: PossessAck = PossessAck.new()
	assert_bool(PossessCodec.decode_ack(b, out)).is_true()
	assert_bool(_same(a, out)).is_true()
	assert_that(PossessCodec.encode_ack(out)).is_equal(b)
	var c: PossessAck = PossessAck.new()
	c.copy_from(out)
	assert_bool(_same(c, a)).is_true()


func test_ack_malformed_writes_nothing() -> void:
	var good: PackedByteArray = PossessCodec.encode_ack(_ack())
	var bad: Array[PackedByteArray] = []
	bad.append(good.slice(0, 59))
	var long: PackedByteArray = good.duplicate()
	var _p: bool = long.push_back(0)
	bad.append(long)
	var zero: PackedByteArray = good.duplicate()
	zero.encode_u32(1, 0)
	bad.append(zero)
	var nan: PackedByteArray = good.duplicate()
	nan.encode_float(15, NAN)
	bad.append(nan)
	var inf: PackedByteArray = good.duplicate()
	inf.encode_float(27, INF)
	bad.append(inf)
	var quat: PackedByteArray = good.duplicate()
	quat.encode_float(47, 3.0)
	bad.append(quat)
	var wrong_id: PackedByteArray = good.duplicate()
	wrong_id[0] = Protocol.RELEASED
	bad.append(wrong_id)
	var out: PossessAck = PossessAck.new()
	for b: PackedByteArray in bad:
		assert_bool(PossessCodec.decode_ack(b, out)).is_false()
	assert_int(out.entity).is_equal(0)


func test_released_and_result_round_trip_and_ranges() -> void:
	var out: PackedInt64Array = PackedInt64Array()
	var b: PackedByteArray = PossessCodec.encode_released(0x7FFF0001, 65535, 99, Protocol.ReleaseReason.ADMIN, 7)
	assert_bool(PossessCodec.decode_released(b, out)).is_true()
	assert_that(out).is_equal(PackedInt64Array([0x7FFF0001, 65535, 99, Protocol.ReleaseReason.ADMIN, 7]))
	b[11] = Protocol.ReleaseReason.size()
	assert_bool(PossessCodec.decode_released(b, out)).is_false()
	b[11] = 0
	b[12] = 8
	assert_bool(PossessCodec.decode_released(b, out)).is_false()
	b[12] = Protocol.SLOT_NONE
	assert_bool(PossessCodec.decode_released(b, out)).is_true()
	var r: PackedByteArray = PossessCodec.encode_result(0xBEEF, Protocol.ResultCode.REJECTED_PLACEMENT, Protocol.BuildReject.SLOPE)
	assert_bool(PossessCodec.decode_result(r, out)).is_true()
	assert_that(out).is_equal(PackedInt64Array([0xBEEF, Protocol.ResultCode.REJECTED_PLACEMENT, Protocol.BuildReject.SLOPE]))
	assert_bool(PossessCodec.decode_result(PossessCodec.encode_result(1, Protocol.ResultCode.REJECTED_DEAD, 1), out)).is_false()
	assert_bool(PossessCodec.decode_result(PossessCodec.encode_result(1, Protocol.ResultCode.size(), 0), out)).is_false()


func test_epoch_order_survives_the_u16_wrap() -> void:
	assert_bool(PossessCodec.epoch_older(4, 5)).is_true()
	assert_bool(PossessCodec.epoch_older(5, 4)).is_false()
	assert_bool(PossessCodec.epoch_older(5, 5)).is_false()
	assert_bool(PossessCodec.epoch_older(65535, 0)).is_true()
	assert_bool(PossessCodec.epoch_older(0, 65535)).is_false()


func _fuzz(seeds: Array[PackedByteArray], seed_value: int, kind: int) -> int:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: PackedInt64Array = PackedInt64Array()
	var a: PossessAck = PossessAck.new()
	var accepted: int = 0
	for i: int in NetFuzz.MUTATIONS:
		var m: PackedByteArray = NetFuzz.mutate(rng, seeds[i % seeds.size()], 12)
		var ok: bool = false
		var again: PackedByteArray = PackedByteArray()
		if kind == Protocol.POSSESS_ACK:
			ok = PossessCodec.decode_ack(m, a)
			again = PossessCodec.encode_ack(a) if ok else again
		elif kind == Protocol.RELEASED:
			ok = PossessCodec.decode_released(m, out)
			again = PossessCodec.encode_released(out[0], out[1], out[2], out[3], out[4]) if ok else again
		else:
			ok = PossessCodec.decode_result(m, out)
			again = PossessCodec.encode_result(out[0], out[1], out[2]) if ok else again
		if ok:
			accepted += 1
			if again != m:
				fail("id 0x%x mutation %d accepted but does not re-encode" % [kind, i])
				return -1
	return accepted


func test_fuzz_possess_ack_100000() -> void:
	var b: PossessAck = _ack()
	b.rot = Quaternion.IDENTITY
	var seeds: Array[PackedByteArray] = [PossessCodec.encode_ack(_ack()), PossessCodec.encode_ack(b)]
	assert_int(_fuzz(seeds, 181, Protocol.POSSESS_ACK)).is_greater(0)


func test_fuzz_released_100000() -> void:
	var seeds: Array[PackedByteArray] = [PossessCodec.encode_released(77, 3, 1000, Protocol.ReleaseReason.DEATH, 255),
			PossessCodec.encode_released(1, 0, 5, Protocol.ReleaseReason.HANDOVER, 2)]
	assert_int(_fuzz(seeds, 182, Protocol.RELEASED)).is_greater(0)


func test_fuzz_command_result_100000() -> void:
	var seeds: Array[PackedByteArray] = [PossessCodec.encode_result(7, Protocol.ResultCode.ACCEPTED, 0),
			PossessCodec.encode_result(9, Protocol.ResultCode.REJECTED_PLACEMENT, Protocol.BuildReject.NODE)]
	assert_int(_fuzz(seeds, 183, Protocol.COMMAND_RESULT)).is_greater(0)
