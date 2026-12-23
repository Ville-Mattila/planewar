extends GdUnitTestSuite
## NET-18 perf note (R0 B.22 A-115): the prediction share of the 03 s10.2 row "ClientSession.tick (decode + NetSimView +
## prediction) 1.0 ms per 30 Hz tick" PC (R0 C1-23). Prediction.update per tick (ClientSession.predict_us) for a
## possessed Dart at the TARGET preset (100 ms RTT; every correction replays the ticks predicted past the snapshot) through
## full-stick turns, and for an auto-docking Dart (Assist.auto_dock in every predicted and replayed tick). The decode +
## NetSimView share is test_client_session_perf on the canonical scene; the PR sums the two p95s. Timing is report-only
## off the pinned runner (PerfGate, A-97); the work counters are hard.

const CITE: String = "03 s10.2 ClientSession.tick 1.0 ms PC (R0 C1-23), prediction share"
const TICKS: int = 450
## Seeds whose TARGET link costs corrections in both runs (measured: 0.43 replayed steps per tick in flight, 60 steps in the
## dock run), and the floors below which the rows would no longer time a replay.
const FLIGHT_SEED: int = 2
const DOCK_SEED: int = 3
const FLIGHT_REPLAY_FLOOR: int = 90
const DOCK_REPLAY_FLOOR: int = 30


func _measure(r: PredictionRig, input: Callable) -> PackedInt64Array:
	var us: PackedInt64Array = PackedInt64Array()
	for k: int in TICKS:
		r.fly(input.call(k))
		var _a: bool = us.push_back(r.cs.predict_us)
	return us


func test_prediction_update_cost_in_flight_and_auto_dock() -> void:
	var w: SimWorld = WorldTestKit.world()
	var id: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0), Vector3(0.0, 110.0, 0.0))
	var r: PredictionRig = PredictionRig.new(w, FaultModel.preset(FaultModel.Preset.TARGET, FLIGHT_SEED))
	assert_bool(r.join()).is_true()
	assert_bool(r.possess(id)).is_true()
	var fly: PackedInt64Array = _measure(r, PredictionRig.stick)
	var p: Prediction = r.cs.prediction
	var replay_per_tick: float = float(p.stats.replayed) / float(TICKS)
	var d: SimWorld = WorldTestKit.world()
	var pad: int = DockingTestKit.pad(d)
	var dart: int = DockingTestKit.ship_over(d, &"dart", 0, 0, pad, 80.0, 20.0)
	var q: PredictionRig = PredictionRig.new(d, FaultModel.preset(FaultModel.Preset.TARGET, DOCK_SEED))
	assert_bool(q.join(120)).is_true()
	assert_bool(q.possess(dart, 40, DockingTestKit.pose.bind(d, dart, pad, 80.0, 20.0, Vector3.ZERO))).is_true()
	var dock: PackedInt64Array = _measure(q, func(_k: int) -> PilotInput:
		var i: PilotInput = PilotInput.new()
		i.buttons = PilotInput.DOCK
		return i)
	var f95: float = PredictionRig.pct(_f(fly), 0.95)
	var d95: float = PredictionRig.pct(_f(dock), 0.95)
	print("PERF_REPORT name=test_prediction_perf.flight p50_us=%.0f p95_us=%.0f replayed_per_tick=%.2f corrections=%d" % [
			PredictionRig.pct(_f(fly), 0.5), f95, replay_per_tick, p.stats.corrections])
	print("PERF_REPORT name=test_prediction_perf.auto_dock p50_us=%.0f p95_us=%.0f assist_ticks=%d replayed=%d" % [
			PredictionRig.pct(_f(dock), 0.5), d95, q.cs.prediction.stats.assist_ticks, q.cs.prediction.stats.replayed])
	assert_bool(PerfGate.check("test_prediction_perf.flight_p95", f95, 1000.0, CITE)).is_true()
	assert_bool(PerfGate.check("test_prediction_perf.auto_dock_p95", d95, 1000.0, CITE)).is_true()
	assert_int(p.stats.reconciles).is_greater(TICKS / 3)                   # work counters
	assert_int(q.cs.prediction.stats.assist_ticks).is_greater(100)
	assert_int(p.stats.replayed).is_greater_equal(FLIGHT_REPLAY_FLOOR)     # else pick a seed that loses inputs again
	assert_int(q.cs.prediction.stats.replayed).is_greater_equal(DOCK_REPLAY_FLOOR)


static func _f(v: PackedInt64Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	for x: int in v:
		var _a: bool = out.push_back(float(x))
	return out
