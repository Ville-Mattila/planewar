extends GdUnitTestSuite
## NET-26, R0 B.42 A-202 / A-203: DelayedTransport alone. It holds every message but four for the delay, paces above its
## cap (no shots over 75 %, an even stride over the cap, a pause over twice the cap), never drops anything else, and counts
## the bytes its client has not acknowledged.

const DELAY: int = 300
const CAP: int = 100000


static func _msg(id: int, size: int, tick: int = 0) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray([id])
	var _r: int = b.resize(size)
	if size >= 5:
		b.encode_u32(1, tick)
	return b


static func _transport(probe: DelayedProbe, cap: int = CAP) -> DelayedTransport:
	return DelayedTransport.new(probe, DELAY, cap)


func test_the_delay_buffer_holds_every_server_message_but_the_four_immediate_ones() -> void:
	var inner: DelayedProbe = DelayedProbe.new()
	var d: DelayedTransport = _transport(inner)
	var held: int = 0
	for id: int in 256:
		if not Protocol.is_known(id) or Protocol.is_client_to_server(id):
			continue
		var before: int = inner.sent.size()
		d.send(1, Protocol.CH_CONTROL, _msg(id, 8), true)
		var now: bool = DelayedTransport.IMMEDIATE.has(id)
		assert_int(inner.sent.size()).is_equal(before + int(now))
		held += int(not now)
	assert_int(d.held()).is_equal(held)
	assert_array(Array(DelayedTransport.IMMEDIATE)).contains_exactly(
			[Protocol.WELCOME, Protocol.REFUSE, Protocol.ADMIN_NOTICE, Protocol.PONG])
	var sent: int = inner.sent.size()
	for _i: int in DELAY - 1:
		d.advance()
	assert_int(inner.sent.size()).is_equal(sent)
	d.advance()
	assert_int(inner.sent.size()).is_equal(sent + held)
	assert_int(d.buffered_bytes).is_equal(0)


func test_a_snapshot_is_released_on_the_reliable_events_channel_in_send_order() -> void:
	var inner: DelayedProbe = DelayedProbe.new()
	var d: DelayedTransport = _transport(inner)
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.ENTITY_META, 20), true)
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.SNAPSHOT, 100, 7), false)
	for _i: int in DELAY:
		d.advance()
	assert_array(Array(inner.sent[0])).contains_exactly([Protocol.ENTITY_META, Protocol.CH_EVENTS, 1])
	assert_array(Array(inner.sent[1])).contains_exactly([Protocol.SNAPSHOT, Protocol.CH_EVENTS, 1])


func test_above_three_quarters_of_the_cap_no_shots_are_kept() -> void:
	var d: DelayedTransport = _transport(DelayedProbe.new())
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 75000), true)
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.PROJECTILE_BATCH, 100), false)
	assert_int(d.held()).is_equal(2)
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.PROJECTILE_BATCH, 100), false)
	assert_int(d.held()).is_equal(2)
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 100), true)          # everything else is kept
	assert_int(d.held()).is_equal(3)


func test_shots_come_back_only_under_half_the_cap() -> void:
	var d: DelayedTransport = _transport(DelayedProbe.new())
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 30000), true)
	d.advance()
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 50000), true)        # 80 %
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.PROJECTILE_BATCH, 100), false)
	assert_int(d.held()).is_equal(2)
	for _i: int in DELAY - 1:
		d.advance()                                                           # the first 30 kB leave: 50 %
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.PROJECTILE_BATCH, 100), false)
	assert_int(d.held()).is_equal(1)
	d.advance()                                                               # empty: under 50 %
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.PROJECTILE_BATCH, 100), false)
	assert_int(d.held()).is_equal(1)


func test_above_the_cap_snapshots_are_due_on_an_even_stride() -> void:
	var d: DelayedTransport = _transport(DelayedProbe.new())
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, CAP + 1000), true)
	for _i: int in DelayedTransport.STRIDE_PERIOD - 1:
		d.advance()
		assert_bool(d.snapshot_due()).is_true()                                # the stride changes on the period only
	var due: PackedInt32Array = PackedInt32Array()
	for _i: int in DelayedTransport.STRIDE_PERIOD * 4:
		d.advance()
		if d.snapshot_due():
			due.append(d.tick)
	assert_int(d.stride).is_equal(DelayedTransport.MIN_STRIDE)
	for i: int in range(1, due.size()):
		assert_int(due[i] - due[i - 1]).is_equal(2)


func test_past_twice_the_cap_snapshots_pause_and_resume_under_the_cap() -> void:
	var d: DelayedTransport = _transport(DelayedProbe.new())
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, CAP * 2 + 1), true)
	d.advance()
	assert_bool(d.paused).is_true()
	assert_bool(d.snapshot_due()).is_false()
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 50), true)           # nothing reliable is dropped
	assert_int(d.held()).is_equal(2)
	assert_bool(d.take_resume()).is_false()
	for _i: int in DELAY:
		d.advance()
	assert_bool(d.paused).is_false()
	assert_bool(d.take_resume()).is_true()
	assert_bool(d.take_resume()).is_false()


func test_unacked_bytes_count_what_left_since_the_last_acknowledged_snapshot() -> void:
	var d: DelayedTransport = _transport(DelayedProbe.new())
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 1000), true)
	for _i: int in DELAY:
		d.advance()
	assert_int(d.unacked_bytes()).is_equal(0)                                # no snapshot yet: nothing to ack
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.SNAPSHOT, 100, 10), false)
	d.send(1, Protocol.CH_EVENTS, _msg(Protocol.EVENTS, 200), true)
	d.send(1, Protocol.CH_SNAPSHOT, _msg(Protocol.SNAPSHOT, 100, 11), false)
	for _i: int in DELAY:
		d.advance()
	assert_int(d.unacked_bytes()).is_equal(1400)
	d.ack(10)
	assert_int(d.unacked_bytes()).is_equal(300)
	d.ack(11)
	assert_int(d.unacked_bytes()).is_equal(0)
