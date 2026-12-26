extends GdUnitTestSuite
## NET-30 (04 s9.3, s9.4; R0 A-207): FleetAgentClient over a scripted match: heartbeats, the result and abort POSTs,
## the 10-minute retry window and the spool, the spectator linger and the replay upload.

const Lifecycle: GDScript = preload("res://test/net/server/test_match_lifecycle.gd")
static var ROOT: String = "user://net30_test_%d" % OS.get_process_id()   # per process: parallel runs


class Match:
	var run: Lifecycle.Run
	var fleet: FakeFleet = FakeFleet.new()
	var client: FleetAgentClient

	func _init(config: MatchConfig, env: FleetEnv) -> void:
		run = Lifecycle.Run.new(config)
		var _ok: bool = run.life.allocate(config)
		client = FleetAgentClient.new(env, run.life, run.content)
		client.opener = fleet.open

	func step(n: int = 1) -> void:
		for _i: int in n:
			run.step()
			client.poll()

	func until(phase: int, max_steps: int = 600) -> bool:
		for _i: int in max_steps:
			if run.life.phase == phase:
				return true
			step()
		return run.life.phase == phase

	## One poll a second, `seconds` times (the world has stopped).
	func wait_s(seconds: int) -> void:
		for _i: int in seconds:
			run.rig.clock.advance_ms(1000.0)
			client.poll()


func before_test() -> void:
	var keys: Dictionary = JoinTokenKit.doc()["keys"]
	OS.set_environment(JoinKeys.ENV_CURRENT, str(keys["current"]))
	_wipe(ROOT)


func after_test() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	_wipe(ROOT)


static func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for sub: String in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(sub))
	for f: String in DirAccess.get_files_at(dir):
		var _e: Error = DirAccess.remove_absolute(dir.path_join(f))
	var _d: Error = DirAccess.remove_absolute(dir)


static func _env(upload_url: String = "") -> FleetEnv:
	return FleetEnv.parse({FleetEnv.ENV_URL: "https://fleet.example", FleetEnv.ENV_TOKEN: "t".repeat(64),
			FleetEnv.ENV_SPOOL_DIR: ROOT + "/spool", FleetEnv.ENV_REPLAY_DIR: ROOT + "/replays",
			FleetEnv.ENV_UPLOAD_URL: upload_url})


## A one-human match against a bot that ends at its 3 s hard end.
static func _playing(env: FleetEnv = null, replay: bool = false) -> Match:
	var config: MatchConfig = Lifecycle._config(PackedInt32Array([0]))
	config.replay = replay
	var m: Match = Match.new(config, env if env != null else _env())
	var _cs: ClientSession = m.run.join(0)
	return m


static func _spool_file(m: Match) -> String:
	return "%s/spool/%s.json" % [ROOT, m.run.config.match_id]


static func _fixture() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://test/net/server/fixtures/fleet_payloads.json"))


func test_heartbeats_every_five_seconds_then_the_result_once_and_reported() -> void:
	var m: Match = _playing()
	m.fleet.beat_reply = '{"drain_requested": true}'
	assert_bool(m.until(Protocol.SessionPhase.PLAYING)).is_true()
	m.step(2)
	var beats: int = m.fleet.sent("heartbeat").size()
	assert_int(beats).is_greater(0)
	assert_bool(m.client.drain_requested).is_true()
	var beat: Dictionary = FakeFleet.json_of(m.fleet.sent("heartbeat")[-1])
	var want: Dictionary = _fixture()["heartbeat"]
	assert_array(beat.keys()).contains_exactly_in_any_order(want.keys())
	var first: Dictionary = m.fleet.sent("heartbeat")[0]
	assert_str(str(first["url"])).is_equal("https://fleet.example/v1/matches/%s/heartbeat" % m.run.config.match_id)
	assert_array(Array(first["headers"] as PackedStringArray)).contains(["Authorization: Bearer " + "t".repeat(64)])
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.DELIVERED)
	assert_int(m.fleet.sent("result").size()).is_equal(1)
	assert_int(m.fleet.sent("abort").size()).is_equal(0)
	var after: int = m.fleet.sent("heartbeat").size()
	m.wait_s(30)
	assert_int(m.fleet.sent("heartbeat").size()).is_equal(after)
	assert_bool(FileAccess.file_exists(_spool_file(m))).is_false()


