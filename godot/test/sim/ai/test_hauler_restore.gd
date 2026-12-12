extends GdUnitTestSuite
## AI-15 S4 / SV1: the Hauler's per-ship decisions (stage target, mode, the claimed ground spot in `goal`) are in `AiState`
## only, so a driver restored mid-ferry continues exactly like the continuous run. Six Haulers share two Extractors and one
## Refinery (the spot choice is crowded), saved at 20 s and 60 s; for 240 s after the load `goal`, `mode`, `target` match
## every tick and the S4 bytes every 30 ticks (R0 B.30; round 2 of the AI-15 review).

const HZ: int = Ai15Kit.HZ
const AFTER_TICKS: int = 240 * HZ


func _build() -> Array:
	var w: SimWorld = Ai15Kit.world(41)
	var d: AiDriver = Ai15Kit.driver(w)
	var _r: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	for k: int in 2:
		var _e: int = Ai15Kit.extractor(w, 2000.0 + 300.0 * float(k), 8.0, 400.0)
	for i: int in 6:
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(1500.0 + 60.0 * float(i), 40.0 * float(i % 3)), 150.0)
		var _h: int = Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0))
	w._players.team_ice[0] = 0
	return [w, d]


func _restore(bytes: PackedByteArray, src: SimWorld) -> Array:
	var d2: AiDriver = AiDriver.new(Rng.new(3))
	var c: ContentSet = Ai15Kit.content()
	d2.set_class_table(AiClassTable.from_content(c))
	d2.set_brain(Ai15Kit.cls(), Ai15Kit.brain(src))
	d2.set_overlay_params(Ai15Kit.cls(), OverlayParams.for_ship(Ai15Kit.ap(), Ai15Kit.ship(&"hauler"), c.rules, c.rules.tick_hz, c.flight_common))
	var w2: SimWorld = SimWorld.deserialize(bytes, c, d2)
	assert_object(w2).is_not_null()
	d2.set_terrain(w2.terrain())
	return [w2, d2]


func test_a_restored_driver_picks_the_same_spots() -> void:
	for save_at: int in [20 * HZ, 60 * HZ]:
		var r: Array = _build()
		var w: SimWorld = r[0]
		var d: AiDriver = r[1]
		var _n: int = Ai15Kit.run(w, save_at)
		var bytes: PackedByteArray = w.serialize()
		var r2: Array = _restore(bytes, w)
		var w2: SimWorld = r2[0]
		var d2: AiDriver = r2[1]
		assert_bool(d2.serialize() == d.serialize()).is_true()
		var staged: int = 0
		for k: int in AFTER_TICKS:
			w.step()
			w2.step()
			var _x: Array[SimEvent] = w.drain_events()
			var _y: Array[SimEvent] = w2.drain_events()
			var same: bool = d.state.goal == d2.state.goal and d.state.mode == d2.state.mode and d.state.target == d2.state.target
			assert_bool(same).override_failure_message("save at %d: goal / mode / target diverge at +%d" % [save_at, k]).is_true()
			if k % 30 == 0:
				assert_bool(w.serialize() == w2.serialize()).override_failure_message("save at %d: S4 bytes diverge at +%d" % [save_at, k]).is_true()
				for s: int in d.state.cls.size():
					staged += 1 if d.state.cls[s] != AiState.NO_CLASS and d.state.goal[s] != Vector3.ZERO else 0
			if not same:
				break
		assert_int(staged).override_failure_message("save at %d: no Hauler held a stage goal" % save_at).is_greater(0)
