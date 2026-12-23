extends GdUnitTestSuite
## GD-29: the state-driven objective kinds, each driven by a scripted SimView.

const DONE: int = ObjectiveState.Status.DONE
const FAILED: int = ObjectiveState.Status.FAILED
const PENDING: int = ObjectiveState.Status.PENDING
const R: float = Sphere.PLANET_RADIUS


func _pilot(h: MissionHarness, at: Vector3) -> void:
	if not h.view.alive(1):
		h.view.add(1, MissionHarness.DART, 0, 0)
		h.view.set_field(1, "poss", 0)
	h.view.set_field(1, "pos", at)


func test_reach_gates_in_order_by_feature_names() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "REACH_GATES", "params": {"features": ["gate_a", "gate_b"], "radius_m": 50}}])
	_pilot(h, Vector3(0.0, 0.0, -6100.0))      # ring 2 first: does not count
	h.step()
	assert_float(h.state().progress).is_equal(0.0)
	_pilot(h, Vector3(0.0, 0.0, 6100.0))
	h.step()
	assert_float(h.state().progress).is_equal_approx(0.5, 0.001)
	_pilot(h, Vector3(0.0, 0.0, -6100.0))
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_reach_gates_by_points_needs_a_possessed_ship() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "REACH_GATES", "params": {"points": [[0, 0, 6100]], "radius_m": 10}}])
	h.view.add(1, MissionHarness.DART, 0, 0, Vector3(0.0, 0.0, 6100.0))
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	h.view.set_field(1, "poss", 0)
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_climb_to_then_come_back_below() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "CLIMB_TO", "params": {"min_alt_m": 1900, "below_m": 1200}}])
	_pilot(h, Vector3(0.0, 0.0, R + 1000.0))
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	_pilot(h, Vector3(0.0, 0.0, R + 1950.0))
	h.step()
	_pilot(h, Vector3(0.0, 0.0, R + 1500.0))
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	_pilot(h, Vector3(0.0, 0.0, R + 1100.0))
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_climb_to_without_return_completes_on_reaching() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "CLIMB_TO", "params": {"min_alt_m": 500}}])
	_pilot(h, Vector3(0.0, 0.0, R + 600.0))
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_protect_fails_when_fewer_than_min_alive_remain() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "PROTECT", "params": {"def": "harvester", "min_alive": 2}}, {"kind": "SURVIVE_UNTIL", "params": {"s": 1}}])
	for i: int in 3:
		h.view.add(10 + i, MissionHarness.HARVESTER, 0, 0)
	h.step()
	h.view.kill(10)
	h.step()
	assert_int(h.state(0).status).is_equal(PENDING)
	h.view.kill(11)
	h.step()
	assert_int(h.state(0).status).is_equal(FAILED)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(String(h.runtime.lost_by())).is_equal("o1")


func test_protect_settles_done_when_the_mission_is_won() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "PROTECT", "params": {"def": "harvester", "min_alive": 1}}, {"kind": "SURVIVE_UNTIL", "params": {"s": 1}}])
	h.view.add(10, MissionHarness.HARVESTER, 0, 0)
	h.run_to(1.0)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.WON)
	assert_int(h.state(0).status).is_equal(DONE)


func test_have_units_counts_live_team_units() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "HAVE_UNITS", "params": {"def": "harvester", "count": 4}}])
	for i: int in 3:
		h.view.add(10 + i, MissionHarness.HARVESTER, 0, 0)
	h.view.add(20, MissionHarness.HARVESTER, 1, 1)
	h.step()
	assert_float(h.state().progress).is_equal_approx(0.75, 0.001)
	h.view.add(13, MissionHarness.HARVESTER, 0, 0)
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_income_rate_over_a_window() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "INCOME_RATE", "params": {"per_min": 600, "window_s": 2}}])
	h.view.stock[0] = Vector3.ZERO
	h.step()
	for i: int in 60:
		h.view.stock[0] = Vector3(float(i + 1) * 15.0, 0.0, 1.0)     # 450 Ore/s
		h.step()
	assert_int(h.state().status).is_equal(DONE)
	var slow: MissionHarness = MissionHarness.make([{"kind": "INCOME_RATE", "params": {"per_min": 600, "window_s": 2}}])
	slow.view.stock[0] = Vector3.ZERO
	slow.step()
	slow.step([], 60)
	assert_int(slow.state().status).is_equal(PENDING)


func test_stockpile_ore_and_ice_with_a_deadline() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "STOCKPILE", "params": {"resource": "ice", "amount": 1500, "before_s": 1}}])
	h.view.stock[0] = Vector3(9999.0, 1400.0, 1.0)
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	h.view.stock[0] = Vector3(0.0, 1500.0, 1.0)
	h.step()
	assert_int(h.state().status).is_equal(DONE)
	var late: MissionHarness = MissionHarness.make([{"kind": "STOCKPILE", "params": {"resource": "ore", "amount": 5, "before_s": 1}}])
	late.step([], 31)
	assert_int(late.state().status).is_equal(FAILED)


func test_power_ratio_must_hold_through_the_window() -> void:
	var p: Dictionary = {"min": 1.0, "from_s": 1, "to_s": 2}
	var ok: MissionHarness = MissionHarness.make([{"kind": "POWER_RATIO", "params": p}])
	ok.view.stock[0] = Vector3(0.0, 0.0, 0.2)       # low before the window opens: allowed
	ok.step([], 20)
	ok.view.stock[0] = Vector3(0.0, 0.0, 1.0)
	ok.run_to(2.0)
	assert_int(ok.state().status).is_equal(DONE)
	var bad: MissionHarness = MissionHarness.make([{"kind": "POWER_RATIO", "params": p}])
	bad.view.stock[0] = Vector3(0.0, 0.0, 1.0)
	bad.run_to(1.5)
	bad.view.stock[0] = Vector3(0.0, 0.0, 0.9)
	bad.step()
	assert_int(bad.state().status).is_equal(FAILED)


func test_hold_accumulates_only_while_the_team_owns_the_relay() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "HOLD", "params": {"def": "relay_station", "seconds": 1, "near_feature": "relay_site", "radius_m": 100}}])
	h.view.add(30, MissionHarness.RELAY, 1, 1, Vector3(500.0, 0.0, 0.0))
	h.step([], 40)
	assert_float(h.state().progress).is_equal(0.0)
	h.view.set_field(30, "team", 0)
	h.view.set_field(30, "owner", 0)
	h.step([], 20)
	assert_int(h.state().status).is_equal(PENDING)
	h.view.set_field(30, "team", 1)
	h.step([], 10)
	h.view.set_field(30, "team", 0)
	h.step([], 11)
	assert_int(h.state().status).is_equal(DONE)


func test_order_counts_player_units_with_the_standing_order() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "ORDER", "params": {"order": "ESCORT", "count": 2, "def": "dart"}}])
	for i: int in 3:
		h.view.add(40 + i, MissionHarness.DART, 0, 0)
	h.view.set_field(40, "order", OrderSpec.Kind.ESCORT)
	h.view.set_field(41, "order", OrderSpec.Kind.MOVE)
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	h.view.set_field(41, "order", OrderSpec.Kind.ESCORT)
	h.step()
	assert_int(h.state().status).is_equal(DONE)


func test_survive_until_completes_at_the_time() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "SURVIVE_UNTIL", "params": {"s": 2}}])
	h.run_to(1.9)
	assert_int(h.state().status).is_equal(PENDING)
	h.run_to(2.0)
	assert_int(h.state().status).is_equal(DONE)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.WON)
	assert_float(h.state().done_at_s).is_equal_approx(2.0, 0.04)