func test_heartbeats_keep_the_five_second_period() -> void:
	var m: Match = _playing()
	m.wait_s(21)
	assert_int(m.fleet.sent("heartbeat").size()).is_between(4, 5)


func test_the_result_body_has_the_fixtures_fields_and_a_matching_hash() -> void:
	var m: Match = _playing()
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	var body: Dictionary = FakeFleet.json_of(m.fleet.sent("result")[0])
	var want: Dictionary = _fixture()["result"]
	assert_array(body.keys()).contains_exactly_in_any_order(want.keys())
	assert_str(str(body["result_hash"])).is_equal(m.run.life.result_hash.hex_encode())
	assert_int((body["structure_value"] as Array).size()).is_equal(m.run.config.team_count)
	var rows: Array = body["players"]
	assert_int(rows.size()).is_equal(2)
	var human: Dictionary = rows[0]
	var bot: Dictionary = rows[1]
	assert_array(human.keys()).contains_exactly_in_any_order((want["players"] as Array)[0].keys())
	assert_str(str(human["user_id"])).is_equal(m.run.config.player_user_id[0])
	assert_int(roundi(human["kind"])).is_equal(PlayerTable.KIND_HUMAN)
	assert_bool(human["abandoned"]).is_false()
	assert_int(roundi(human["connected_ticks"])).is_between(89, 91)
	assert_str(str(bot["user_id"])).is_empty()
	assert_int(roundi(bot["kind"])).is_equal(PlayerTable.KIND_BOT)
	assert_int(roundi(bot["connected_ticks"])).is_equal(0)
	assert_str(str(body["replay_object"])).is_empty()


func test_fleet_manager_down_for_ten_minutes_spools_the_result_and_it_arrives_exactly_once() -> void:
	var m: Match = _playing()
	m.fleet.down = true
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	m.wait_s(590)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.PENDING)
	assert_bool(FileAccess.file_exists(_spool_file(m))).is_true()
	assert_bool(m.client.finished()).is_false()
	var tries: int = m.fleet.sent("result").size()
	assert_int(tries).is_between(12, 20)                            # backoff 1, 2, 4 ... 60 s, not one per tick
	assert_int(m.fleet.sent("heartbeat").size()).is_greater(100)    # alive while the result is unsettled
	m.wait_s(15)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.SPOOLED)
	assert_int(m.run.life.phase).is_equal(Protocol.SessionPhase.REPORTED)
	m.wait_s(120)
	assert_bool(m.client.finished()).is_true()
	var sent: int = m.fleet.calls.size()
	m.fleet.down = false
	m.wait_s(120)
	assert_int(m.fleet.calls.size()).is_equal(sent)                 # nothing after the window: the file is the agent's
	# The FleetAgent replays the file, twice for good measure.
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_spool_file(m)))
	m.fleet.post_result(m.run.config.match_id, doc)
	m.fleet.post_result(m.run.config.match_id, doc)
	assert_int(m.fleet.forwards).is_equal(1)
	assert_str(str(doc["result_hash"])).is_equal(m.run.life.result_hash.hex_encode())
	assert_bool(FileAccess.file_exists(_spool_file(m) + ".tmp")).is_false()


func test_fleet_manager_back_inside_the_window_takes_the_post_and_nothing_is_spooled() -> void:
	var m: Match = _playing()
	m.fleet.down = true
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	m.wait_s(300)
	m.fleet.down = false
	m.wait_s(400)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.DELIVERED)
	assert_int(m.fleet.forwards).is_equal(1)
	assert_bool(FileAccess.file_exists(_spool_file(m))).is_false()


