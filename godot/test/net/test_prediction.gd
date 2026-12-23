extends GdUnitTestSuite
## NET-18 prediction_test (04 s5.2-s5.3, 01 s8.3 S-NET-1 row): a possessed Dart at ~110 m/s flown through full-stick
## turns by a client over LocalTransport with a FaultModel; reconciliation error p95 < 1 m and no hard snap, at the
## TARGET preset, at a clean 150 ms RTT and at 150 ms RTT with 3 % loss (04 s5.3); the towing Hauler (R0 A-178); stale-epoch inputs die at the server.

const FLY_TICKS: int = 600
const SalvageKit: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")


static func _dart(w: SimWorld) -> int:
	return WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0), Vector3(0.0, 110.0, 0.0))


static func _rtt150() -> FaultModel:
	var m: FaultModel = FaultModel.new()
	m.latency_ms = 75.0
	return m


func _run(model: FaultModel) -> PredictionRig:
	var w: SimWorld = WorldTestKit.world()
	var id: int = _dart(w)
	var r: PredictionRig = PredictionRig.new(w, model)
	assert_bool(r.join()).is_true()
	assert_bool(r.possess(id)).is_true()
	for k: int in FLY_TICKS:
		r.fly(PredictionRig.stick(k))
		assert_bool(w.view().alive(id)).is_true()
	return r


## Prints the counters; returns the p95 of |predicted - server truth| at the reconciled ticks.
func _report(name: String, r: PredictionRig) -> float:
	var p: Prediction = r.cs.prediction
	var truth: PackedFloat32Array = r.first_errors(p.first_input_tick + 1)
	print("PREDICT %s truth_p95=%.3f reconciles=%d corrections=%d snaps=%d replayed=%d p50=%.3f p95=%.3f max=%.3f lead=%.2f rej_epoch=%d late=%d" % [
		name, PredictionRig.pct(truth, 0.95), p.stats.reconciles, p.stats.corrections, p.stats.hard_snaps, p.stats.replayed, PredictionRig.pct(p.stats.errors, 0.5),
		PredictionRig.pct(p.stats.errors, 0.95), PredictionRig.pct(p.stats.errors, 1.0), r.cs.clock.lead,
		r.rig.session.peer_of_slot(0).inputs.rejected_epoch, r.rig.session.peer_of_slot(0).inputs.late])
	assert_int(truth.size()).is_greater(p.stats.reconciles / 2)
	return PredictionRig.pct(truth, 0.95)


func test_dart_full_stick_at_150ms_rtt_p95_under_1m_no_hard_snap() -> void:
	var r: PredictionRig = _run(_rtt150())
	assert_float(_report("rtt150", r)).is_less(1.0)
	var p: Prediction = r.cs.prediction
	assert_int(p.stats.reconciles).is_greater(FLY_TICKS / 2)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(1.0)


## The 04 s5.3 pass criterion of S-NET-1: 150 ms RTT with 3 % loss (each direction, unreliable channels).
func test_dart_full_stick_at_150ms_rtt_with_3_percent_loss_p95_under_1m_no_hard_snap() -> void:
	var m: FaultModel = _rtt150()
	m.loss = 0.03
	m.seed_value = 11
	var r: PredictionRig = _run(m)
	assert_float(_report("rtt150_loss3", r)).is_less(1.0)
	var p: Prediction = r.cs.prediction
	assert_int(p.stats.reconciles).is_greater(FLY_TICKS / 2)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(1.0)


func test_dart_full_stick_at_target_preset_p95_under_1m_no_hard_snap() -> void:
	var r: PredictionRig = _run(FaultModel.preset(FaultModel.Preset.TARGET, 11))
	assert_float(_report("target", r)).is_less(1.0)
	var p: Prediction = r.cs.prediction
	assert_int(p.stats.reconciles).is_greater(FLY_TICKS / 3)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(1.0)


## R0 A-178: a Hauler possessed while already towing (the TETHERED pair was never seen: it hooked before the client
## joined), flown through full-stick turns, one drop and one DOCK hook; rate_mult follows the pilot block's TOWING bit.
func test_towing_hauler_through_turns_a_drop_and_a_hook_p95_under_1m_no_hard_snap() -> void:
	var w: SimWorld = WorldTestKit.world()
	var id: int = WorldTestKit.spawn(w, &"hauler", 0, 0, WorldTestKit.at(500.0), Vector3(0.0, 40.0, 0.0))
	var h: int = EntityId.slot(id)
	var ws: int = SalvageKit.wreck_at(w, &"dart", 60.0, w.store().pos[h] - w.store().up[h] * 20.0)
	w.store().fwd[ws] = Sphere.tangent_frame(w.store().pos[ws]).y
	assert_int(w.economy().salvage.try_attach(h, ws)).is_equal(Salvage.Hook.OK)
	var r: PredictionRig = PredictionRig.new(w, _rtt150())
	assert_bool(r.join()).is_true()
	assert_bool(r.possess(id)).is_true()
	var p: Prediction = r.cs.prediction
	for k: int in 240:
		r.fly(PredictionRig.stick(k))
	assert_float(p.rate_mult_at(p.newest)).is_equal(WorldTestKit.content().flight_common.tow_turn_rate_mult)
	assert_int(r.cs.view().link(w.store().id_of(ws))).is_equal(0)          # no pair seen: the bit alone drives it
	assert_int(w.economy().salvage.drop(h)).is_equal(1)
	for k: int in 60:
		r.fly(PredictionRig.stick(k + 240))
	assert_float(p.rate_mult_at(p.newest)).is_equal(1.0)
	var cruise: PilotInput = PilotInput.new()
	cruise.thrust = 0.6
	for _k: int in 30:
		r.fly(cruise)
	var ahead: int = SalvageKit.wreck_at(w, &"dart", 60.0, w.store().pos[h] + w.store().vel[h] * (25.0 / 30.0))
	w.store().fwd[ahead] = Sphere.tangent_frame(w.store().pos[ahead]).y
	var dock: PilotInput = PilotInput.new()
	dock.thrust = cruise.thrust
	dock.buttons = PilotInput.DOCK
	for k: int in 40:
		r.fly(cruise if k < 18 else dock)
	assert_int(w.store().link[ahead]).is_equal(id)
	assert_int(p.stats.claims).is_equal(1)
	for k: int in 120:
		r.fly(PredictionRig.stick(k))
	assert_float(p.rate_mult_at(p.newest)).is_equal(WorldTestKit.content().flight_common.tow_turn_rate_mult)
	assert_float(_report("tow", r)).is_less(1.0)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(1.0)
