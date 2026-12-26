extends GdUnitTestSuite
## NET-35 (04 s14): the match process's JSON log, counters, metric set and push, and the end-of-match summary line. The
## metric set is held to `server-ops/fleet-manager/test/fixtures/match_push.json`, which the FleetAgent, dashboard and
## alert tests use (observability_test.ts). Times are passed in; the wall clock only stamps log lines.

const FIXTURE: String = "../server-ops/fleet-manager/test/fixtures/match_push.json"
const MATCH: String = "7b0f5c1e-2222-4c3d-9a10-000000000035"
const NAME: String = "Matti Meikalainen"

var _lines: Array[String] = []


func after_test() -> void:
	if ServerLog.current != null:
		ServerLog.current.uninstall()
	_lines.clear()


func _capture(line: String) -> void:
	_lines.append(line)


func _installed() -> ServerLog:
	var log_: ServerLog = ServerLog.new()
	log_.out = _capture
	log_.install()
	return log_


func _row(line: String) -> Dictionary:
	var d: Dictionary = JSON.parse_string(line)
	return d


func _events(name: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for line: String in _lines:
		var d: Dictionary = _row(line)
		if d.event == name:
			out.append(d)
	return out


func _rig() -> ServerRig:
	var w: SimWorld = WorldTestKit.world()
	for team: int in 2:
		var _d: int = WorldTestKit.spawn(w, &"dart", team, team,
				WorldTestKit.at(250.0, 60.0 * float(team)), Vector3(0.0, 0.0, 30.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var _a: ClientSession = rig.add_client(0, 0)
	var _b: ClientSession = rig.add_client(1, 1)
	rig.session.slot_name[0] = NAME
	return rig


func test_every_log_call_is_one_json_line_with_the_04_s14_fields() -> void:
	var log_: ServerLog = _installed()
	log_.match_id = MATCH
	Log.warn(&"server", "careful")
	ServerLog.event(Log.Level.INFO, &"peer_joined", {"conn": 3, "slot": 2})
	Log.debug(&"server", "off in production")
	assert_int(_lines.size()).is_equal(2)
	var first: Dictionary = _row(_lines[0])
	assert_array(first.keys()).contains_exactly(["t", "level", "match_id", "tick", "tag", "event", "msg"])
	assert_str(first.level).is_equal("WARN")
	assert_str(first.event).is_equal("log")
	assert_str(first.match_id).is_equal(MATCH)
	assert_int(int(first.t)).is_greater(1700000000000)
	var second: Dictionary = _row(_lines[1])
	assert_str(second.event).is_equal("peer_joined")
	assert_int(int(second.conn)).is_equal(3)
	assert_int(int(second.slot)).is_equal(2)
	assert_bool(second.has("msg")).is_false()
	log_.uninstall()
	assert_object(ServerLog.current).is_null()


func test_scrub_removes_addresses_ids_and_tokens_and_keeps_ordinary_text() -> void:
	for secret: String in ["192.168.10.20", "2001:db8:85a3::8a2e:370:7334", "fe80::1", MATCH,
			"deadbeefdeadbeefdeadbeefdeadbeef", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc"]:
		var out: String = ServerLog.scrub("from %s now" % secret)
		assert_str(out).contains(ServerLog.REDACTED)
		assert_str(out).not_contains(secret)
	for plain: String in ["governor: slot 2 level 0 -> 1 (33000 B/s)", "KEYFRAME encode refused (records 512)",
			"HELLO refused: join token EXPIRED", "pool slot 3: ENet port 30003, WebSocket port 31003"]:
		assert_str(ServerLog.scrub(plain)).is_equal(plain)
	var log_: ServerLog = _installed()
	ServerLog.event(Log.Level.INFO, &"x", {"note": "peer 10.0.0.7"})
	assert_str(_lines[0]).not_contains("10.0.0.7")
	log_.uninstall()


func test_quantiles_match_percentile_and_the_whole_match_histogram_outlives_the_window() -> void:
	var b: TickBudget = TickBudget.new()
	for _i: int in 40:
		b.begin()
		b.end()
	var qs: PackedInt64Array = b.quantiles_us(TickBudget.TOTAL, PackedFloat64Array([0.5, 0.95, 0.99]))
	assert_int(qs[0]).is_equal(b.percentile_us(TickBudget.TOTAL, 0.5))
	assert_int(qs[2]).is_equal(b.percentile_us(TickBudget.TOTAL, 0.99))
	assert_int(TickBudget.new().match_percentile_us(0, 0.5)).is_equal(0)
	assert_int(b.match_percentile_us(TickBudget.TOTAL, 0.5)).is_greater_equal(qs[0])
	for us: int in [0, 9, 10, 999, 1000, 9999, 10000, 99999, 100000, 480000]:
		var edge: int = TickBudget._bucket_edge(TickBudget._bucket(us))
		assert_int(edge).is_greater(us)
		assert_int(edge - us).is_less_equal(maxi(10, ceili(float(us) * 0.1)))
	assert_int(TickBudget._bucket(1 << 40)).is_equal(TickBudget.HIST_BUCKETS - 1)


func test_counters_survive_a_closed_link_and_the_tier_bytes_count_snapshots() -> void:
	var rig: ServerRig = _rig()
	assert_int(rig.join_all()).is_less(20)
	var _s: int = rig.clients[0].send_command(Command.release(0))
	rig.step(40)
	var live: SessionStats = rig.session.stats.with_live(rig.session.peers())
	assert_int(live.bytes_out[0]).is_greater(0)
	assert_int(live.bytes_in[0]).is_greater(0)
	assert_int(live.keyframes[0]).is_equal(2)          # one join keyframe each
	assert_int(live.tier_bytes[0] + live.tier_bytes[1] + live.tier_bytes[2]).is_greater(0)
	assert_int(live.commands.size()).is_equal(1)
	assert_int(live.commands.keys()[0] >> 8).is_equal(Command.Kind.RELEASE)
	var before: int = live.bytes_out[1]
	rig.clients[1].leave()
	rig.frozen[1] = 1
	rig.step(40)
	assert_int(rig.session.peers().size()).is_equal(1)
	assert_int(rig.session.stats.bytes_out[1]).is_greater_equal(before)
	assert_int(rig.session.stats.with_live(rig.session.peers()).keyframes[0]).is_equal(2)


func test_the_metric_set_has_the_fixtures_names_and_labels() -> void:
	var rig: ServerRig = _rig()
	var _j: int = rig.join_all()
	var _s: int = rig.clients[0].send_command(Command.release(0))
	rig.step(5)
	var metrics: MatchMetrics = MatchMetrics.new()
	for _i: int in TickBudget.PHASE_COUNT + 1:
		assert_array(metrics.step(rig.session, 1000)).is_empty()
	var samples: Array[Array] = metrics.step(rig.session, 1000)
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
			ProjectSettings.globalize_path("res://").path_join(FIXTURE)))
	assert_array(_shapes(samples)).contains_exactly_in_any_order(_shapes(fixture.samples))
	for _i: int in TickBudget.PHASE_COUNT + 1:
		var _n: Array[Array] = metrics.step(rig.session, 6000)
	for s: Array in metrics.step(rig.session, 6000):
		if s[0] == "pw_bytes_in_per_s":
			assert_float(s[2]).is_greater_equal(0.0)


## "name{key=...}" per series; values only for the labels that are fixed enumerations.
func _shapes(samples: Array) -> Array[String]:
	var out: Array[String] = []
	for s: Array in samples:
		var labels: Dictionary = s[1]
		var parts: PackedStringArray = PackedStringArray()
		for key: String in labels:
			var fixed: bool = key in ["phase", "quantile", "tier", "reason"]
			var _a: bool = parts.push_back("%s=%s" % [key, labels[key] if fixed else "*"])
		var shape: String = "%s{%s}" % [s[0], ",".join(parts)]
		if not out.has(shape):
			out.append(shape)
	return out


func test_the_pusher_takes_only_local_urls() -> void:
	for url: String in ["http://127.0.0.1:32900/slots/1/metrics", "http://10.0.0.2:32900/slots/1/metrics",
			"http://[fd00::2]:32900/slots/1/metrics"]:
		assert_str(MetricsPusher.new(url, "t").error).is_empty()
	for url: String in ["https://127.0.0.1:1/x", "http://fleet.example:80/x", "http://8.8.8.8:80/x", "127.0.0.1:1/x",
			"http://127.0.0.1/x", "http://127.0.0.1.example:80/x"]:
		assert_str(MetricsPusher.new(url, "t").error).is_not_empty()
	assert_str(MetricsPusher.new("http://127.0.0.1:1/x", "").error).is_not_empty()


func test_a_push_reaches_the_agent_and_a_silent_one_times_out() -> void:
	var server: TCPServer = TCPServer.new()
	assert_int(server.listen(0, "127.0.0.1")).is_equal(OK)
	var pusher: MetricsPusher = MetricsPusher.new("http://127.0.0.1:%d/slots/1/metrics" % server.get_local_port(), "tok")
	pusher.push("{\"a\":1}".to_utf8_buffer(), 0)
	var peer: StreamPeerTCP = null
	var request: String = ""
	for _i: int in 200:
		pusher.poll(10)
		if peer == null and server.is_connection_available():
			peer = server.take_connection()
		if peer != null and peer.get_available_bytes() > 0:
			request += peer.get_utf8_string(peer.get_available_bytes())
			if request.ends_with("}"):
				var _e: Error = peer.put_data("HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n".to_utf8_buffer())
				break
		OS.delay_msec(2)
	for _i: int in 200:
		pusher.poll(20)
		if not pusher.busy():
			break
		OS.delay_msec(2)
	assert_str(request).starts_with("POST /slots/1/metrics HTTP/1.1")
	assert_str(request).contains("Authorization: Bearer tok")
	assert_int(pusher.sent).is_equal(1)
	pusher.push(PackedByteArray([1]), 0)
	pusher.poll(MetricsPusher.TIMEOUT_MS)
	assert_bool(pusher.busy()).is_false()
	assert_int(pusher.failed).is_equal(1)
	server.stop()


func test_a_match_ends_in_one_summary_line_without_a_name_or_an_address() -> void:
	var rig: ServerRig = _rig()
	var telemetry: ServerTelemetry = ServerTelemetry.new()
	telemetry.server_log.out = _capture
	telemetry.server_log.match_id = MATCH
	telemetry.replay_object = "replays/x.pwr"
	telemetry.open()
	var _j: int = rig.join_all()
	for _i: int in 30:
		rig.step()
		telemetry.poll(rig.session, null, 0)
	rig.clients[1].leave()
	rig.frozen[1] = 1
	rig.step(40)
	rig.session.phase = Protocol.SessionPhase.ENDED
	telemetry.poll(rig.session, null, 0)
	telemetry.poll(rig.session, null, 0)
	assert_int(_events("match_started").size()).is_equal(1)
	assert_int(_events("peer_joined").size()).is_equal(2)
	assert_int(_events("peer_left").size()).is_equal(1)
	var summaries: Array[Dictionary] = _events("match_summary")
	assert_int(summaries.size()).is_equal(1)
	var s: Dictionary = summaries[0]
	assert_str(s.outcome).is_equal("ended")
	assert_str(s.replay).is_equal("replays/x.pwr")
	var tick_ms: Dictionary = s.tick_ms
	assert_array(tick_ms.keys()).contains(["poll", "sim", "snapshots", "total"])
	assert_array((tick_ms.total as Dictionary).keys()).contains_exactly(["p50", "p95", "p99"])
	var players: Array = s.players
	assert_int(players.size()).is_equal(2)
	for p: Dictionary in players:
		assert_array(p.keys()).contains_exactly(["slot", "bytes_out", "bytes_in", "governor_s", "keyframe_resets",
				"strikes", "reconnects"])
		assert_float(p.bytes_out).is_greater(0.0)
	for line: String in _lines:
		assert_str(line).not_contains(NAME)
		assert_str(line).not_contains("Matti")


func _values(session: ServerSession) -> Dictionary[String, float]:
	var metrics: MatchMetrics = MatchMetrics.new()
	var samples: Array[Array] = []
	while samples.is_empty():
		samples = metrics.step(session, 1000)
	var out: Dictionary[String, float] = {}
	for s: Array in samples:
		var labels: Dictionary = s[1]
		out["%s%s" % [s[0], labels.get("tier", "")]] = s[2]
	return out


func test_snapshot_bytes_land_in_the_tier_they_were_written_in() -> void:
	var rig: ServerRig = _rig()
	var writer: SnapshotWriter = SnapshotWriter.new()
	var packets: Array[PackedByteArray] = []
	rig.session.stats.snapshot_begin()
	writer.start(1, 0, null, packets, 4)
	for tier: int in 3:                        # tier n: n + 1 words of 3 bytes, after a count and a gap byte
		assert_bool(writer.place(tier + 1, tier, 3 * (tier + 1))).is_true()
		for _i: int in tier + 1:
			writer.put_u24(0)
	var _n: int = writer.finish()
	rig.session.stats.snapshot_end()
	var values: Dictionary[String, float] = _values(rig.session)
	assert_array([values["pw_snapshot_bytesa"], values["pw_snapshot_bytesb"], values["pw_snapshot_bytesc"]]) \
			.is_equal([5.0, 8.0, 11.0])


func test_the_summary_tells_p50_p95_and_p99_apart() -> void:
	var rig: ServerRig = _rig()
	var budget: TickBudget = rig.session.budget
	for i: int in 100:                         # known sim times in us; `end` without `begin` keeps them
		budget._acc[TickBudget.Phase.SIM] = 100 if i < 90 else (5000 if i < 98 else 30000)
		budget.end()
	var sim: Dictionary = MatchSummary.fields(rig.session, Protocol.SessionPhase.ENDED, 0, "").tick_ms.sim
	assert_float(sim.p50).is_equal_approx(0.11, 0.0001)        # the buckets' upper edges, in ms
	assert_float(sim.p95).is_equal_approx(5.1, 0.0001)
	assert_float(sim.p99).is_equal_approx(31.0, 0.0001)


func test_governor_time_includes_the_critical_level() -> void:
	var rig: ServerRig = _rig()
	var _j: int = rig.join_all()
	var peer: ServerPeer = rig.session.peer_of_slot(0)
	var governed: int = 0
	for i: int in 45:
		if i == 0 or i == 15:                  # two spikes keep every 1 s window over for more than the drop span
			var _l: int = peer.governor.account(1000000)
		rig.step()
		governed += 1 if peer.governor.level != RateGovernor.Level.NORMAL else 0
	assert_int(peer.governor.level).is_equal(RateGovernor.Level.CRITICAL)
	assert_int(governed).is_greater(0)
	var players: Array = MatchSummary.fields(rig.session, Protocol.SessionPhase.ENDED, 0, "").players
	assert_float(players[0].governor_s).is_equal_approx(float(governed) / 30.0, 0.000001)


func test_the_keyframe_of_a_defeated_player_is_its_own_reason_and_no_reset() -> void:
	var log_: ServerLog = _installed()
	var t: TeamOutRig = TeamOutRig.new()
	assert_int(t.run.rig.join_all(200)).is_less(200)
	t.step(60)
	var joins: float = _values_by_reason(t.run.rig.session, "join")
	_lines.clear()
	t.kill_core(0)
	t.kill_core(3)
	t.step(40)
	assert_bool(t.peer(0).team_out and t.peer(3).team_out).is_true()
	assert_float(_values_by_reason(t.run.rig.session, "team_out")).is_equal(2.0)
	assert_float(_values_by_reason(t.run.rig.session, "join")).is_equal(joins)
	assert_int(_events("keyframe_reset").size()).is_equal(0)
	for p: Dictionary in MatchSummary.fields(t.run.rig.session, Protocol.SessionPhase.ENDED, 0, "").players:
		assert_int(p.keyframe_resets).is_equal(0)
	log_.uninstall()


func _values_by_reason(session: ServerSession, reason: String) -> float:
	var metrics: MatchMetrics = MatchMetrics.new()
	var samples: Array[Array] = []
	while samples.is_empty():
		samples = metrics.step(session, 1000)
	for s: Array in samples:
		var labels: Dictionary = s[1]
		if s[0] == "pw_keyframes_total" and labels.reason == reason:
			return s[2]
	return -1.0
