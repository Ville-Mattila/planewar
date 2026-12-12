extends GdUnitTestSuite
## AI-15 S4 / SV1: the Hauler's per-ship decisions (stage target, mode, the claimed ground spot in `goal`) are in `AiState`
## only, so a driver restored mid-ferry continues exactly like the continuous run. Six Haulers share two Extractors and one
## Refinery (the spot choice is crowded), saved at 20 s and 60 s; for 240 s after the load `goal`, `mode`, `target` match
## every tick and the S4 bytes every 30 ticks (R0 B.30; round 2 of the AI-15 review).
## Round 4: the same in the crowd world (24 Haulers) with TOW and CAPTURE traffic: a fresh wreck every 15 s beside the
## Extractor -> Refinery lanes (AUTO Haulers take TOW orders) and two CAPTURE orders on open relay pads; saved every 10 s
## from 10 s to 110 s, and for 60 s after each load `goal`, `mode`, `target` and `sub` of every slot match the continuous
## run on every tick, the S4 bytes every 30 ticks. On every tick of the continuous run the lane's holder list is also
## exactly the ships whose AiState holds a lock (`HaulerLane.holds`).

const HZ: int = Ai15Kit.HZ
const AFTER_TICKS: int = 240 * HZ
const TRAFFIC_AFTER_S: int = 60
const TRAFFIC_AFTER: int = TRAFFIC_AFTER_S * HZ
const TRAFFIC_SAVES: int = 11
const SAVE_EVERY: int = 10 * HZ
const WRECK_EVERY: int = 15 * HZ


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


# The traffic of tick `t`, applied to the continuous world and to every restored one alike: a wreck every 15 s (cycling
# along the lanes), the CAPTURE orders at 1 s and 50 s.
func _traffic(w: SimWorld, t: int, ids: PackedInt32Array, relays: PackedInt32Array) -> void:
	if t % WRECK_EVERY == 0:
		var k: int = MathX.floori_div(t, WRECK_EVERY)
		var _w: int = Ai15Kit.wreck(w, &"dart", 150.0, 400.0 + 450.0 * float(k % 7), 120.0 * float(k % 3) - 120.0)
	if t == HZ:
		Ai15Kit.haul(w, ids[0], OrderSpec.HaulMode.CAPTURE, relays[0])
	if t == 50 * HZ:
		Ai15Kit.haul(w, ids[9], OrderSpec.HaulMode.CAPTURE, relays[1])


func _same(a: AiState, b: AiState) -> bool:
	return a.goal == b.goal and a.mode == b.mode and a.target == b.target and a.sub == b.sub


# Every Hauler whose state holds a lock is in the lane's index (a listed ship that holds none is stale and dropped on the
# next read): the number of Haulers that hold by AiState and are missing from it.
func _lane_drift(d: AiDriver, ids: PackedInt32Array) -> int:
	var lane: HaulerLane = Ai15Kit.brain_of(d).jobs.lane
	var n: int = 0
	for id: int in ids:   # every Hauler of the world
		n += 1 if HaulerLane.holds(d.state, EntityId.slot(id)) and not lane._low.has(id) else 0
	return n


func test_a_restored_driver_matches_with_tow_and_capture_traffic() -> void:
	var r: Array = Ai15Kit.crowd(24)
	var w: SimWorld = r[0]
	var d: AiDriver = r[1]
	var ids: PackedInt32Array = r[2]
	var relays: PackedInt32Array = PackedInt32Array([Ai15Kit.put_neutral(w, &"relay_station", 1000.0, 700.0), Ai15Kit.put_neutral(w, &"relay_station", 2600.0, -700.0)])
	var live: Array = []   # [w2, d2, save tick]
	var seen: Dictionary = {"tow": 0, "capture": 0, "locks": 0, "drift": 0, "bad": ""}
	for t: int in SAVE_EVERY * TRAFFIC_SAVES + TRAFFIC_AFTER + 1:
		if t > 0 and t % SAVE_EVERY == 0 and t <= SAVE_EVERY * TRAFFIC_SAVES:
			var r2: Array = _restore(w.serialize(), w)
			assert_bool((r2[1] as AiDriver).serialize() == d.serialize()).is_true()
			live.append([r2[0], r2[1], t])
		_traffic(w, t, ids, relays)
		w.step()
		var _x: Array[SimEvent] = w.drain_events()
		seen["drift"] += _lane_drift(d, ids)
		for id: int in ids:
			var s: int = EntityId.slot(id)
			seen["tow"] += 1 if d.state.mode[s] == AiTag.Tag.TOW and d.state.sub[s] != 0 else 0
			seen["capture"] += 1 if d.state.mode[s] == AiTag.Tag.CAPTURE else 0
			seen["locks"] += 1 if HaulerLane.holds(d.state, s) else 0
		for e: Array in live:
			var w2: SimWorld = e[0]
			var d2: AiDriver = e[1]
			var at: int = e[2]
			if t >= at + TRAFFIC_AFTER or seen["bad"] != "":
				continue
			_traffic(w2, t, ids, relays)
			w2.step()
			var _y: Array[SimEvent] = w2.drain_events()
			if not _same(d.state, d2.state):
				seen["bad"] = "save at %d: goal / mode / target / sub diverge at +%d" % [at, t - at]
			elif (t - at) % 30 == 0 and w.serialize() != w2.serialize():
				seen["bad"] = "save at %d: S4 bytes diverge at +%d" % [at, t - at]
	print("AI-15 restore with traffic: %d saves, %d s after each; slot-ticks TOW stage %d, CAPTURE %d, lock held %d; lane drift %d; %s"
		% [live.size(), TRAFFIC_AFTER_S, seen["tow"], seen["capture"], seen["locks"], seen["drift"], seen["bad"]])
	assert_str(seen["bad"]).is_empty()
	assert_int(seen["drift"]).is_equal(0)
	assert_int(live.size()).is_equal(TRAFFIC_SAVES)
	assert_int(seen["tow"]).is_greater(HZ * 30)       # the scene really has TOW landings
	assert_int(seen["capture"]).is_greater(HZ * 10)   # and CAPTURE landings
	assert_int(seen["locks"]).is_greater(HZ * 60)
