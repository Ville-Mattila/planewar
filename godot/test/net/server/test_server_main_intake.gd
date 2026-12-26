extends GdUnitTestSuite
## NET-30: ServerMain's wiring of the FleetManager client: it polls the control port, asks the process token of an
## allocation, builds and starts the match after the ACK and polls the client (a real heartbeat arrives). The node is
## driven by hand, outside the tree.

const ROOT: String = "user://net30_main"
const TOKEN: String = "test-process-token"
const Client: GDScript = preload("res://test/net/server/test_fleet_agent_client.gd")

var _main: ServerMain = null
var _fleet: TCPServer = null


func before_test() -> void:
	var keys: Dictionary = JoinTokenKit.doc()["keys"]
	OS.set_environment(JoinKeys.ENV_CURRENT, str(keys["current"]))


func after_test() -> void:
	for name: String in [JoinKeys.ENV_CURRENT, FleetEnv.ENV_URL, FleetEnv.ENV_TOKEN, FleetEnv.ENV_CONTROL_PORT,
			FleetEnv.ENV_SPOOL_DIR, FleetEnv.ENV_REPLAY_DIR]:
		OS.unset_environment(name)
	if _main != null:
		if _main._intake != null:
			_main._intake.close()
		_main.free()
		_main = null
	if _fleet != null:
		_fleet.stop()
	Client._wipe(Client.ROOT)


static func _free_port() -> int:
	var probe: TCPServer = TCPServer.new()
	var _l: Error = probe.listen(0, "127.0.0.1")
	var port: int = probe.get_local_port()
	probe.stop()
	return port


# One request to the process, driven by its physics tick; returns the status line.
func _ask(port: int, request: String) -> String:
	var peer: StreamPeerTCP = StreamPeerTCP.new()
	var _c: Error = peer.connect_to_host("127.0.0.1", port)
	var reply: PackedByteArray = PackedByteArray()
	var sent: bool = false
	for _i: int in 400:
		var _p: Error = peer.poll()
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			if not sent:
				sent = true
				var _s: Error = peer.put_data(request.to_utf8_buffer())
			var n: int = peer.get_available_bytes()
			if n > 0:
				var got: Array = peer.get_data(n)
				var chunk: PackedByteArray = got[1]
				reply.append_array(chunk)
		_main._physics_process(0.0)
		if not reply.is_empty():
			break
		OS.delay_msec(5)
	return reply.get_string_from_utf8().get_slice("\r\n", 0)


func test_the_process_takes_an_authorised_allocation_and_runs_the_fleet_client() -> void:
	_fleet = TCPServer.new()
	var _l: Error = _fleet.listen(0, "127.0.0.1")
	var port: int = _free_port()
	OS.set_environment(FleetEnv.ENV_URL, "http://127.0.0.1:%d" % _fleet.get_local_port())
	OS.set_environment(FleetEnv.ENV_TOKEN, TOKEN)
	OS.set_environment(FleetEnv.ENV_CONTROL_PORT, str(port))
	OS.set_environment(FleetEnv.ENV_SPOOL_DIR, ROOT + "/spool")
	OS.set_environment(FleetEnv.ENV_REPLAY_DIR, ROOT + "/replays")
	_main = ServerMain.new()
	_main.flags = ServerFlags.parse(PackedStringArray(["--role", "server", "--pool-slot", "0", "--enet-port", "0",
			"--ws-port", "0"]))
	_main._open_intake()
	var fixture: Dictionary = JSON.parse_string(
			FileAccess.get_file_as_string("res://test/net/server/fixtures/fleet_payloads.json"))
	var body: String = JSON.stringify({"config": fixture["relay_config"], "blocks": {}})
	var head: String = "POST /allocate HTTP/1.1\r\nContent-Length: %d\r\n" % body.to_utf8_buffer().size()
	assert_str(_ask(port, head + "\r\n" + body)).contains(" 401")
	assert_object(_main.lifecycle).is_null()
	assert_str(_ask(port, head + "Authorization: Bearer %s\r\n\r\n%s" % [TOKEN, body])).contains(" 200")
	var seen: String = ""
	var peer: StreamPeerTCP = null
	for _i: int in 600:
		_main._physics_process(0.0)
		if peer == null and _fleet.is_connection_available():
			peer = _fleet.take_connection()
		if peer != null:
			var _p: Error = peer.poll()
			var n: int = peer.get_available_bytes()
			if n > 0:
				var got: Array = peer.get_data(n)
				var chunk: PackedByteArray = got[1]
				seen += chunk.get_string_from_utf8()
		if seen.contains("\r\n\r\n"):
			break
		OS.delay_msec(5)
	assert_object(_main.lifecycle).is_not_null()
	assert_str(seen).starts_with("POST /v1/matches/%s/heartbeat " % fixture["match_id"]) \
			.contains("Authorization: Bearer " + TOKEN)


func test_the_process_exits_once_the_client_is_finished_and_not_before() -> void:
	Client._wipe(Client.ROOT)
	var m: Client.Match = Client._playing(null, true)
	_main = ServerMain.new()
	_main._host = FleetMatchHost.new(Client._env(), m.run.content, ServerFlags.parse(PackedStringArray()))
	_main._host.client = m.client
	_main.lifecycle = m.run.life
	_main.session = m.run.life.session
	_main.telemetry = ServerTelemetry.new()          # NET-35: the summary names the replay
	var exits: Array[bool] = []
	_main._exit = func() -> void: exits.append(true)
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	_main._physics_process(0.0)
	assert_array(exits).is_empty()                     # reported, but still lingering
	assert_str(_main.telemetry.replay_object).is_not_empty().is_equal(m.client.replay.object_key)
	m.step(70)
	assert_bool(m.client.finished()).is_true()
	_main._physics_process(0.0)
	assert_array(exits).has_size(1)
