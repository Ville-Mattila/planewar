extends GdUnitTestSuite
## NET-13: WebSocketTransport over a real ws:// loopback socket: connect, channel-byte framing, keep-alive and rtt,
## timing: runaway guards only (R0 B.17 A-97)
## the 60 s / 15 s silence policy (virtual time offset), the congestion flag with a stalled receiver, close events.

var _server: WebSocketTransport = null
var _client: WebSocketTransport = null
var _s_events: Array[String] = []
var _c_events: Array[String] = []
var _s_rx: Array[Vector2i] = []        # (channel, first byte)
var _c_rx: Array[Vector2i] = []
var _s_conn: int = 0
var _port: int = 0


func before_test() -> void:
	_s_events.clear()
	_c_events.clear()
	_s_rx.clear()
	_c_rx.clear()
	_s_conn = 0


func after_test() -> void:
	if _client != null:
		_client.shutdown()
	if _server != null:
		_server.shutdown()
	_client = null
	_server = null


func _open() -> void:
	var port: int = 20000 + (randi() % 20000)
	_port = port
	_server = WebSocketTransport.new()
	assert_int(_server.listen(port)).is_equal(OK)
	_server.connected.connect(func(c: int) -> void:
		_s_conn = c
		_s_events.append("connected"))
	_server.disconnected.connect(func(_c: int, r: int) -> void: _s_events.append("disc%d" % r))
	_server.packet.connect(func(_c: int, ch: int, b: PackedByteArray) -> void: _s_rx.append(Vector2i(ch, b[0] if b.size() > 0 else -1)))
	_client = WebSocketTransport.new()
	assert_int(_client.connect_to_url("ws://127.0.0.1:%d" % port)).is_equal(OK)
	_client.connected.connect(func(_c: int) -> void: _c_events.append("connected"))
	_client.disconnected.connect(func(_c: int, r: int) -> void: _c_events.append("disc%d" % r))
	_client.packet.connect(func(_c: int, ch: int, b: PackedByteArray) -> void: _c_rx.append(Vector2i(ch, b[0] if b.size() > 0 else -1)))
	assert_bool(_pump(func() -> bool: return _s_events.has("connected") and _c_events.has("connected"))).is_true()


func _pump(done: Callable, max_ms: int = 5000) -> bool:
	var t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < max_ms:
		_server.poll()
		_client.poll()
		if done.call():
			return true
		OS.delay_msec(2)
	return false


func test_kind_and_connect() -> void:
	_open()
	assert_str(String(_server.kind())).is_equal("ws")
	assert_str(WebSocketTransport.DEFAULT_BIND).is_equal("127.0.0.1")
	assert_int(_s_conn).is_equal(1)
	assert_int(_server.connection_count()).is_equal(1)
	assert_int(_client.platform_hint(WebSocketTransport.CLIENT_CONN)).is_equal(Protocol.Platform.LINUX)
	assert_int(_server.platform_hint(_s_conn)).is_equal(Protocol.Platform.WEB)


func test_channel_byte_framing_both_ways() -> void:
	_open()
	for ch: int in Protocol.CHANNEL_COUNT:
		_client.send(WebSocketTransport.CLIENT_CONN, ch, PackedByteArray([ch + 10, 1, 2]), true)
		_server.send(_s_conn, ch, PackedByteArray([ch + 50]), false)
	assert_bool(_pump(func() -> bool: return _s_rx.size() >= 4 and _c_rx.size() >= 4)).is_true()
	for ch: int in Protocol.CHANNEL_COUNT:
		assert_that(_s_rx[ch]).is_equal(Vector2i(ch, ch + 10))
		assert_that(_c_rx[ch]).is_equal(Vector2i(ch, ch + 50))
	var st: TransportStats = _server.stats(_s_conn)
	assert_int(st.packets_in).is_equal(4)
	assert_int(st.bytes_in).is_equal(12)
	assert_int(_server.stats(_s_conn).packets_in).is_equal(0)


