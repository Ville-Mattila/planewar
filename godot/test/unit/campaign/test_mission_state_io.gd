extends GdUnitTestSuite
## GD-64 (R0 B.41 A-196 (4)): `MissionRuntime.serialize` / `deserialize` carry every piece of state, refuse foreign bytes untouched.

const OBJECTIVES: Array = [
	{"kind": "REACH_GATES", "params": {"features": ["gate_a", "gate_b"], "radius_m": 50}},
	{"kind": "DESTROY", "params": {"def": "dart", "count": 2}},
	{"kind": "INCOME_RATE", "params": {"per_min": 100}},
	{"kind": "CAMERA_TIER", "params": {"tier": "tactical"}},
	{"kind": "SURVIVE_UNTIL", "params": {"s": 30}},
]
const FAIL: Array = [{"kind": "ENEMY_DELIVERS", "params": {"def": "harvester", "count": 3}}, {"kind": "POWER_BELOW", "params": {"ratio": 0.5, "seconds": 20}}]
const EXTRA: Dictionary = {"triggers": [{"at_s": 0, "do": "DIALOGUE", "key": "campaign_x.a"}, {"at_s": 2, "do": "DIALOGUE", "key": "campaign_x.b"}]}


func _harness(extra: Dictionary = EXTRA) -> MissionHarness:
	return MissionHarness.make(OBJECTIVES, FAIL, extra)


# Half-way through everything: one gate passed, one kill, an income window, a carried load, low power, a dialogue waiting.
func _played() -> MissionHarness:
	var h: MissionHarness = _harness()
	h.runtime.set_assists(PackedStringArray(["economy", "pilot"]))
	h.view.add(1, MissionHarness.DART, 0, 0, Vector3(0.0, 0.0, 6100.0))
	h.view.set_field(1, "poss", 0)
	h.view.add(2, MissionHarness.DART, 1, 1)
	h.view.add(3, MissionHarness.DART, 1, 1)
	h.view.add(4, MissionHarness.HARVESTER, 1, 1)
	h.view.set_field(4, "cargo", 80.0)
	h.view.stock[0] = Vector3(100.0, 0.0, 0.3)
	h.step([], 5)
	h.view.kill(2)
	h.view.stock[0] = Vector3(160.0, 0.0, 0.3)
	h.runtime.on_camera_tier(&"tactical")
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 2, 1, 1))
	return h


func _loaded(h: MissionHarness) -> MissionHarness:
	var o: MissionHarness = _harness()
	assert_bool(o.runtime.deserialize(h.runtime.serialize())).is_true()
	o.view = h.view
	return o


func test_a_round_trip_keeps_every_state() -> void:
	var h: MissionHarness = _played()
	var o: MissionHarness = _loaded(h)
	assert_bool(o.runtime.serialize() == h.runtime.serialize()).is_true()
	for i: int in OBJECTIVES.size():
		assert_int(o.state(i).status).is_equal(h.state(i).status)
		assert_float(o.state(i).progress).is_equal(h.state(i).progress)
	assert_int(o.state(0).index).is_equal(1)
	assert_int(o.state(1).count).is_equal(1)
	assert_int(o.state(3).status).is_equal(ObjectiveState.Status.DONE)
	assert_float(o.state(3).done_at_s).is_greater(0.0)                             # the `after` entries count from it
	assert_float(o.state(3).done_at_s).is_equal(h.state(3).done_at_s)
	assert_float(o.state(2).acc_s).is_equal(60.0)                                  # Ore earned in the open INCOME_RATE window
	assert_float(o.runtime._fails[1].acc_s).is_greater(0.0)                        # seconds of low power
	assert_float(o.runtime._fails[1].acc_s).is_equal(h.runtime._fails[1].acc_s)
	assert_float(o.runtime.elapsed_s()).is_equal(h.runtime.elapsed_s())
	assert_bool(o.runtime.assist_used()).is_true()
	assert_array(Array(o.runtime.take_dialogue())).is_equal(["campaign_x.a"])


# The snapshot, the clocks and the fired triggers go on as in the original; the Adjutant command is not sent twice.
func test_the_loaded_runtime_goes_on_like_the_original() -> void:
	var h: MissionHarness = _played()
	var o: MissionHarness = _loaded(h)
	h.view.kill(3)
	for k: int in 90:
		h.view.now += 1
		var ev: Array[SimEvent] = MissionHarness.ev(SimEvent.Kind.DEATH, 3, 1, 1) if k == 0 else ([] as Array[SimEvent])
		if k == 10:
			h.view.set_field(4, "cargo", 0.0)
		h.runtime.on_tick(h.view, ev)
		o.runtime.on_tick(h.view, ev)
	assert_bool(o.runtime.serialize() == h.runtime.serialize()).is_true()
	assert_int(o.state(1).status).is_equal(ObjectiveState.Status.DONE)             # its victim is known from the saved snapshot
	assert_array(Array(o.runtime.take_dialogue())).is_equal(["campaign_x.a", "campaign_x.b"])
	assert_int(h.sink.submitted.size()).is_equal(1)
	assert_int(o.sink.submitted.size()).is_equal(0)


func test_a_finished_mission_stays_finished() -> void:
	var h: MissionHarness = _harness()
	h.view.stock[0] = Vector3(0.0, 0.0, 0.1)
	h.run_to(21.0)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.LOST)
	var o: MissionHarness = _loaded(h)
	assert_int(o.runtime.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(String(o.runtime.lost_by())).is_equal("POWER_BELOW")


func test_foreign_bytes_are_refused_untouched() -> void:
	var h: MissionHarness = _played()
	var good: PackedByteArray = h.runtime.serialize()
	var o: MissionHarness = _harness()
	var fresh: PackedByteArray = o.runtime.serialize()
	var flipped: PackedByteArray = good.duplicate()
	flipped[good.size() - 3] = flipped[good.size() - 3] ^ 1
	var newer: PackedByteArray = good.duplicate()
	newer[0] = MissionStateIo.FORMAT + 1
	for bad: PackedByteArray in [PackedByteArray(), good.slice(0, 20), good.slice(0, good.size() - 1), flipped, newer]:
		assert_bool(o.runtime.deserialize(bad)).is_false()
	assert_bool(MissionHarness.make(OBJECTIVES.slice(1), FAIL).runtime.deserialize(good)).is_false()   # another objective list
	assert_bool(MissionHarness.make(OBJECTIVES, FAIL, {"id": "m_other"}).runtime.deserialize(good)).is_false()
	assert_bool(o.runtime.serialize() == fresh).is_true()


func test_produce_does_not_count_a_placed_unit() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "PRODUCE", "params": {"def": "dart"}}])
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 5, MissionHarness.DART, 0), 1, true)
	assert_int(h.state().count).is_equal(0)
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 6, MissionHarness.DART, 0))
	assert_int(h.state().status).is_equal(ObjectiveState.Status.DONE)
