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


# The 02 s16.2 M1 beats by the scripted player, in the table's order. Returns "" or the beat that did not happen.
func _play_m1(r: MissionRun) -> String:
	var pl: MissionPilot = MissionPilot.new(r)
	if not pl.take_off() or not r.done(&"o_take_off"):
		return "take off"
	for tag: StringName in [&"ring_1", &"ring_2", &"ring_3"]:
		var idx: int = r.objective(&"o_rings").index
		var at: Vector3 = r.sp.features()[tag]
		for _i: int in 60 * MissionRun.HZ:
			if r.objective(&"o_rings").index > idx:
				break
			pl.steer(at, 100.0)
	if not r.done(&"o_rings"):
		return "rings"
	if not pl.to_altitude(1520.0) or not pl.to_altitude(1150.0) or not r.done(&"o_uplink"):
		return "uplink"
	var id: int = r.possessed()
	var released: int = r.command(Command.release(r.slot))
	r.idle(6.0)
	if released != CommandResult.Code.ACCEPTED or not r.view().alive(id):
		return "release in the dive"
	if r.command(Command.possess(r.slot, id)) != CommandResult.Code.ACCEPTED:
		return "possess again"
	r.tick()
	if not pl.dock(r.tagged(&"home_core")) or not r.done(&"o_dock"):
		return "dock"
	pl.wait_service()
	var _r: int = r.command(Command.release(r.slot))
	r.idle(2.0)
	if not r.done(&"o_release"):
		return "second release"
	r.rt.on_camera_tier(&"commander")
	r.tick()
	return ""


func test_m1_is_completed_by_the_scripted_player_inside_10_minutes() -> void:
	var r: MissionRun = _start("m01_landfall")
	var failed: String = _play_m1(r)
	_report(r, "m1 " + failed)
	assert_str(failed).is_equal("")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.WON)
	assert_float(r.seconds()).is_less_equal(600.0)


# The nearest living unit of `def` of `owner` to the player, NONE when none.
func _nearest(r: MissionRun, def: StringName, owner: int) -> int:
	var best: int = MissionRun.NONE
	var best_d: float = INF
	var from: Vector3 = r.view().pos(r.possessed()) if r.possessed() != MissionRun.NONE else Vector3.ZERO
	for id: int in r.units(def, owner):
		var d: float = from.distance_squared_to(r.view().pos(id))
		if d < best_d:
			best = id
			best_d = d
	return best


# The 02 s16.2 M2 beats by the scripted player: four drones by gun, two beacons by bomb, land and rearm, the third
# beacon, then the two armed Darts. Returns "" or the beat that did not happen.
func _play_m2(r: MissionRun) -> String:
	var pl: MissionPilot = MissionPilot.new(r)
	if not pl.take_off(120.0):
		return "take off"
	if not _hunt(r, pl, &"o_drones", 2):
		return "drones"
	if not pl.bomb(r.tagged(&"beacon_1")) or not pl.bomb(r.tagged(&"beacon_2")):
		return "beacons 1, 2"
	if not pl.dock(r.tagged(&"home_core")) or not r.done(&"o_rearm"):
		return "rearm"
	pl.wait_service()
	if r.view().bombs(r.possessed()) != 2 or not pl.take_off(120.0) or not pl.bomb(r.tagged(&"beacon_3")):
		return "beacon 3"
	r.idle(1.0)
	if not _hunt(r, pl, &"o_intercept", 4):
		return "intercept"
	return ""


# Guns down the living Darts of `owner`, nearest first, until the objective is done.
func _hunt(r: MissionRun, pl: MissionPilot, oid: StringName, owner: int) -> bool:
	for _i: int in 600:
		if r.done(oid) or not r.running():
			break
		var t: int = _nearest(r, &"dart", owner)
		if t == MissionRun.NONE:
			r.idle(1.0)
		else:
			var _k: bool = pl.gun_down(t, 90.0)
	return r.done(oid)


func test_m2_is_completed_by_the_scripted_player() -> void:
	var r: MissionRun = _start("m02_two_kill_speeds")
	var failed: String = _play_m2(r)
	_report(r, "m2 " + failed)
	assert_str(failed).is_equal("")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.WON)
	assert_float(r.seconds()).is_less_equal(900.0)


func test_m2_is_lost_when_the_armed_darts_are_left_alone() -> void:
	var r: MissionRun = _start("m02_two_kill_speeds")
	var pl: MissionPilot = MissionPilot.new(r)
	assert_bool(pl.take_off(120.0)).is_true()
	assert_bool(_hunt(r, pl, &"o_drones", 2)).is_true()
	assert_bool(pl.bomb(r.tagged(&"beacon_1")) and pl.bomb(r.tagged(&"beacon_2"))).is_true()
	assert_bool(pl.dock(r.tagged(&"home_core"))).is_true()
	pl.wait_service()
	assert_bool(pl.take_off(120.0) and pl.bomb(r.tagged(&"beacon_3"))).is_true()
	assert_bool(pl.dock(r.tagged(&"home_core"))).is_true()
	for _i: int in 240 * MissionRun.HZ:
		if not r.running():
			break
		r.tick()
	_report(r, "m2 neg")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(r.rt.lost_by()).is_equal(&"ENTITY_LOST")