func test_the_spool_window_is_shorter_than_the_kill_of_an_ended_process() -> void:
	assert_int(FleetAgentClient.SPOOL_WINDOW_MS).is_less(900 * 1000)   # FM_ENDED_KILL_AFTER_S


func test_the_replay_upload_waits_for_the_linger_and_the_exit_for_the_upload() -> void:
	var m: Match = _playing(_env("https://store.example"), true)
	m.fleet.hold = "store.example"
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	m.step(50)
	assert_int(m.fleet.held.size()).is_equal(0)                      # MATCH_END leaves first
	m.step(20)
	assert_int(m.fleet.held.size()).is_equal(1)
	m.wait_s(30)
	assert_bool(m.client.finished()).is_false()
	m.fleet.release()
	m.wait_s(1)
	assert_bool(m.client.finished()).is_true()


func test_the_adjutant_running_for_a_connected_human_is_reported() -> void:
	var m: Match = _playing()
	assert_bool(m.until(Protocol.SessionPhase.PLAYING)).is_true()
	m.run.rig.world._players.adjutant_profile[0] = 1
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	var rows: Array = FakeFleet.json_of(m.fleet.sent("result")[0])["players"]
	assert_bool(rows[0]["adjutant_used"]).is_true()
	assert_bool(rows[1]["adjutant_used"]).is_false()


func test_a_match_that_never_played_is_aborted_not_reported_as_a_result() -> void:
	var m: Match = Match.new(Lifecycle._config(PackedInt32Array([0])), _env())
	assert_bool(m.until(Protocol.SessionPhase.REPORTED, 200)).is_true()
	assert_int(m.fleet.sent("result").size()).is_equal(0)
	var abort: Dictionary = FakeFleet.json_of(m.fleet.sent("abort")[0])
	assert_int(roundi(abort["reason"])).is_equal(Protocol.MatchEndReason.ABANDONED)


func test_an_abandoned_match_names_its_leaver() -> void:
	var config: MatchConfig = Lifecycle._config(PackedInt32Array([0]), 600.0)
	config.replay = false
	var m: Match = Match.new(config, _env())
	var _cs: ClientSession = m.run.join(0)
	assert_bool(m.until(Protocol.SessionPhase.PLAYING)).is_true()
	m.step(10)
	m.run.rig.endpoints[0].close(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.LOCAL_CLOSE)
	assert_bool(m.until(Protocol.SessionPhase.REPORTED, 200)).is_true()
	var body: Dictionary = FakeFleet.json_of(m.fleet.sent("result")[0])
	assert_int(roundi(body["reason"])).is_equal(Protocol.MatchEndReason.ABANDONED)
	assert_int(roundi(body["winner_team"])).is_equal(-1)
	assert_bool((body["players"] as Array)[0]["abandoned"]).is_true()


func test_the_process_leaves_two_seconds_after_the_end_without_a_spectator() -> void:
	var m: Match = _playing()
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	m.step(50)
	assert_bool(m.client.finished()).is_false()
	m.step(15)
	assert_bool(m.client.finished()).is_true()


func test_a_delayed_spectator_holds_the_process_for_the_delay_plus_two_seconds() -> void:
	var m: Match = _playing()
	var seen: Array[PackedByteArray] = []
	var watcher: ClientSession = _spectate(m, seen)
	assert_bool(m.until(Protocol.SessionPhase.PLAYING)).is_true()
	m.step(5)
	assert_bool(watcher.welcome != null).is_true()
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	var delay: int = m.run.rig.session.spectators.delay_ticks
	m.step(delay + 50)                                             # the end fell one tick before this count
	assert_bool(m.client.finished()).is_false()
	assert_int(seen.size()).is_equal(1)                            # the spectator has had MATCH_END by now
	m.step(15)
	assert_bool(m.client.finished()).is_true()


