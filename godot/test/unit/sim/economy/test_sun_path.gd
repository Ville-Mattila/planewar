extends GdUnitTestSuite
## GD-33 (02 s8.3, s8.4, s16.2 M5, s16.3; R0 O-4): `SunPath.dir_at` with a phase, the terminator crossing of a place within
## +-2 s of the configured phase, `cold_trap_sunlit_mult` on a Cold Trap's Ice rate (moving sun only), and S4 of the rules.

const K: GDScript = preload("res://test/unit/sim/harvest/ice_test_kit.gd")
const PERIOD: float = 2160.0                      ## the M5 `sun_period_s`
const R: float = Sphere.PLANET_RADIUS
const HZ: int = 30


func _up(lat_deg: float, lon_deg: float) -> Vector3:
	var la: float = deg_to_rad(lat_deg)
	var lo: float = deg_to_rad(lon_deg)
	return Vector3(cos(la) * cos(lo), sin(lo) * cos(la), sin(la)).normalized()


# Solar factor at `up` `t_s` seconds in (the moving sun's elevation drives it, 02 s8.4).
func _elev(up: Vector3, phase: float, t_s: float) -> float:
	return rad_to_deg(asin(clampf(up.dot(SunPath.dir_at(PERIOD, t_s, phase)), -1.0, 1.0)))


func test_dir_at_starts_at_the_phase_and_turns_about_x() -> void:
	assert_vector(SunPath.dir_at(PERIOD, 0.0)).is_equal_approx(Vector3.BACK, Vector3(0.0001, 0.0001, 0.0001))
	assert_vector(SunPath.dir_at(PERIOD, 0.0, 90.0)).is_equal_approx(Vector3.UP, Vector3(0.0001, 0.0001, 0.0001))
	assert_vector(SunPath.dir_at(PERIOD, PERIOD / 4.0, 90.0)).is_equal_approx(Vector3.FORWARD, Vector3(0.0001, 0.0001, 0.0001))
	assert_vector(SunPath.dir_at(0.0, 99.0, 90.0)).is_equal(Vector3.BACK)             # fixed sun ignores both


const M5_PHASE_DEG: float = 90.0               ## 02 s16.3 m05_long_night as amended by R0 A-185 (the document said 74)
const M5_SLOT: int = 2                          ## R0 slot rule: equator, longitude 22.5 + 45 k


func _m5_up() -> Vector3:
	return Sphere.from_lat_lon(0.0, deg_to_rad(22.5 + 45.0 * M5_SLOT), 1.0)


func test_crossing_time_matches_the_configured_phase_within_two_seconds() -> void:
	# M5 (02 s16.2, s16.3): sun_period_s 2160, the player's base (slot 2: equator, longitude 22.5 + 45 x 2) crosses into
	# night at 9:00 = 540 s. The crossing is read back by scanning the sun's elevation at the base once per second.
	var up: Vector3 = Sphere.from_lat_lon(0.0, deg_to_rad(22.5 + 45.0 * M5_SLOT), 1.0)
	var t: float = SunPath.crossing_s(PERIOD, M5_PHASE_DEG, up, true)
	assert_float(t).is_between(538.0, 542.0)
	assert_float(_elev(up, M5_PHASE_DEG, t - 2.0)).is_greater(0.0)
	assert_float(_elev(up, M5_PHASE_DEG, t + 2.0)).is_less(0.0)
	var found: float = -1.0
	for s: int in int(PERIOD):
		if _elev(up, M5_PHASE_DEG, float(s)) >= 0.0 and _elev(up, M5_PHASE_DEG, float(s + 1)) < 0.0:
			found = float(s)
	assert_float(found).is_between(538.0, 542.0)


func test_the_old_document_phase_74_puts_dusk_at_636_s() -> void:
	assert_float(SunPath.crossing_s(PERIOD, 74.0, _m5_up(), true)).is_between(635.0, 637.0)


func test_dawn_is_half_a_period_after_dusk_and_the_crossing_wraps() -> void:
	var up: Vector3 = _up(-20.0, 70.0)
	for phase: float in [0.0, 74.0, 200.0, 359.0]:
		var dusk: float = SunPath.crossing_s(PERIOD, phase, up, true)
		var dawn: float = SunPath.crossing_s(PERIOD, phase, up, false)
		assert_float(dusk).is_between(0.0, PERIOD)
		assert_float(fposmod(dawn - dusk, PERIOD)).is_equal_approx(PERIOD / 2.0, 0.01)
		assert_float(absf(_elev(up, phase, dusk))).is_less(0.05)
		assert_float(_elev(up, phase, dusk - 3.0)).is_greater(0.0)