# Builds `def` on the first free site going round the Core; false when none takes it.
func _build(r: MissionRun, def: StringName, bearing_deg: float, dist_m: float) -> bool:
	var core: Vector3 = r.view().pos(r.units(&"core", r.slot)[0]).normalized()
	for k: int in 24:
		var at: Vector3 = MissionPlaces.offset(core, bearing_deg + 15.0 * float(k), dist_m)
		var code: int = r.command(Command.build(r.slot, r.def_id(def), Sphere.cell_of(at, Sphere.GRID_BUILD), 0))
		if code == CommandResult.Code.ACCEPTED:
			return true
	return false


func _possess(r: MissionRun, id: int) -> bool:
	if r.possessed() != MissionRun.NONE:
		var _r: int = r.command(Command.release(r.slot))
		r.tick()
	var code: int = r.command(Command.possess(r.slot, id))
	r.tick()
	return code == CommandResult.Code.ACCEPTED


# Takes a player Dart (the nearest to `near`) and guns down the Bombers until `oid` is done.
func _hunt_bomber(r: MissionRun, pl: MissionPilot, oid: StringName, owner: int) -> bool:
	for _i: int in 900:
		if r.done(oid) or not r.running():
			break
		var t: PackedInt32Array = r.units(&"bomber", owner)
		if t.is_empty():
			r.idle(1.0)
			continue
		var me: int = r.possessed()
		if me == MissionRun.NONE or r.view().def_id(me) != r.def_id(&"dart"):
			var darts: PackedInt32Array = r.units(&"dart", r.slot)
			if darts.is_empty() or not _possess(r, darts[0]):
				r.idle(1.0)
				continue
		var _k: bool = pl.gun_down(t[0], 20.0)
	return r.done(oid)


# The 02 s16.2 M3 beats by the scripted player. Returns "" or the beat that did not happen.
func _play_m3(r: MissionRun) -> String:
	var pl: MissionPilot = MissionPilot.new(r)
	r.idle(2.0)
	r.auto_possess = false
	if r.command(Command.release(r.slot)) != CommandResult.Code.ACCEPTED:
		return "release"
	r.idle(1.0)
	if not r.done(&"o_release"):
		return "release"
	if not _build(r, &"solar_array", 270.0, 200.0) or not _build(r, &"autocannon_turret", 90.0, 500.0):
		return "place"
	var bay: int = r.units(&"vehicle_bay", r.slot)[0]
	if r.command(Command.produce(r.slot, bay, r.def_id(&"harvester"), 1)) != CommandResult.Code.ACCEPTED:
		return "queue"
	for _i: int in 90 * MissionRun.HZ:
		if r.done(&"o_solar") and r.done(&"o_turret"):
			break
		r.tick()
	if not _possess(r, r.units(&"autocannon_turret", r.slot)[0]):
		return "possess the turret"
	for _i: int in 600 * MissionRun.HZ:
		if r.done(&"o_raiders") or not r.running():
			break
		var turret: int = r.possessed()
		var best: int = MissionRun.NONE
		var best_d: float = INF
		for id: int in r.units(&"dart", 2):
			var d: float = r.view().pos(turret).distance_to(r.view().pos(id))
			if d < best_d:
				best = id
				best_d = d
		pl.turret_tick(best, &"gun_turret", 700.0)
	if not r.done(&"o_raiders"):
		return "raiders"
	var _u: int = r.command(Command.release(r.slot))
	r.tick()
	if not _hunt_bomber(r, pl, &"o_bomber_1", 4):
		return "bomber 1"
	var _v: int = r.command(Command.release(r.slot))
	r.tick()
	var escort: PackedInt32Array = r.units(&"dart", r.slot)
	if escort.size() < 2:
		r.idle(25.0)
		escort = r.units(&"dart", r.slot)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.ESCORT, r.units(&"harvester", r.slot)[0])
	if r.command(Command.order(r.slot, escort.slice(0, 2), spec)) != CommandResult.Code.ACCEPTED:
		return "escort order"
	r.idle(3.0)
	if not r.done(&"o_escort"):
		return "escort"
	if r.tagged(&"flak") == MissionRun.NONE or not _possess(r, r.tagged(&"flak")):
		return "possess the flak"
	for _i: int in 600 * MissionRun.HZ:
		if r.done(&"o_bomber_2") or not r.running():
			break
		var flak: int = r.possessed()
		var near: int = MissionRun.NONE
		for id: int in r.units(&"bomber", 6) + r.units(&"bomber", 4):
			if near == MissionRun.NONE or r.view().pos(flak).distance_to(r.view().pos(id)) < r.view().pos(flak).distance_to(r.view().pos(near)):
				near = id
		pl.turret_tick(near, &"flak_gun", 1450.0, 20.0)
	if not r.done(&"o_bomber_2"):
		return "bomber 2"
	r.tick()
	return ""


func test_m3_is_completed_by_the_scripted_player() -> void:
	var r: MissionRun = _start("m03_hands_off")
	var failed: String = _play_m3(r)
	_report(r, "m3 " + failed)
	assert_str(failed).is_equal("")
	assert_int(r.rt.result()).is_equal(MissionRuntime.Result.WON)
	assert_float(r.seconds()).is_less_equal(900.0)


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
