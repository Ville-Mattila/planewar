extends GdUnitTestSuite
## GD-57 perf note (03 s4.2: no tick row; `team_owed` is a view read, never called by the tick): cost of
## `SimView.team_owed(team)` on the 8-player canonical scene (PerfTickWorld at the S-SIM-1 scale, 480 structures, 1,200
## entities) with 5 QUEUED sites per team and a 5-item queue per team. Timing is report-only off the pinned runner
## (PerfGate, R0 B.17 A-97); the work counter (the value) is hard.

const CITE: String = "GD-57; R0 B.34 A-169; not on the 03 s4.2 tick path"
const CALLS: int = 2000


func _cell(lat: float, lon: float) -> int:
	return Sphere.cell_of(Sphere.from_lat_lon(lat, lon, 1.0), Sphere.GRID_BUILD)


func _scene() -> PerfTickWorld:
	var pw: PerfTickWorld = PerfTickWorld.new(400, 200, 480, 120, 0, &"")
	var hub: EconomyHub = pw.world.economy()
	for t: int in PerfTickWorld.TEAMS:
		for k: int in 5:
			var site: int = hub.build.stamp(t, WorldTestKit.def_id(&"solar_array"), _cell(0.01 * float(k + 1), float(t)), 0, false)
			assert(site != 0)
			hub.construction.enrol(EntityId.slot(site))
		var yard: int = hub.build.stamp(t, WorldTestKit.def_id(&"shipyard"), _cell(0.3, float(t)), 0, true)
		assert(hub.production.enqueue(EntityId.slot(yard), t, WorldTestKit.def_id(&"dart"), 5))
	return pw


func test_team_owed_cost_on_the_eight_player_scene() -> void:
	var pw: PerfTickWorld = _scene()
	var v: SimView = pw.world.view()
	var want: Vector2 = Vector2.ZERO
	for t: int in PerfTickWorld.TEAMS:
		want += v.team_owed(t)
	assert_float(want.x).is_greater(0.0)                                      # the counter: sites and items are owed
	var t0: int = Time.get_ticks_usec()
	var sum: Vector2 = Vector2.ZERO
	for i: int in CALLS:
		sum += v.team_owed(i % PerfTickWorld.TEAMS)
	var us: float = float(Time.get_ticks_usec() - t0) / float(CALLS)
	assert_vector(sum).is_equal(want * float(CALLS / PerfTickWorld.TEAMS))
	assert_bool(PerfGate.check("team_owed_8_players", us, 200.0, CITE)).is_true()