func test_invalid_channel_and_empty_payload() -> void:
	_open()
	_client.send(WebSocketTransport.CLIENT_CONN, 9, PackedByteArray([1]), true)
	_client.send(WebSocketTransport.CLIENT_CONN, 2, PackedByteArray(), true)
	_client.send(WebSocketTransport.CLIENT_CONN, 1, PackedByteArray([7]), true)
	assert_bool(_pump(func() -> bool: return _s_rx.size() >= 2)).is_true()
	assert_that(_s_rx[0]).is_equal(Vector2i(2, -1))
	assert_that(_s_rx[1]).is_equal(Vector2i(1, 7))


func test_large_reliable_message_is_one_packet() -> void:
	_open()
	var big: PackedByteArray = PackedByteArray()
	var _r: int = big.resize(Protocol.MAX_RELIABLE_BYTES)
	big.fill(3)
	_server.send(_s_conn, Protocol.CH_CONTROL, big, true)
	assert_bool(_pump(func() -> bool: return _c_rx.size() == 1)).is_true()
	assert_int(_client.stats(WebSocketTransport.CLIENT_CONN).bytes_in).is_equal(Protocol.MAX_RELIABLE_BYTES)


func test_keepalive_ping_pong_sets_rtt_and_is_not_delivered() -> void:
	_open()
	_client.time_offset_ms += WebSocketTransport.KEEPALIVE_INTERVAL_MS + 1
	_client.poll()                                  # sends the ping, stamped now
	_client.time_offset_ms += 50                    # the pong "takes" 50 ms of virtual time
	var ok: bool = _pump(func() -> bool: return _client.rtt_ms(WebSocketTransport.CLIENT_CONN) > 0)
	assert_bool(ok).is_true()
	assert_int(_client.rtt_ms(WebSocketTransport.CLIENT_CONN)).is_between(50, 500)
	assert_int(_s_rx.size()).is_equal(0)
	assert_int(_c_rx.size()).is_equal(0)
	assert_int(_server.stats(_s_conn).packets_in).is_equal(0)


func test_silence_timeout_web_60s_native_15s() -> void:
	_open()
	_server.set_platform_hint(_s_conn, Protocol.Platform.LINUX)
	_server.time_offset_ms += 14000
	_server.poll()
	assert_array(_s_events).is_equal(["connected"])
	_server.time_offset_ms += 2000
	_server.poll()
	assert_array(_s_events).is_equal(["connected", "disc%d" % Transport.DisconnectReason.TIMEOUT])
	assert_int(_server.connection_count()).is_equal(0)
	# a web peer survives 59 s and times out after 60 s
	_server.shutdown()
	_client.shutdown()
	_s_events.clear()
	_c_events.clear()
	_open()
	_server.time_offset_ms += 59000
	_server.poll()
	assert_array(_s_events).is_equal(["connected"])
	_server.time_offset_ms += 2000
	_server.poll()
	assert_array(_s_events).is_equal(["connected", "disc%d" % Transport.DisconnectReason.TIMEOUT])


func test_any_traffic_resets_the_silence_timer() -> void:
	_open()
	_server.set_platform_hint(_s_conn, Protocol.Platform.LINUX)
	_server.time_offset_ms += 14000
	_client.send(WebSocketTransport.CLIENT_CONN, 0, PackedByteArray([1]), true)
	assert_bool(_pump(func() -> bool: return _s_rx.size() == 1)).is_true()
	_server.time_offset_ms += 14000
	_server.poll()
	assert_array(_s_events).is_equal(["connected"])


func test_stalled_receiver_flips_congestion_flag() -> void:
	_open()
	var flips: Array[bool] = []
	_server.congestion_changed.connect(func(_c: int, on: bool) -> void: flips.append(on))
	var payload: PackedByteArray = PackedByteArray()
	var _r: int = payload.resize(1200)
	var sent: int = 0
	# the client stops polling: nothing reads the socket, so the backlog grows
	while not _server.is_congested(_s_conn) and sent < 20000:
		_server.send(_s_conn, Protocol.CH_SNAPSHOT, payload, false)
		_server.poll()
		sent += 1
		if sent % 50 == 0:
			OS.delay_msec(1)
	assert_bool(_server.is_congested(_s_conn)).is_true()
	assert_array(flips).is_equal([true])
	# the receiver wakes up and drains: the flag clears
	assert_bool(_pump(func() -> bool: return not _server.is_congested(_s_conn), 15000)).is_true()
	assert_array(flips).is_equal([true, false])