static func _spectate(m: Match, seen: Array[PackedByteArray]) -> ClientSession:
	var token: JoinToken = JoinToken.new()
	token.role = Protocol.Role.SPECTATOR
	token.slot = JoinToken.SPECTATOR_SLOT
	token.flags = JoinToken.Flag.DELAYED
	token.content_hash16 = m.run.content.content_hash.slice(0, JoinToken.HASH16_BYTES)
	token.issued_at = m.run.rig.session.tokens.now_s()
	token.expires_at = token.issued_at + JoinToken.LIFETIME_S
	token.match_id = JoinToken.uuid_bytes(m.run.config.match_id)
	token.user_id = JoinToken.uuid_bytes("99999999-0000-4000-8000-000000000000")
	var _n: int = token.nonce.resize(JoinToken.FIELD_BYTES)
	token.nonce.fill(77)
	var ep: LocalTransport = m.run.rig.server.connect_client()
	var cs: ClientSession = ClientSession.new(ep, 0)
	cs.configure(m.run.content, m.run.rig.world.terrain())
	var _h: bool = cs.hello(m.run.content.content_hash, token.encode(JoinTokenKit.key(JoinTokenKit.doc(), "current")),
			Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER, Protocol.Role.SPECTATOR)
	var _c: int = ep.packet.connect(func(_conn: int, _channel: int, bytes: PackedByteArray) -> void:
		if not bytes.is_empty() and bytes[0] == Protocol.MATCH_END:
			seen.append(bytes))
	m.run.rig.clients.append(cs)
	var _l: bool = m.run.rig.load_at.push_back(0)
	return cs


func test_the_replay_is_recorded_named_in_the_result_and_uploaded() -> void:
	var m: Match = _playing(_env("https://store.example/bucket"), true)
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	var object: String = str(FakeFleet.json_of(m.fleet.sent("result")[0])["replay_object"])
	var shape: RegEx = RegEx.create_from_string("^replays/\\d{4}/\\d{2}/\\d{2}/%s\\.pwr$" % m.run.config.match_id)
	assert_object(shape.search(object)).is_not_null()
	var path: String = "%s/replays/%s.pwr" % [ROOT, m.run.config.match_id]
	assert_bool(FileAccess.file_exists(path)).is_true()
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	var reader: ReplayReader = ReplayReader.new()
	assert_int(reader.open_bytes(bytes)).is_equal(ReplayFormat.Status.OK)
	m.step(70)
	var put: Dictionary = m.fleet.calls[-1]
	assert_int(put["method"]).is_equal(HTTPClient.METHOD_PUT)
	assert_str(str(put["url"])).is_equal("https://store.example/bucket/" + object)
	assert_array(Array(put["body"] as PackedByteArray)).is_equal(Array(bytes))
	m.step(2)
	assert_bool(FileAccess.file_exists(path)).is_false()
	assert_bool(m.client.finished()).is_true()


func test_without_an_upload_endpoint_the_replay_stays_and_the_result_names_none() -> void:
	var m: Match = _playing(null, true)
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	assert_str(str(FakeFleet.json_of(m.fleet.sent("result")[0])["replay_object"])).is_empty()
	m.step(70)
	assert_bool(m.client.finished()).is_true()
	assert_bool(FileAccess.file_exists("%s/replays/%s.pwr" % [ROOT, m.run.config.match_id])).is_true()


func test_a_failing_upload_is_tried_three_times_and_the_file_stays() -> void:
	var m: Match = _playing(_env("https://store.example"), true)
	m.fleet.upload_status = 500
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	m.step(70)
	m.wait_s(20)
	var puts: int = 0
	for c: Dictionary in m.fleet.calls:
		puts += 1 if c["method"] == HTTPClient.METHOD_PUT else 0
	assert_int(puts).is_equal(FleetAgentClient.UPLOAD_ATTEMPTS)
	assert_bool(FileAccess.file_exists("%s/replays/%s.pwr" % [ROOT, m.run.config.match_id])).is_true()
	assert_bool(m.client.finished()).is_true()
