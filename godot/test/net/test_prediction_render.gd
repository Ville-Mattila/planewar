extends GdUnitTestSuite
## NET-18 render smoothness (04 s5.2 render_state, R0 C1-07): the possessed Dart flown at the TARGET preset (100 ms one
## way, jitter, 3 % loss, 1 % reorder) and presented at 60 fps (two render frames per 30 Hz tick, alpha 0 and 0.5). The
## per-frame displacement of render_state varies by less than 10 % (coefficient of variation over 10 s of cruise), and
## no frame-to-frame step deviates from its neighbours by more than 10 % of the mean step.

const WARM_TICKS: int = 150
const MEASURE_TICKS: int = 300


func test_render_displacement_at_60fps_varies_under_10_percent() -> void:
	var w: SimWorld = WorldTestKit.world()
	var id: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0), Vector3(0.0, 110.0, 0.0))
	var r: PredictionRig = PredictionRig.new(w, FaultModel.preset(FaultModel.Preset.TARGET, 23))
	assert_bool(r.join()).is_true()
	assert_bool(r.possess(id)).is_true()
	var p: Prediction = r.cs.prediction
	var cruise: PilotInput = PilotInput.new()
	cruise.thrust = 0.7
	cruise.yaw = 0.15
	for _k: int in WARM_TICKS:
		r.fly(cruise)
	var pos: PackedVector3Array = PackedVector3Array()
	for _k: int in MEASURE_TICKS:
		r.fly(cruise)
		var _a: bool = pos.push_back(p.render_state(0.0).p)
		var _b: bool = pos.push_back(p.render_state(0.5).p)
	var d: PackedFloat32Array = PackedFloat32Array()
	for i: int in range(1, pos.size()):
		var _c: bool = d.push_back(pos[i].distance_to(pos[i - 1]))
	var mean: float = 0.0
	for x: float in d:
		mean += x
	mean /= float(d.size())
	var v: float = 0.0
	var worst: float = 0.0
	for i: int in d.size():
		v += (d[i] - mean) * (d[i] - mean)
		if i > 0 and i < d.size() - 1:
			worst = maxf(worst, absf(d[i] - 0.5 * (d[i - 1] + d[i + 1])))
	var cv: float = sqrt(v / float(d.size())) / mean
	print("PREDICT render mean_step=%.3f m cv=%.4f worst_local=%.4f corrections=%d snaps=%d" % [mean, cv, worst / mean,
			p.stats.corrections, p.stats.hard_snaps])
	assert_float(mean).is_greater(1.0)                                     # ~110 m/s at 60 fps
	assert_float(cv).is_less(0.1)
	assert_float(worst / mean).is_less(0.1)
	assert_int(p.stats.hard_snaps).is_equal(0)
