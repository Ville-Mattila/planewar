extends GdUnitTestSuite
## NET-12: ENetTransport over real UDP loopback: two clients connect, the four channels map to the right ENet modes
## and deliver on the right channel, disconnect reasons (REMOTE_CLOSE, LOCAL_CLOSE, TIMEOUT, ERROR), conn-id mapping,
## stats. Both ends live in this process and are polled alternately (no threads).
## timing: runaway guards only (R0 B.17 A-97)

const HOST: String = "127.0.0.1"
const WAIT_MS: int = 6000

var _all: Array[ENetTransport] = []
var _log: Dictionary[ENetTransport, Array] = {}     # transport -> Array[String] of "kind:conn:arg"
var _rx: Dictionary[ENetTransport, Array] = {}      # transport -> Array[Vector3i] (conn, channel, first u32)


func after_test() -> void:
	for t: ENetTransport in _all:
		t.shutdown()
	_all.clear()
	_log.clear()
	_rx.clear()


func _track(t: ENetTransport) -> ENetTransport:
	_all.append(t)
	_log[t] = []
	_rx[t] = []
	var log_rows: Array = _log[t]
	var rx_rows: Array = _rx[t]
	t.connected.connect(func(c: int) -> void: log_rows.append("connected:%d" % c))
	t.disconnected.connect(func(c: int, r: int) -> void: log_rows.append("disc:%d:%d" % [c, r]))
	t.packet.connect(func(c: int, ch: int, b: PackedByteArray) -> void: rx_rows.append(Vector3i(c, ch, b.decode_u32(0))))
	return t


func _server() -> ENetTransport:
	var s: ENetTransport = _track(ENetTransport.new_server())
	assert_int(s.listen(0, 16, HOST)).is_equal(OK)
	return s


func _client(s: ENetTransport) -> ENetTransport:
	var c: ENetTransport = _track(ENetTransport.new_client())
	assert_int(c.connect_to(HOST, s.bound_port())).is_equal(OK)
	return c


## Polls every transport until `done` returns true; returns false on timeout.
func _pump(done: Callable, max_ms: int = WAIT_MS) -> bool:
	var t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < max_ms:
		for t: ENetTransport in _all:
			t.poll()
		if done.call():
			return true
		OS.delay_msec(2)
	return false


func _count(t: ENetTransport, prefix: String) -> int:
	var n: int = 0
	for row: String in _log[t]:
		if row.begins_with(prefix):
			n += 1
	return n


func _first(t: ENetTransport, prefix: String) -> String:
	for row: String in _log[t]:
		if row.begins_with(prefix):
			return row
	return ""


func _payload(index: int, size: int = 8) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _e: Error = b.resize(maxi(size, 4))
	b.encode_u32(0, index)
	return b


func _connected_pair() -> Array[ENetTransport]:
	var s: ENetTransport = _server()
	var c: ENetTransport = _client(s)
	assert_bool(_pump(func() -> bool: return _count(s, "connected") == 1 and _count(c, "connected") == 1)).is_true()
	return [s, c]


func test_kind_and_channel_flags_map_to_enet_modes() -> void:
	assert_str(String(ENetTransport.new_server().kind())).is_equal("enet")
	assert_int(ENetTransport.flags_for_channel(0)).is_equal(ENetPacketPeer.FLAG_RELIABLE)
	assert_int(ENetTransport.flags_for_channel(1)).is_equal(ENetPacketPeer.FLAG_UNSEQUENCED)
	assert_int(ENetTransport.flags_for_channel(2)).is_equal(ENetPacketPeer.FLAG_UNSEQUENCED)      # R0 A-192
	assert_int(ENetTransport.flags_for_channel(3)).is_equal(ENetPacketPeer.FLAG_RELIABLE)
	assert_int(ENetTransport.flags_for_channel(4)).is_equal(-1)
	assert_int(ENetTransport.flags_for_channel(-1)).is_equal(-1)


func test_two_clients_connect_with_distinct_conn_ids() -> void:
	var s: ENetTransport = _server()
	var a: ENetTransport = _client(s)
	var b: ENetTransport = _client(s)
	assert_bool(_pump(func() -> bool: return _count(s, "connected") == 2 and _count(a, "connected") == 1 and _count(b, "connected") == 1)).is_true()
	assert_int(s.connection_count()).is_equal(2)
	var ids: Array[int] = []
	for row: String in _log[s]:
		ids.append(int(row.split(":")[1]))
	ids.sort()
	assert_array(ids).is_equal([1, 2])
	assert_bool(s.is_connected_to(1) and s.is_connected_to(2)).is_true()
	assert_int(s.platform_hint(1)).is_equal(Protocol.Platform.LINUX)


