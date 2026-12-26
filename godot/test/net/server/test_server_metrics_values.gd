extends GdUnitTestSuite
## NET-35 (04 s14): the VALUES of the match counters, metric set and summary, held to counts taken independently of them
## (bytes at the transport endpoints, KEYFRAMEs the clients read, the governor's level tick by tick, TickBudget).

const REPLAY_HEADER_HASH: int = 32

var _got: Dictionary[int, int] = {}          ## client index -> payload bytes its endpoints received
var _snap: Dictionary[int, int] = {}         ## client index -> SNAPSHOT bytes past the 10-byte header
var _sent: Dictionary[int, int] = {}         ## server conn -> payload bytes the server's transport received
var _slot_of: Dictionary[int, int] = {}      ## server conn -> slot
var _step_got: int = 0
var _keyframes_read: int = 0


func before_test() -> void:
	_got.clear()
	_snap.clear()
	_sent.clear()
	_slot_of.clear()
	_step_got = 0
	_keyframes_read = 0


func _listen(ep: LocalTransport, k: int) -> void:
	var _c: int = ep.packet.connect(func(_conn: int, channel: int, bytes: PackedByteArray) -> void:
		_got[k] = _got.get(k, 0) + bytes.size()
		_step_got += bytes.size()
		if channel == Protocol.CH_EVENTS and bytes[0] == Protocol.KEYFRAME:
			_keyframes_read += 1
		if channel == Protocol.CH_SNAPSHOT and bytes[0] == Protocol.SNAPSHOT:
			_snap[k] = _snap.get(k, 0) + bytes.size() - SnapshotCodec.HEADER_BYTES)


func _listen_server(rig: ServerRig) -> void:
	var _c: int = rig.server.packet.connect(func(conn: int, _channel: int, bytes: PackedByteArray) -> void:
		_sent[conn] = _sent.get(conn, 0) + bytes.size())


func _step(rig: ServerRig, n: int = 1) -> void:
	for _i: int in n:
		rig.step()
		for p: ServerPeer in rig.session.peers():
			if p.link.slot >= 0:
				_slot_of[p.link.conn] = p.link.slot


func _received_by_server(slot: int) -> int:
	var total: int = 0
	for conn: int in _sent:
		if _slot_of.get(conn, -1) == slot:
			total += _sent[conn]
	return total


static func _world(darts: int) -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	for i: int in darts:
		var team: int = i % 2
		var _d: int = WorldTestKit.spawn(w, &"dart", team, team,
				WorldTestKit.at(250.0, 700.0 * float(i)), Vector3(0.0, 0.0, 30.0))
	return w


## Two clients on slots 0 and 1, every byte counted from the HELLO on.
func _rig(darts: int = 4) -> ServerRig:
	var rig: ServerRig = ServerRig.new(_world(darts), WorldTestKit.content())
	_listen_server(rig)
	for slot: int in 2:
		var _cs: ClientSession = rig.add_client(slot, slot)
		_listen(rig.endpoints[slot], slot)
	return rig


## "name" or "name{k=v,...}" -> value, one whole set built at `now_ms`.
func _metric_set(metrics: MatchMetrics, session: ServerSession, now_ms: int) -> Dictionary[String, float]:
	var samples: Array[Array] = []
	while samples.is_empty():
		samples = metrics.step(session, now_ms)
	var out: Dictionary[String, float] = {}
	for s: Array in samples:
		var labels: Dictionary = s[1]
		var parts: PackedStringArray = PackedStringArray()
		for key: String in labels:
			var _a: bool = parts.push_back("%s=%s" % [key, labels[key]])
		var id: String = s[0] if parts.is_empty() else "%s{%s}" % [s[0], ",".join(parts)]
		out[id] = s[2]
	return out


func _summary(session: ServerSession) -> Dictionary:
	return MatchSummary.fields(session, Protocol.SessionPhase.ENDED, 0, "")


func _player(summary: Dictionary, slot: int) -> Dictionary:
	for p: Dictionary in summary.players:
		if p.slot == slot:
			return p
	return {}