func test_no_crossing_for_a_fixed_sun_or_on_the_turn_axis() -> void:
	assert_float(SunPath.crossing_s(0.0, 10.0, _up(5.0, 5.0))).is_equal(INF)
	assert_float(SunPath.crossing_s(PERIOD, 10.0, Vector3.RIGHT)).is_equal(INF)


func test_sunlit_mult_halves_by_day_only_with_a_moving_sun() -> void:
	var up: Vector3 = Vector3(cos(0.2), sin(0.2), 0.0)
	assert_float(SunPath.sunlit_mult(120.0, 0.0, 90.0, up, 0.5)).is_equal(0.5)       # sun on +Y, trap on the lit side
	assert_float(SunPath.sunlit_mult(120.0, 61.0, 90.0, up, 0.5)).is_equal(1.0)      # past dusk
	assert_float(SunPath.sunlit_mult(0.0, 0.0, 90.0, up, 0.5)).is_equal(1.0)         # fixed sun: no effect


func _ice_world(period: float, mult_rule: float) -> Dictionary:
	var r: MatchRules = WorldTestKit.rules()
	r.sun_period_s = period
	r.sun_phase_deg = 90.0
	r.cold_trap_sunlit_mult = mult_rule
	var w: SimWorld = EconomyTestKit.solo_world(false, 7, r)
	var n: int = K.node(w, 1000.0, 2000, 0.8)
	var e: int = K.extractor(w, 1000.0)
	return {"w": w, "node": n, "ext": e}


func test_the_economy_def_default_is_one_half() -> void:
	assert_float(WorldTestKit.content().economy.cold_trap_sunlit_mult).is_equal(0.5)
	assert_float((_ice_world(120.0, -1.0)["w"] as SimWorld).economy().economy.cold_trap_sunlit_mult).is_equal(0.5)
	assert_float((_ice_world(120.0, 0.25)["w"] as SimWorld).economy().economy.cold_trap_sunlit_mult).is_equal(0.25)


func test_a_sunlit_trap_yields_half_and_a_dark_one_full() -> void:
	var sc: Dictionary = _ice_world(120.0, -1.0)
	var w: SimWorld = sc["w"]
	var eco: Economy = w.economy().economy
	eco.set_clock(0)
	K.pass_n(w, 10 * HZ)                                                # 10 s in the light
	assert_float(w.store().cargo[sc["ext"]]).is_equal_approx(4.0, 0.05)   # 10 s x 0.8 x 0.5
	eco.set_clock(70 * HZ)                                              # past dusk at 30 s
	K.pass_n(w, 10 * HZ)
	assert_float(w.store().cargo[sc["ext"]]).is_equal_approx(4.0 + 8.0, 0.05)


func test_a_fixed_sun_leaves_the_rate_alone() -> void:
	var sc: Dictionary = _ice_world(0.0, -1.0)
	var w: SimWorld = sc["w"]
	K.pass_n(w, 10 * HZ)
	assert_float(w.store().cargo[sc["ext"]]).is_equal_approx(8.0, 0.05)


func test_s4_carries_the_rules_and_continues_byte_exact() -> void:
	var sc: Dictionary = _ice_world(120.0, 0.25)
	var a: SimWorld = sc["w"]
	var _x: Array[SimEvent] = EconomyTestKit.run(a, 20 * HZ)
	var copy: SimWorld = SimWorld.deserialize(a.serialize(), WorldTestKit.content(), null)
	assert_bool(copy != null).is_true()
	assert_float(copy.economy().economy.sun_phase_deg).is_equal(90.0)
	assert_float(copy.economy().economy.cold_trap_sunlit_mult).is_equal(0.25)
	assert_bool(copy.serialize() == a.serialize()).is_true()
	var _y: Array[SimEvent] = EconomyTestKit.run(a, 20 * HZ)
	var _z: Array[SimEvent] = EconomyTestKit.run(copy, 20 * HZ)
	assert_bool(copy.serialize() == a.serialize()).is_true()


func test_round_trip_a_derived_phase_off_the_equator() -> void:
	var up: Vector3 = _up(10.0, 30.0)
	var phase: float = rad_to_deg(PI - atan2(up.z, up.y) - TAU * 540.0 / PERIOD)    # R0 A-185 general rule
	assert_float(SunPath.crossing_s(PERIOD, phase, up, true)).is_between(538.0, 542.0)