func test_conn_allocator_supplies_session_wide_ids() -> void:
	var counter: Array[int] = [100]
	var s: ENetTransport = _track(ENetTransport.new_server())
	s.conn_allocator = func() -> int:
		counter[0] += 1
		return counter[0]
	assert_int(s.listen(0, 16, HOST)).is_equal(OK)
	var c: ENetTransport = _client(s)
	assert_bool(_pump(func() -> bool: return _count(s, "connected") == 1 and _count(c, "connected") == 1)).is_true()
	assert_str(_first(s, "connected")).is_equal("connected:101")


func test_every_channel_delivers_on_its_own_channel_both_ways() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	for ch: int in Protocol.CHANNEL_COUNT:
		s.send(1, ch, _payload(ch * 10), false)
		c.send(1, ch, _payload(ch * 10 + 1), false)
	assert_bool(_pump(func() -> bool: return _rx[s].size() >= 4 and _rx[c].size() >= 4)).is_true()
	for ch: int in Protocol.CHANNEL_COUNT:
		assert_bool((_rx[c] as Array).has(Vector3i(1, ch, ch * 10))).is_true()
		assert_bool((_rx[s] as Array).has(Vector3i(1, ch, ch * 10 + 1))).is_true()


func test_reliable_channels_deliver_in_order_and_large_packets_intact() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	for i: int in 200:
		s.send(1, 0, _payload(i), true)
		s.send(1, 3, _payload(1000 + i, 1 + (i % 7) * 400), true)    # up to ~2.4 KB: ENet fragments
	assert_bool(_pump(func() -> bool: return _rx[c].size() >= 400)).is_true()
	var next0: int = 0
	var next3: int = 1000
	for row: Vector3i in _rx[c]:
		if row.y == 0:
			assert_int(row.z).is_equal(next0)
			next0 += 1
		else:
			assert_int(row.z).is_equal(next3)
			next3 += 1
	assert_int(next0).is_equal(200)
	assert_int(next3).is_equal(1200)


func test_unreliable_channels_deliver_on_clean_loopback() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	var big: PackedByteArray = _payload(7, 1100)
	for i: int in 20:
		c.send(1, 1, _payload(i, 40), false)
		s.send(1, 2, big, false)
	assert_bool(_pump(func() -> bool: return _rx[s].size() >= 20 and _rx[c].size() >= 1, 3000)).is_true()
	for row: Vector3i in _rx[s]:
		assert_int(row.y).is_equal(1)
	for row: Vector3i in _rx[c]:
		assert_int(row.y).is_equal(2)