func test_bytes_in_and_out_and_snapshot_bytes_equal_what_crossed_the_transport() -> void:
	var rig: ServerRig = _rig()
	var _j: int = rig.join_all()
	var metrics: MatchMetrics = MatchMetrics.new()
	_step(rig, 20)
	var first: Dictionary[String, float] = _metric_set(metrics, rig.session, 1000)
	var mark: Array[int] = [_received_by_server(0), _received_by_server(1)]
	var window: Array[int] = []
	var _s: int = rig.clients[0].send_command(Command.release(0))   # a COMMAND_RESULT back, past ServerPeer.send
	for _i: int in RateGovernor.WINDOW_TICKS:
		_step_got = 0
		var before: int = _got[0]
		_step(rig)
		window.append(_got[0] - before)
	var second: Dictionary[String, float] = _metric_set(metrics, rig.session, 3000)
	var last_second: int = 0
	for b: int in window:
		last_second += b
	assert_float(second["pw_bytes_out_per_s{slot=0}"]).is_equal(float(last_second))
	for slot: int in 2:
		assert_float(second["pw_bytes_in_per_s{slot=%d}" % slot]).is_equal(
				float(_received_by_server(slot) - mark[slot]) / 2.0)
		assert_int(_received_by_server(slot)).is_greater(mark[slot])
		var p: Dictionary = _player(_summary(rig.session), slot)
		assert_int(p.bytes_out).is_equal(_got[slot])
		assert_int(p.bytes_in).is_equal(_received_by_server(slot))
	var tiers: float = 0.0
	for tier: String in SessionStats.TIERS:
		tiers += second["pw_snapshot_bytes{tier=%s}" % tier]
	assert_float(tiers).is_equal(float(_snap[0] + _snap[1]))
	assert_float(tiers).is_greater(0.0)
	assert_float(first["pw_bytes_in_per_s{slot=0}"]).is_equal(0.0)          # no earlier set to take a rate from
	var commands: Array[String] = []
	for id: String in second:
		if id.begins_with("pw_commands_total"):
			commands.append("%s %d" % [id, int(second[id])])
	assert_array(commands).is_equal(["pw_commands_total{kind=release,result=rejected_dead} 1"])
	assert_float(second["pw_entities"]).is_equal(4.0)
	assert_float(second["pw_projectiles"]).is_equal(0.0)
	assert_float(second["pw_clients"]).is_equal(2.0)
	rig.session.peers()[1].spectating = true
	assert_float(_metric_set(metrics, rig.session, 4000)["pw_clients"]).is_equal(1.0)


func test_tick_times_are_the_budgets_in_milliseconds() -> void:
	var rig: ServerRig = _rig()
	var _j: int = rig.join_all()
	_step(rig, 40)
	var set_: Dictionary[String, float] = _metric_set(MatchMetrics.new(), rig.session, 1000)
	var summary: Dictionary = _summary(rig.session)
	var budget: TickBudget = rig.session.budget
	for phase: int in TickBudget.PHASE_COUNT + 1:
		var phase_name: String = TickBudget.NAMES[phase] if phase < TickBudget.PHASE_COUNT else "total"
		for q: float in [0.5, 0.95, 0.99]:
			assert_float(set_["pw_tick_ms{phase=%s,quantile=%s}" % [phase_name, str(q)]]).is_equal_approx(
					float(budget.percentile_us(phase, q)) / 1000.0, 0.000001)
		assert_float(summary.tick_ms[phase_name].p95).is_equal_approx(
				float(budget.match_percentile_us(phase, 0.95)) / 1000.0, 0.000001)
	assert_float(set_["pw_tick_ms{phase=total,quantile=0.5}"]).is_between(0.001, 1000.0)


func test_governor_level_and_time_rtt_and_loss_are_the_links() -> void:
	var rig: ServerRig = _rig()
	var _j: int = rig.join_all()
	var model: FaultModel = FaultModel.new()
	model.latency_ms = 40.0
	rig.server.set_fault_model(model)
	_step(rig, 10)
	var p0: ServerPeer = rig.session.peer_of_slot(0)
	var metrics: MatchMetrics = MatchMetrics.new()
	var clean: Dictionary[String, float] = _metric_set(metrics, rig.session, 1000)
	p0.governor.link_state(0, true)                        # what a backlogged WebSocket reports
	var governed: int = 0
	for _i: int in 45:
		_step(rig)
		governed += 1 if p0.governor.level != RateGovernor.Level.NORMAL else 0
	assert_int(governed).is_equal(45)
	var lossy: FaultModel = FaultModel.new()
	lossy.latency_ms = 40.0
	lossy.loss = 1.0
	rig.server.set_fault_model(lossy, true, false)
	_step(rig, 3)
	governed += 3
	var set_: Dictionary[String, float] = _metric_set(metrics, rig.session, 3000)
	for slot: int in 2:
		assert_float(clean["pw_rtt_ms{slot=%d}" % slot]).is_equal(80.0)
		assert_float(clean["pw_loss_pct{slot=%d}" % slot]).is_equal(0.0)
		assert_float(clean["pw_governor_level{slot=%d}" % slot]).is_equal(0.0)
		assert_float(set_["pw_loss_pct{slot=%d}" % slot]).is_equal(100.0)
	assert_float(set_["pw_governor_level{slot=0}"]).is_equal(1.0)
	assert_float(set_["pw_governor_level{slot=1}"]).is_equal(0.0)
	var summary: Dictionary = _summary(rig.session)
	assert_float(_player(summary, 0).governor_s).is_equal_approx(float(governed) / 30.0, 0.000001)
	assert_float(_player(summary, 1).governor_s).is_equal(0.0)
	assert_float(summary.governor_s).is_equal_approx(float(governed) / 30.0, 0.000001)


