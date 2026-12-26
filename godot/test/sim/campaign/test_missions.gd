extends GdUnitTestSuite
## GD-30: the 02 s16.2 tutorial acceptance table, M1.


func _start(id: String) -> MissionRun:
	var r: MissionRun = MissionRun.new()
	assert_str(r.start(id)).is_equal("")
	return r


func _report(r: MissionRun, label: String) -> void:
	var lines: PackedStringArray = PackedStringArray()
	for o: ObjectiveState in r.rt.objective_states():
		var _a: bool = lines.push_back("%s=%d@%.0f" % [o.id, o.status, o.done_at_s])
	var p: int = r.possessed()
	print(label, " t=", r.seconds(), " result=", r.rt.result(), " lost_by=", r.rt.lost_by(), " ", " ".join(lines),
			" alt=", (r.view().pos(p).length() - Sphere.PLANET_RADIUS) if p != 0 else -1.0)


func _wins(id: String) -> MissionRun:
	var r: MissionRun = _start(id)
	var failed: String = MissionPlays.new(r).play(id)
	_report(r, "%s %s" % [id, failed])
	assert_str(failed).is_equal("")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.WON)
	return r


func test_m1_is_completed_by_the_scripted_player_inside_10_minutes() -> void:
	var r: MissionRun = _wins("m01_landfall")
	assert_float(r.seconds()).is_less_equal(600.0)
	assert_int(r.ground_hits).is_equal(0)


func test_m2_is_completed_by_the_scripted_player() -> void:
	var r: MissionRun = _wins("m02_two_kill_speeds")
	assert_float(r.seconds()).is_less_equal(900.0)


# 02 s16.2 M2: an undefended Harvester must leave the player time to get there once the armed Darts appear.
func test_m2_is_lost_when_the_armed_darts_are_left_alone_after_a_long_warning() -> void:
	var r: MissionRun = _start_debug("m02_two_kill_speeds")
	for tag: StringName in [&"beacon_1", &"beacon_2", &"beacon_3"]:
		r.objective(&"o_beacons").count += 1
	r.objective(&"o_beacons").complete(r.seconds())
	while r.running() and r.tagged(&"striker_1") == MissionRun.NONE and r.seconds() < 60.0:
		r.tick()
	var seen_at: float = r.seconds()
	while r.running() and r.seconds() < seen_at + 900.0:
		r.tick()
	_report(r, "m2 neg")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(r.rt.lost_by()).is_equal(&"ENTITY_LOST")
	assert_float(r.seconds() - seen_at).is_greater_equal(90.0)


func test_m3_is_completed_by_the_scripted_player() -> void:
	var r: MissionRun = _wins("m03_hands_off")
	assert_float(r.seconds()).is_less_equal(840.0)           # no M3 run over 14 min
	assert_float(r.objective(&"o_bomber_2").done_at_s).is_less_equal(600.0)   # A-221: from the Flak Battery


func _start_debug(id: String) -> MissionRun:
	var r: MissionRun = MissionRun.new()
	r.debug = true
	assert_str(r.start(id)).is_equal("")
	r.idle(1.0)
	return r


func test_m1_a_crash_loses_nothing_and_a_fresh_dart_is_offered() -> void:
	var r: MissionRun = _start_debug("m01_landfall")
	var first: int = r.possessed()
	assert_bool(r.kill(first)).is_true()
	r.idle(7.0)
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.RUNNING)
	assert_int(r.possessed()).is_not_equal(MissionRun.NONE)
	assert_int(r.possessed()).is_not_equal(first)


func test_m3_is_lost_with_the_second_harvester() -> void:
	var r: MissionRun = _start_debug("m03_hands_off")
	assert_bool(r.kill(r.tagged(&"convoy"))).is_true()
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.RUNNING)
	assert_bool(r.kill(r.tagged(&"convoy_2"))).is_true()
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(r.rt.lost_by()).is_equal(&"ENTITY_LOST")


func test_m3_is_lost_with_the_refinery() -> void:
	var r: MissionRun = _start_debug("m03_hands_off")
	assert_bool(r.kill(r.units(&"refinery", r.slot)[0])).is_true()
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(r.rt.lost_by()).is_equal(&"ENTITY_LOST")


# Placed structures are not slope-checked (GD-64), so the files must name ground the map really has flat.
func test_every_placed_structure_stands_on_flat_ground() -> void:
	for id: String in ["m01_landfall", "m02_two_kill_speeds", "m03_hands_off"]:
		var r: MissionRun = _start_debug(id)
		var limit: float = r.content.economy.build_max_slope_deg
		for e: Dictionary in r.mission.entities:
			var at: int = r.tagged(StringName(str(e["tag"])))
			if at == MissionRun.NONE or r.view().def_kind(at) != EntityStore.K_STRUCTURE:
				continue
			assert_float(_slope_deg(r, r.view().pos(at))).override_failure_message("%s %s" % [id, e["tag"]]).is_less_equal(limit)


func _slope_deg(r: MissionRun, p: Vector3) -> float:
	var n: Vector3 = p.normalized()
	var a: Vector3 = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var b: Vector3 = n.cross(a)
	var worst: float = r.w.terrain().slope_deg_at_dir(n)
	for d: Vector3 in [a, -a, b, -b]:
		worst = maxf(worst, r.w.terrain().slope_deg_at_dir((p + d * 15.0).normalized()))
	return worst
