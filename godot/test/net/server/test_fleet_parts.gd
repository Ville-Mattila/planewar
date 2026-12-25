extends GdUnitTestSuite
## NET-30: the environment (FleetEnv), the report body, the HTTP call and the allocation intake (AllocListener,
## FleetMatchHost) over real loopback sockets.


func before_test() -> void:
	var keys: Dictionary = JoinTokenKit.doc()["keys"]
	OS.set_environment(JoinKeys.ENV_CURRENT, str(keys["current"]))


func after_test() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)


static func _fixture() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://test/net/server/fixtures/fleet_payloads.json"))


static func _env(url: String, token: String = "abc") -> FleetEnv:
	return FleetEnv.parse({FleetEnv.ENV_URL: url, FleetEnv.ENV_TOKEN: token})


func test_the_environment_is_all_or_nothing_and_never_sends_a_token_in_the_clear() -> void:
	var none: FleetEnv = FleetEnv.parse({})
	assert_bool(none.enabled()).is_false()
	assert_str(none.error).is_empty()
	var ok: FleetEnv = _env("https://fleet.example/")
	assert_bool(ok.enabled()).is_true()
	assert_str(ok.url).is_equal("https://fleet.example")
	assert_str(ok.spool_dir).is_equal(FleetEnv.SPOOL_DIR_DEFAULT)
	assert_str(ok.replay_dir).is_equal(FleetEnv.REPLAY_DIR_DEFAULT)
	assert_bool(_env("http://127.0.0.1:8080").enabled()).is_true()
	assert_str(_env("http://fleet.example").error).contains(FleetEnv.ENV_URL)
	assert_str(_env("ftp://fleet.example").error).contains(FleetEnv.ENV_URL)
	assert_str(_env("", "abc").error).contains(FleetEnv.ENV_TOKEN)
	var split: FleetEnv = _env("https://fleet.example", "secret\r\nX: y")
	assert_str(split.error).contains(FleetEnv.ENV_TOKEN).not_contains("secret")
	assert_bool(FleetEnv.url_ok("http://localhost:1")).is_true()
	assert_str(FleetEnv.ENV_URL).is_equal("PW_FM_URL")                  # the FleetAgent's names (NET-29)
	assert_int(FleetEnv.parse({FleetEnv.ENV_CONTROL_PORT: "32003"}).control_port).is_equal(32003)
	assert_str(FleetEnv.parse({FleetEnv.ENV_CONTROL_PORT: "x"}).error).contains(FleetEnv.ENV_CONTROL_PORT)
	assert_bool(FleetEnv.url_ok("http://127.0.0.1.evil.example")).is_false()


func test_report_chat_ids_are_decimal_strings_of_the_u64() -> void:
	var want: Dictionary = _fixture()["report"]
	var big: int = -4611686018427387903                       # 13835058055282163713 as int64 bits
	var body: Dictionary = FleetPayloads.report(str(want["reporter_user_id"]), str(want["reported_user_id"]),
			PackedInt64Array([big, 42]), "abuse", 1200)
	assert_array(body.keys()).contains_exactly_in_any_order(want.keys())
	assert_array(body["chat_msg_ids"]).contains_exactly(["13835058055282163713", "42"])
	assert_str(FleetPayloads.u64_text(-1)).is_equal("18446744073709551615")
	assert_str(FleetPayloads.u64_text(-9223372036854775807 - 1)).is_equal("9223372036854775808")
	assert_str(FleetPayloads.u64_text(9223372036854775807)).is_equal("9223372036854775807")


func test_the_http_call_posts_and_reads_status_and_body() -> void:
	for row: Array in [["200 OK", "Content-Length: 2\r\n", "{}", 200], ["204 No Content", "", "", 204]]:
		var server: TCPServer = TCPServer.new()
		assert_int(server.listen(0, "127.0.0.1")).is_equal(OK)
		var call: FleetHttpCall = FleetHttpCall.start(HTTPClient.METHOD_POST,
				"http://127.0.0.1:%d/v1/x" % server.get_local_port(), PackedStringArray(["X-Test: 1"]),
				"hello".to_utf8_buffer(), 5000)
		var reply: String = "HTTP/1.1 %s\r\n%sConnection: close\r\n\r\n%s" % [row[0], row[1], row[2]]
		var request: String = _serve(server, call, reply)
		assert_str(request).starts_with("POST /v1/x HTTP/1.1").contains("X-Test: 1").contains("hello")
		assert_int(call.status).is_equal(row[3])
		assert_str(call.body.get_string_from_utf8()).is_equal(row[2])
		server.stop()