func test_local_close_and_remote_close_events() -> void:
	_open()
	_client.close(WebSocketTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(_pump(func() -> bool: return _s_events.size() == 2 and _c_events.size() == 2)).is_true()
	assert_str(_c_events[1]).is_equal("disc%d" % Transport.DisconnectReason.LOCAL_CLOSE)
	assert_str(_s_events[1]).is_equal("disc%d" % Transport.DisconnectReason.REMOTE_CLOSE)
	assert_int(_server.connection_count()).is_equal(0)


func test_server_close_reaches_client() -> void:
	_open()
	_server.close(_s_conn, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(_pump(func() -> bool: return _c_events.size() == 2)).is_true()
	assert_str(_c_events[1]).is_equal("disc%d" % Transport.DisconnectReason.REMOTE_CLOSE)
	assert_str(_s_events[1]).is_equal("disc%d" % Transport.DisconnectReason.LOCAL_CLOSE)


func test_connect_failure_reports_error() -> void:
	_client = WebSocketTransport.new()
	assert_int(_client.connect_to_url("ws://127.0.0.1:1")).is_equal(OK)
	_client.disconnected.connect(func(_c: int, r: int) -> void: _c_events.append("disc%d" % r))
	var t0: int = Time.get_ticks_msec()
	while _c_events.is_empty() and Time.get_ticks_msec() - t0 < 8000:
		_client.poll()
		OS.delay_msec(5)
	assert_array(_c_events).is_equal(["disc%d" % Transport.DisconnectReason.ERROR])


func test_two_clients_get_distinct_conns() -> void:
	_open()
	var second: WebSocketTransport = WebSocketTransport.new()
	assert_int(second.connect_to_url("ws://127.0.0.1:%d" % _port)).is_equal(OK)
	var t0: int = Time.get_ticks_msec()
	while _server.connection_count() < 2 and Time.get_ticks_msec() - t0 < 5000:
		_server.poll()
		second.poll()
		OS.delay_msec(2)
	assert_int(_server.connection_count()).is_equal(2)
	second.shutdown()


func test_fuzz_feed_frame_never_throws() -> void:
	_open()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 1313
	var seeds: Array[PackedByteArray] = [
		PackedByteArray([0, 1, 2, 3]), PackedByteArray([3]),
		PackedByteArray([WebSocketTransport.KEEPALIVE_CHANNEL, 0, 1, 0, 0, 0]),
		PackedByteArray([WebSocketTransport.KEEPALIVE_CHANNEL, 1, 9, 9, 9, 9]),
	]
	for s: PackedByteArray in seeds:
		_client.feed_frame(WebSocketTransport.CLIENT_CONN, s)
	for i: int in NetFuzz.MUTATIONS:
		_client.feed_frame(WebSocketTransport.CLIENT_CONN, NetFuzz.mutate(rng, seeds[i % seeds.size()], 6))
	assert_int(_c_rx.size()).is_greater(0)           # well-formed seeds were delivered, not ignored
	assert_int(_client.connection_count()).is_equal(1)
	assert_int(_client.rtt_ms(WebSocketTransport.CLIENT_CONN)).is_greater_equal(0)


func test_conn_allocator_supplies_session_wide_ids() -> void:
	var counter: Array[int] = [100]
	var port: int = 20000 + (randi() % 20000)
	_server = WebSocketTransport.new()
	_server.conn_allocator = func() -> int:
		counter[0] += 1
		return counter[0]
	assert_int(_server.listen(port)).is_equal(OK)
	_server.connected.connect(func(c: int) -> void: _s_events.append("connected:%d" % c))
	_client = WebSocketTransport.new()
	_client.conn_allocator = func() -> int:
		counter[0] += 1
		return counter[0]
	assert_int(_client.connect_to_url("ws://127.0.0.1:%d" % port)).is_equal(OK)
	var c_conn: Array[int] = [0]
	_client.connected.connect(func(c: int) -> void: c_conn[0] = c)
	assert_bool(_pump(func() -> bool: return _s_events.size() == 1 and c_conn[0] != 0)).is_true()
	var ids: Array[int] = [c_conn[0], int(_s_events[0].split(":")[1])]
	ids.sort()
	assert_array(ids).is_equal([101, 102])


func test_ping_every_10s_on_a_busy_link_updates_rtt() -> void:
	_open()
	var payload: PackedByteArray = PackedByteArray([1, 2, 3])
	for i: int in 110:                              # 11 s of virtual time, the server sends on every step
		_server.time_offset_ms += 100
		_server.send(_s_conn, Protocol.CH_SNAPSHOT, payload, false)
		_server.poll()
		_client.poll()
		OS.delay_msec(2)
	_server.poll()
	assert_int(_server.rtt_ms(_s_conn)).is_between(1, 1000)


func test_unsolicited_or_mismatched_pong_is_ignored() -> void:
	_open()
	var pong: PackedByteArray = PackedByteArray([WebSocketTransport.KEEPALIVE_CHANNEL, 1, 0, 0, 0, 0])
	pong.encode_u32(2, 7)
	_server.feed_frame(_s_conn, pong)               # nothing outstanding
	assert_int(_server.rtt_ms(_s_conn)).is_equal(0)
	_server.time_offset_ms += WebSocketTransport.KEEPALIVE_INTERVAL_MS + 1
	_server.poll()                                  # ping outstanding now, with its own stamp
	_server.feed_frame(_s_conn, pong)               # wrong stamp
	assert_int(_server.rtt_ms(_s_conn)).is_equal(0)


func test_refused_reliable_frame_closes_with_error_never_a_silent_gap() -> void:
	_open()
	var payload: PackedByteArray = PackedByteArray()
	var _r: int = payload.resize(60000)
	var sent: int = 0
	# the client stops polling; the server keeps sending on reliable CH_EVENTS until the outbound buffer refuses
	while _server.connection_count() > 0 and sent < 5000:
		payload.encode_u32(0, sent)
		_server.send(_s_conn, Protocol.CH_EVENTS, payload, true)
		_server.poll()
		sent += 1
		_server.feed_frame(_s_conn, PackedByteArray([Protocol.CH_SNAPSHOT]))   # the stalled client is still alive: no TIMEOUT
	assert_int(_server.connection_count()).is_equal(0)
	_server.poll()
	assert_array(_s_events).is_equal(["connected", "disc%d" % Transport.DisconnectReason.ERROR])
	# frames sent after the failure are no-ops: the conn is gone, nothing can be delivered out of order
	_server.send(_s_conn, Protocol.CH_EVENTS, payload, true)
	assert_int(_server.connection_count()).is_equal(0)


func test_many_small_reliable_frames_close_with_error_never_a_silent_gap() -> void:
	_open()
	var big: PackedByteArray = PackedByteArray()
	var _r: int = big.resize(60000)
	var small: PackedByteArray = PackedByteArray([1, 2])
	var sent: int = 0
	# fill the kernel socket with large frames while the client does not poll, then send tiny CH_EVENTS frames
	while _server.connection_count() > 0 and sent < 400:
		_server.send(_s_conn, Protocol.CH_SNAPSHOT, big, false)
		_server.poll()
		_server.feed_frame(_s_conn, PackedByteArray([Protocol.CH_SNAPSHOT]))
		sent += 1
	var small_sent: int = 0
	while _server.connection_count() > 0 and small_sent < 100000:
		_server.send(_s_conn, Protocol.CH_EVENTS, small, true)
		_server.poll()
		_server.feed_frame(_s_conn, PackedByteArray([Protocol.CH_SNAPSHOT]))
		small_sent += 1
	assert_int(_server.connection_count()).is_equal(0)
	assert_array(_s_events).is_equal(["connected", "disc%d" % Transport.DisconnectReason.ERROR])