## One short match: two strikes, a requested KEYFRAME, two stale acks, a reconnect by secret and a slot that changes hands.
func test_strikes_keyframes_reconnects_and_a_changed_hand_add_up_per_slot() -> void:
	var r: ReconnectRig = ReconnectRig.new(_world(4))
	var rig: ServerRig = r.rig
	_listen_server(rig)
	for slot: int in 2:
		var _cs: ClientSession = r.add_client(slot, slot)
		_listen(rig.endpoints[slot], slot)
	rig.clients[0].reconnect.connectors[0] = func() -> Transport:
		var ep: LocalTransport = r.connector(0)
		if ep != null:
			_listen(ep, 0)
		return ep
	var _j: int = rig.join_all(200)
	_step(rig, 20)
	for _i: int in 2:
		rig.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, PackedByteArray([0xEF]), true)
	rig.endpoints[1].send(LocalTransport.CLIENT_CONN, Protocol.channel_of(Protocol.REQUEST_KEYFRAME),
			PackedByteArray([Protocol.REQUEST_KEYFRAME, Protocol.KeyframeRequest.DESYNC]), true)
	_step(rig, 20)
	for _i: int in 2:                                       # acks stop twice: one stale-ack KEYFRAME each time
		rig.frozen[1] = 1
		_step(rig, KeyframePolicy.STALE_TICKS * 2)
		rig.frozen[1] = 0
		_step(rig, 20)
	r.cut(0)
	var took: int = 0
	while rig.clients[0].state != ClientSession.State.PLAYING or took < 5:
		_step(rig)
		took += 1
		assert_int(took).is_less(200)
	_step(rig, 5)
	rig.clients[1].leave(Protocol.LeaveReason.QUIT)
	rig.frozen[1] = 1
	_step(rig, 3)
	var heir: ClientSession = rig.add_client(1, 1, false)
	_listen(rig.endpoints[2], 2)
	for _i: int in 100:
		if heir.state != ClientSession.State.PLAYING:
			_step(rig)
	_step(rig, 5)
	var summary: Dictionary = _summary(rig.session)
	var set_: Dictionary[String, float] = _metric_set(MatchMetrics.new(), rig.session, 1000)
	assert_float(set_["pw_keyframes_total{reason=stale_ack}"]).is_equal(2.0)
	assert_float(set_["pw_keyframes_total{reason=request}"]).is_equal(1.0)
	assert_int(rig.session.peers().size()).is_equal(2)
	assert_float(set_["pw_strikes_total"]).is_equal(2.0)
	var zero: Dictionary = _player(summary, 0)
	var one: Dictionary = _player(summary, 1)
	assert_array([zero.strikes, zero.keyframe_resets, zero.reconnects]).is_equal([2, 0, 1])
	assert_array([one.strikes, one.keyframe_resets, one.reconnects]).is_equal([0, 3, 1])
	assert_array([summary.strikes, summary.keyframe_resets, summary.reconnects]).is_equal([2, 3, 2])
	assert_int(one.bytes_out).is_equal(_got[1] + _got[2])   # both holders of slot 1
	# join KEYFRAMEs: two first joins, the reconnect and the new holder of slot 1
	assert_float(set_["pw_keyframes_total{reason=join}"]).is_equal(4.0)
	assert_int(_keyframes_read).is_equal(7)


## The reviewer's case: the old link dropped, the player returns with a new join token and no secret.
func test_a_return_with_a_new_join_token_is_a_reconnect() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var r: ReconnectRig = ReconnectRig.new(_world(4))
	r.rig.session.add_human_seat(2, 1)
	r.rig.session.tokens = JoinTokenKit.verifier(d)
	var at: int = int(d["issued_at"]) + 10
	r.rig.session.tokens.unix_time = func() -> int: return at
	var first: ClientSession = _join_with(r, JoinTokenKit.bytes(d, "player"))
	assert_int(_player_reconnects(r.rig.session, 2)).is_equal(0)
	r.rig.server.close(1, Transport.DisconnectReason.TIMEOUT)
	for _i: int in 5:
		r.rig.clock.advance_tick()
		r.rig.session.tick()
	assert_int(r.rig.session.peers().size()).is_equal(0)
	assert_int(first.welcome.slot).is_equal(2)
	var claims: JoinToken = JoinToken.decode(JoinTokenKit.bytes(d, "player"))
	claims.nonce[0] = claims.nonce[0] ^ 1
	var second: ClientSession = _join_with(r, claims.encode(JoinTokenKit.key(d, "current")))
	assert_int(second.state).is_equal(ClientSession.State.PLAYING)
	assert_int(_player_reconnects(r.rig.session, 2)).is_equal(1)