func test_client_close_is_local_close_here_and_remote_close_there() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	c.close(1, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(_pump(func() -> bool: return _count(s, "disc") == 1 and _count(c, "disc") == 1)).is_true()
	assert_str(_first(c, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.LOCAL_CLOSE)
	assert_str(_first(s, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.REMOTE_CLOSE)
	assert_int(s.connection_count()).is_equal(0)
	assert_int(c.connection_count()).is_equal(0)
	c.send(1, 0, _payload(1), true)                       # send on a dead conn is a no-op
	s.close(1, Transport.DisconnectReason.LOCAL_CLOSE)    # closing twice is a no-op
	_pump(func() -> bool: return false, 100)
	assert_int(_count(s, "disc")).is_equal(1)


func test_server_close_is_remote_close_on_the_client_and_other_client_unaffected() -> void:
	var s: ENetTransport = _server()
	var a: ENetTransport = _client(s)
	var b: ENetTransport = _client(s)
	assert_bool(_pump(func() -> bool: return _count(s, "connected") == 2 and _count(a, "connected") == 1 and _count(b, "connected") == 1)).is_true()
	var a_conn: int = int(_first(s, "connected").split(":")[1])
	s.close(a_conn, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(_pump(func() -> bool: return _count(a, "disc") + _count(b, "disc") == 1)).is_true()
	assert_str(_first(s, "disc")).is_equal("disc:%d:%d" % [a_conn, Transport.DisconnectReason.LOCAL_CLOSE])
	assert_int(_count(a, "disc") + _count(b, "disc")).is_equal(1)
	var gone: ENetTransport = a if _count(a, "disc") == 1 else b
	assert_str(_first(gone, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.REMOTE_CLOSE)
	assert_int(s.connection_count()).is_equal(1)


func test_silent_peer_times_out() -> void:
	var s: ENetTransport = _track(ENetTransport.new_server())
	s.timeout_limit_ms = 1
	s.timeout_min_ms = 200
	s.timeout_max_ms = 600
	assert_int(s.listen(0, 16, HOST)).is_equal(OK)
	var c: ENetTransport = _client(s)
	assert_bool(_pump(func() -> bool: return _count(s, "connected") == 1 and _count(c, "connected") == 1)).is_true()
	# The client stops being serviced: the server hears nothing and gives up.
	var t0: int = Time.get_ticks_msec()
	while _count(s, "disc") == 0 and Time.get_ticks_msec() - t0 < WAIT_MS:
		s.poll()
		OS.delay_msec(5)
	assert_str(_first(s, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.TIMEOUT)
	assert_int(s.connection_count()).is_equal(0)


func test_failed_connect_reports_error() -> void:
	var probe: ENetTransport = _track(ENetTransport.new_server())
	assert_int(probe.listen(0, 4, HOST)).is_equal(OK)
	var port: int = probe.bound_port()
	probe.shutdown()                                     # nobody listens on `port` now
	var c: ENetTransport = _track(ENetTransport.new_client())
	c.timeout_limit_ms = 1
	c.timeout_min_ms = 200
	c.timeout_max_ms = 600
	assert_int(c.connect_to(HOST, port)).is_equal(OK)
	assert_bool(_pump(func() -> bool: return _count(c, "disc") == 1)).is_true()
	assert_str(_first(c, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.ERROR)
	assert_int(_count(c, "connected")).is_equal(0)


func test_stats_count_since_last_call_and_rtt_is_small_on_loopback() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	var _first_read: TransportStats = s.stats(1)
	for i: int in 10:
		c.send(1, 0, _payload(i, 50), true)
	assert_bool(_pump(func() -> bool: return _rx[s].size() >= 10)).is_true()
	var st: TransportStats = s.stats(1)
	assert_int(st.packets_in).is_equal(10)
	assert_int(st.bytes_in).is_equal(500)
	assert_int(s.stats(1).packets_in).is_equal(0)
	assert_int(c.stats(1).packets_out).is_equal(10)
	assert_int(s.rtt_ms(1)).is_less(200)
	assert_float(st.loss_estimate).is_between(0.0, 1.0)
	assert_int(s.rtt_ms(99)).is_equal(0)
	assert_int(s.stats(99).packets_in).is_equal(0)


func test_invalid_sends_are_ignored() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	s.send(1, 9, _payload(1), true)
	s.send(1, -1, _payload(1), true)
	s.send(42, 0, _payload(1), true)
	_pump(func() -> bool: return false, 100)
	assert_int((_rx[p[1]] as Array).size()).is_equal(0)
	assert_bool(s.is_connected_to(1)).is_true()


func test_send_reaches_the_wire_without_a_further_poll_on_the_sender() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	s.send(1, 0, _payload(5), true)
	s.send(1, 2, _payload(6), false)
	var t0: int = Time.get_ticks_msec()
	while (_rx[c] as Array).size() < 2 and Time.get_ticks_msec() - t0 < 2000:
		c.poll()                                   # the sender is never polled again
		OS.delay_msec(2)
	assert_int((_rx[c] as Array).size()).is_equal(2)


func test_close_delivers_packets_queued_before_it() -> void:
	var p: Array[ENetTransport] = _connected_pair()
	var s: ENetTransport = p[0]
	var c: ENetTransport = p[1]
	for i: int in 300:
		s.send(1, 0, _payload(i, 1000), true)         # more than one ENet window: some stay queued
	s.close(1, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(_pump(func() -> bool: return _count(c, "disc") == 1)).is_true()
	assert_int((_rx[c] as Array).size()).is_equal(300)
	assert_str(_first(c, "disc")).is_equal("disc:1:%d" % Transport.DisconnectReason.REMOTE_CLOSE)
