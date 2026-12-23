extends GdUnitTestSuite
## NET-46 (from NET-18, 04 s2.3): a doctrine-modified ship predicts with the resolved defs, whether the client learned
## the doctrine from WELCOME or from LOBBY_STATE(REVEALED). Same flight as test_prediction.gd (full-stick Dart, 150 ms
## RTT), flown by a `vanguard` player: p95 < 1 m and no more corrections than the base-def flight. The control run, a
## client that never learns the doctrine and predicts with base defs, shows the flight can tell them apart.

const FLY_TICKS: int = 300
const VANGUARD: int = 0                      ## doctrines.json index

enum Learns { WELCOME, REVEAL, NEVER }


static func _rtt150() -> FaultModel:
	var m: FaultModel = FaultModel.new()
	m.latency_ms = 75.0
	return m


func _run(doctrine: StringName, how: Learns) -> PredictionRig:
	var w: SimWorld = WorldTestKit.world()
	w.add_player(0, 0, doctrine, PlayerTable.KIND_HUMAN)
	var id: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0), Vector3(0.0, 110.0, 0.0))
	var r: PredictionRig = PredictionRig.new(w, _rtt150())
	if how != Learns.WELCOME:                  # WELCOME before the reveal: hidden
		r.rig.session.phase = Protocol.SessionPhase.LOBBY
		r.rig.step(8)
		assert_array(Array(r.cs.welcome.player_doctrine)).contains_exactly([Protocol.DOCTRINE_HIDDEN])
		r.rig.session.phase = Protocol.SessionPhase.PLAYING
	assert_bool(r.join()).is_true()
	if how == Learns.REVEAL:
		var s: LobbyState = LobbyState.new()
		s.revealed = true
		s.add(0, Protocol.LOBBY_SLOT_LOCKED | Protocol.LOBBY_SLOT_CONNECTED, VANGUARD)
		r.rig.server.send(r.rig.session.peer_of_slot(0).link.conn, Protocol.CH_CONTROL, LobbyState.encode(s), true)
		r.rig.step(8)
	assert_bool(r.possess(id)).is_true()
	for k: int in FLY_TICKS:
		r.fly(PredictionRig.stick(k))
		assert_bool(w.view().alive(id)).is_true()
	return r


func _p95(r: PredictionRig) -> float:
	return PredictionRig.pct(r.first_errors(r.cs.prediction.first_input_tick + 1), 0.95)


func test_a_doctrine_ship_predicts_with_the_resolved_defs() -> void:
	assert_str(String(WorldTestKit.content().doctrines[VANGUARD].id)).is_equal("vanguard")
	var base: PredictionRig = _run(&"", Learns.WELCOME)
	var welcome: PredictionRig = _run(&"vanguard", Learns.WELCOME)
	var reveal: PredictionRig = _run(&"vanguard", Learns.REVEAL)
	var blind: PredictionRig = _run(&"vanguard", Learns.NEVER)
	for r: PredictionRig in [welcome, reveal]:
		var p: Prediction = r.cs.prediction
		assert_float(_p95(r)).is_less(1.0)
		assert_int(p.stats.hard_snaps).is_equal(0)
		assert_int(p.stats.corrections).is_less_equal(base.cs.prediction.stats.corrections + 2)
	print("PREDICT doctrine p95 base=%.3f welcome=%.3f reveal=%.3f unknown=%.3f corrections %d/%d/%d/%d" % [_p95(base),
			_p95(welcome), _p95(reveal), _p95(blind), base.cs.prediction.stats.corrections,
			welcome.cs.prediction.stats.corrections, reveal.cs.prediction.stats.corrections, blind.cs.prediction.stats.corrections])
	assert_int(blind.cs.prediction.stats.corrections).is_greater(reveal.cs.prediction.stats.corrections)