func _join_with(r: ReconnectRig, token: PackedByteArray) -> ClientSession:
	var cs: ClientSession = r.hello_as(0, PackedByteArray(), token, 0)
	for _i: int in 60:
		r.rig.clock.advance_tick()
		r.rig.session.tick()
		cs.tick()
		if cs.state == ClientSession.State.LOADING:
			cs.mark_loaded(cs.welcome.map_hash)
	return cs


func _player_reconnects(session: ServerSession, slot: int) -> int:
	return session.stats.with_live(session.peers()).reconnects[slot]


# SnapshotWriter.tier_bytes is process-wide: each session takes its own difference around its SNAPSHOT phase.

func _tier_sum(session: ServerSession) -> int:
	return session.stats.tier_bytes[0] + session.stats.tier_bytes[1] + session.stats.tier_bytes[2]


func test_two_sessions_in_one_process_each_count_their_own_snapshot_bytes() -> void:
	var a: ServerRig = _rig(2)
	var b: ServerRig = ServerRig.new(_world(6), WorldTestKit.content())
	for slot: int in 2:
		var _cs: ClientSession = b.add_client(slot, slot)
		_listen(b.endpoints[slot], slot + 2)
	for _i: int in 60:
		a.step()
		b.step()
	assert_int(_tier_sum(a.session)).is_equal(_snap[0] + _snap[1])
	assert_int(_tier_sum(b.session)).is_equal(_snap[2] + _snap[3])
	assert_int(_tier_sum(a.session)).is_greater(0)
	assert_int(_tier_sum(b.session)).is_not_equal(_tier_sum(a.session))


func test_the_replay_writers_encode_is_not_counted() -> void:
	var rig: ServerRig = _rig()
	var header: ReplayHeader = ReplayHeader.new()
	var _r: int = header.content_hash.resize(REPLAY_HEADER_HASH)
	rig.session.replay = ReplayWriter.new()
	assert_int(rig.session.replay.open_memory(header)).is_equal(OK)
	var before: int = SnapshotWriter.tier_bytes[0] + SnapshotWriter.tier_bytes[1] + SnapshotWriter.tier_bytes[2]
	var _j: int = rig.join_all()
	rig.step(60)
	var after: int = SnapshotWriter.tier_bytes[0] + SnapshotWriter.tier_bytes[1] + SnapshotWriter.tier_bytes[2]
	assert_int(_tier_sum(rig.session)).is_equal(_snap[0] + _snap[1])
	assert_int(after - before).is_greater(_tier_sum(rig.session))          # the writer did encode
	assert_int(rig.session.replay.frames_written).is_greater(0)
	var _file: PackedByteArray = rig.session.replay.finish(PackedByteArray(), rig.world.tick())   # flushes the gzip
	assert_int(rig.session.replay.bytes_out).is_greater(0)
	assert_float(_metric_set(MatchMetrics.new(), rig.session, 1000)["pw_replay_bytes"]).is_equal(
			float(rig.session.replay.bytes_out))


func test_a_refused_push_is_logged_once_a_minute() -> void:
	var lines: Array[String] = []
	Log.set_sink(func(_level: int, _tag: StringName, msg: String) -> void: lines.append(msg))
	var server: TCPServer = TCPServer.new()
	assert_int(server.listen(0, "127.0.0.1")).is_equal(OK)
	var pusher: MetricsPusher = MetricsPusher.new("http://127.0.0.1:%d/slots/1/metrics" % server.get_local_port(), "tok")
	for now: int in [0, 100, MetricsPusher.WARN_MS]:
		_refused(server, pusher, now)
	Log.set_sink(Callable())
	server.stop()
	assert_int(pusher.failed).is_equal(3)
	assert_array(lines).is_equal(["metric push failed (HTTP status 401), 1 so far",
			"metric push failed (HTTP status 401), 3 so far"])


func _refused(server: TCPServer, pusher: MetricsPusher, now: int) -> void:
	pusher.push("{}".to_utf8_buffer(), now)
	var peer: StreamPeerTCP = null
	var request: String = ""
	var answered: bool = false
	for _i: int in 500:
		pusher.poll(now)
		if peer == null and server.is_connection_available():
			peer = server.take_connection()
		if peer != null and not answered and peer.get_available_bytes() > 0:
			request += peer.get_utf8_string(peer.get_available_bytes())
			if request.ends_with("{}"):
				answered = true
				var _e: Error = peer.put_data("HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n".to_utf8_buffer())
		if not pusher.busy():
			return
		OS.delay_msec(2)