func test_a_refused_connection_is_status_zero() -> void:
	var probe: TCPServer = TCPServer.new()
	var _l: Error = probe.listen(0, "127.0.0.1")
	var port: int = probe.get_local_port()
	probe.stop()
	var call: FleetHttpCall = FleetHttpCall.start(HTTPClient.METHOD_POST, "http://127.0.0.1:%d/" % port,
			PackedStringArray(), PackedByteArray(), 3000)
	while not call.done:
		call.poll()
		OS.delay_msec(5)
	assert_int(call.status).is_equal(0)


# One request, one reply; returns the request text.
static func _serve(server: TCPServer, call: FleetHttpCall, reply: String) -> String:
	var peer: StreamPeerTCP = null
	var seen: PackedByteArray = PackedByteArray()
	var sent: bool = false
	for _i: int in 600:
		call.poll()
		if peer == null and server.is_connection_available():
			peer = server.take_connection()
		if peer != null and not sent:
			var _p: Error = peer.poll()
			var n: int = peer.get_available_bytes()
			if n > 0:
				var got: Array = peer.get_data(n)
				var chunk: PackedByteArray = got[1]
				seen.append_array(chunk)
			if seen.get_string_from_utf8().contains("hello"):
				var _s: Error = peer.put_data(reply.to_utf8_buffer())
				peer.disconnect_from_host()
				sent = true
		if call.done:
			break
		OS.delay_msec(5)
	return seen.get_string_from_utf8()


static func _host() -> FleetMatchHost:
	var flags: ServerFlags = ServerFlags.parse(PackedStringArray(["--role", "server", "--pool-slot", "0",
			"--enet-port", "0", "--ws-port", "0"]))
	return FleetMatchHost.new(_env("https://fleet.example"), WorldTestKit.content(), flags)


func test_the_relayed_allocation_is_acknowledged_first_and_built_once() -> void:
	var host: FleetMatchHost = _host()
	var config: Dictionary = _fixture()["relay_config"]
	assert_int(host.allocate({"config": config, "blocks": {}})).is_equal(200)
	assert_bool(host.pending()).is_true()                            # acknowledged, not yet built
	assert_object(host.lifecycle).is_null()
	assert_bool(host.build()).is_true()
	assert_bool(host.pending()).is_false()
	assert_int(host.lifecycle.phase).is_equal(Protocol.SessionPhase.ALLOCATED)
	assert_str(host.lifecycle.config.match_id).is_equal(str(_fixture()["match_id"]))
	assert_str(ServerMain.refusal(host.lifecycle.session)).is_empty()
	assert_object(host.client).is_not_null()
	assert_int(host.allocate({"config": config})).is_equal(200)          # a repeat of the same match
	var other: Dictionary = config.duplicate(true)
	other["match_id"] = "00000000-0000-4000-8000-000000000000"
	assert_int(host.allocate({"config": other})).is_equal(409)


func test_a_bad_allocation_is_refused_and_leaves_the_process_pooled() -> void:
	var host: FleetMatchHost = _host()
	assert_int(host.allocate({})).is_equal(422)
	var config: Dictionary = (_fixture()["relay_config"] as Dictionary).duplicate(true)
	config["mode"] = "nonsense"
	assert_int(host.allocate({"config": config})).is_equal(422)
	assert_bool(host.pending()).is_false()


func test_without_join_keys_the_process_refuses_the_allocation() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	var host: FleetMatchHost = _host()
	assert_int(host.allocate({"config": _fixture()["relay_config"]})).is_equal(500)
	assert_bool(host.pending()).is_false()


func test_the_listener_takes_post_allocate_on_loopback_and_answers_with_the_status() -> void:
	var listener: AllocListener = AllocListener.new()
	var got: Array[Dictionary] = []
	listener.handler = func(body: Dictionary) -> int:
		got.append(body)
		return 200
	var port: int = 0
	for p: int in range(AllocListener.PORT_BASE + 100, AllocListener.PORT_BASE + 140):
		if listener.listen(p) == OK:
			port = p
			break
	assert_int(port).is_greater(0)
	var body: String = '{"config": {"a": 1}, "blocks": {}}'
	var head: String = "POST /allocate HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n\r\n" % body.length()
	assert_str(_ask(listener, port, head, body)).starts_with("HTTP/1.1 200")
	assert_int(got.size()).is_equal(1)
	assert_dict(got[0]["config"]).is_equal({"a": 1.0})
	assert_str(_ask(listener, port, "GET / HTTP/1.1\r\n\r\n", "")).starts_with("HTTP/1.1 404")
	assert_str(_ask(listener, port, "POST /allocate HTTP/1.1\r\n\r\n", "")).starts_with("HTTP/1.1 411")
	assert_str(_ask(listener, port, "POST /allocate HTTP/1.1\r\nContent-Length: 3\r\n\r\n", "[1]")) \
			.starts_with("HTTP/1.1 400")
	assert_str(_ask(listener, port, "POST /allocate HTTP/1.1\r\nContent-Length: 999999\r\n\r\n", "")) \
			.starts_with("HTTP/1.1 413")
	listener.token = "s3cret"
	assert_str(_ask(listener, port, "GET /health HTTP/1.1\r\n\r\n", "")).starts_with("HTTP/1.1 200")
	assert_str(_ask(listener, port, head, body)).starts_with("HTTP/1.1 401")
	var bearer: String = head.replace("Host: x", "Authorization: Bearer wrong")
	assert_str(_ask(listener, port, bearer, body)).starts_with("HTTP/1.1 401")
	assert_int(got.size()).is_equal(1)
	assert_str(_ask(listener, port, head.replace("Host: x", "Authorization: Bearer s3cret"), body)) \
			.starts_with("HTTP/1.1 200")
	assert_int(got.size()).is_equal(2)
	listener.close()


# Sends head then body in two writes and returns the reply.
static func _ask(listener: AllocListener, port: int, head: String, body: String) -> String:
	var peer: StreamPeerTCP = StreamPeerTCP.new()
	var _c: Error = peer.connect_to_host("127.0.0.1", port)
	var reply: PackedByteArray = PackedByteArray()
	var writes: int = 0
	for _i: int in 600:
		var _p: Error = peer.poll()
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			if writes < 2:
				var part: String = head if writes == 0 else body
				if not part.is_empty():
					var _s: Error = peer.put_data(part.to_utf8_buffer())
				writes += 1
			var n: int = peer.get_available_bytes()
			if n > 0:
				var got: Array = peer.get_data(n)
				var chunk: PackedByteArray = got[1]
				reply.append_array(chunk)
		listener.poll()
		if reply.size() > 0 and peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		OS.delay_msec(2)
	return reply.get_string_from_utf8()


func test_a_config_without_a_match_id_is_refused() -> void:
	var config: Dictionary = (_fixture()["relay_config"] as Dictionary).duplicate(true)
	var _e: bool = config.erase("match_id")
	assert_int(_host().allocate({"config": config})).is_equal(422)


func test_the_http_call_gives_up_at_its_deadline() -> void:
	var server: TCPServer = TCPServer.new()
	var _l: Error = server.listen(0, "127.0.0.1")                    # accepts in the backlog, never answers
	var call: FleetHttpCall = FleetHttpCall.start(HTTPClient.METHOD_POST,
			"http://127.0.0.1:%d/" % server.get_local_port(), PackedStringArray(), PackedByteArray(), 300)
	for _i: int in 600:                                             # at least 3 s of rounds for a 300 ms deadline
		if call.done:
			break
		call.poll()
		OS.delay_msec(5)
	assert_bool(call.done).is_true()
	assert_int(call.status).is_equal(0)
	server.stop()


static func _listening(listener: AllocListener) -> int:
	for p: int in range(AllocListener.PORT_BASE + 140, AllocListener.PORT_BASE + 200):
		if listener.listen(p) == OK:
			return p
	return 0


static func _connect(host: String, port: int) -> StreamPeerTCP:
	var peer: StreamPeerTCP = StreamPeerTCP.new()
	var _c: Error = peer.connect_to_host(host, port)
	return peer


# `rounds` polls, 5 ms or more apart: no test here reads the clock (R0 B.17 A-97).
static func _spin(listener: AllocListener, peers: Array[StreamPeerTCP], rounds: int) -> void:
	for _r: int in rounds:
		listener.poll()
		for peer: StreamPeerTCP in peers:
			var _p: Error = peer.poll()
			var n: int = peer.get_available_bytes() if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
			if n > 0:
				var _got: Array = peer.get_data(n)
		OS.delay_msec(5)


func test_the_listener_is_on_loopback_only() -> void:
	var listener: AllocListener = AllocListener.new()
	var port: int = _listening(listener)
	var outside: String = ""
	for a: String in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			outside = a
			break
	assert_str(outside).override_failure_message("this host has no non-loopback IPv4 address").is_not_empty()
	var peers: Array[StreamPeerTCP] = [_connect(outside, port), _connect("127.0.0.1", port)]
	_spin(listener, peers, 40)
	assert_int(listener._peers.size()).is_equal(1)                    # only the loopback caller was accepted
	assert_int(peers[1].get_status()).is_equal(StreamPeerTCP.STATUS_CONNECTED)
	_spin(listener, peers, 500)                                      # long enough for a refusal to arrive
	assert_int(peers[0].get_status()).is_not_equal(StreamPeerTCP.STATUS_CONNECTED)
	listener.close()


func test_the_listener_holds_at_most_four_connections() -> void:
	var listener: AllocListener = AllocListener.new()
	var port: int = _listening(listener)
	var peers: Array[StreamPeerTCP] = []
	for i: int in AllocListener.MAX_CONNECTIONS + 1:
		peers.append(_connect("127.0.0.1", port))
		_spin(listener, peers, 10)
	_spin(listener, peers, 30)
	assert_int(listener._peers.size()).is_equal(AllocListener.MAX_CONNECTIONS)
	for i: int in AllocListener.MAX_CONNECTIONS:
		assert_int(peers[i].get_status()).is_equal(StreamPeerTCP.STATUS_CONNECTED)
	assert_int(peers[-1].get_status()).is_not_equal(StreamPeerTCP.STATUS_CONNECTED)
	listener.close()


func test_a_slow_caller_is_cut_off_after_three_seconds() -> void:
	assert_int(AllocListener.TIMEOUT_MS).is_equal(3000)
	var listener: AllocListener = AllocListener.new()
	var port: int = _listening(listener)
	var peers: Array[StreamPeerTCP] = [_connect("127.0.0.1", port)]
	_spin(listener, peers, 20)
	var _s: Error = peers[0].put_data("POST /alloc".to_ascii_buffer())
	_spin(listener, peers, 20)
	assert_int(listener._peers.size()).is_equal(1)
	listener._since[0] -= AllocListener.TIMEOUT_MS + 1                # as if it had arrived that long ago
	_spin(listener, peers, 40)
	assert_int(listener._peers.size()).is_equal(0)
	assert_int(peers[0].get_status()).is_not_equal(StreamPeerTCP.STATUS_CONNECTED)
	listener.close()


func test_headers_are_capped_and_do_not_count_against_the_body() -> void:
	var listener: AllocListener = AllocListener.new()
	listener.handler = func(_body: Dictionary) -> int: return 200
	var port: int = _listening(listener)
	var endless: String = "a".repeat(AllocListener.HEAD_MAX + 4)          # no end of the headers
	assert_str(_ask(listener, port, endless, "")).starts_with("HTTP/1.1 413")
	var body: String = "{}".rpad(AllocListener.MAX_BYTES, " ")
	var head: String = "POST /allocate HTTP/1.1\r\nX-Pad: %s\r\nContent-Length: %d\r\n\r\n" \
			% ["p".repeat(4000), body.length()]
	assert_str(_ask(listener, port, head, body)).starts_with("HTTP/1.1 200")
	listener.close()


func test_mutated_requests_get_a_status_or_wait_and_never_reach_the_handler_without_the_bearer() -> void:
	var listener: AllocListener = AllocListener.new()
	listener.token = "s3cret"
	var reached: Array[int] = [0]
	listener.handler = func(_body: Dictionary) -> int:
		reached[0] += 1
		return 200
	var good: PackedByteArray = "POST /allocate HTTP/1.1\r\nContent-Length: 7\r\n\r\n{\"a\":1}".to_ascii_buffer()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 30
	var log_: FuzzLog = FuzzLog.install()
	for i: int in 5000:
		var b: PackedByteArray = good.duplicate()
		for _k: int in rng.randi_range(1, 6):
			b[rng.randi_range(0, b.size() - 1)] = rng.randi_range(0, 255)
		var status: int = listener._answer(b.slice(0, rng.randi_range(0, b.size())))
		assert_bool(status in [0, 200, 400, 401, 404, 411, 413]).is_true()
	log_.uninstall()
	assert_int(log_.errors).override_failure_message(log_.first).is_equal(0)
	assert_int(reached[0]).is_equal(0)
