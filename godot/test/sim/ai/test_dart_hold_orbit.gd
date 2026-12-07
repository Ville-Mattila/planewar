extends GdUnitTestSuite
## AI-53 (AI-51 review): the DartModes orbit holds its radius (05 s3.2 HOLD / MOVE arrival, 05 s6.4 GUARD) through
## SimWorld.step() on the flat datum (OrbitKit). The orbit law's integral radial term (AiState.orbit_i, inward only) and
## the hold-orbit speed (autopilots.json guidance.hold_orbit_speed_mps) replace the P-only law flown at v_cruise, whose
## turn lag sat the Dart ~63 m outside a 250 m orbit. Before / after (mean |radius error|, 60 s after a 60 s settle; before
## = main at 9ce09bc): Dart MOVE 63.3 -> 0.0 m, Dart HOLD 63.3 -> 0.0, Dart GUARD 64.8 -> 0.3, Lancer GUARD 43.6 -> 0.1,
## Bomber HOLD 35.0 -> 0.0, Scout HOLD 108.3 -> 0.0; the L2b hold (sim/steer LandingController, SC-06) is not this law:
## 141.0224 m both ways (its HOLD ticks include the run in to the 400 m circle).

const SETTLE_S: int = 60
const WINDOW_S: int = 60
const LOITER_S: int = 120                                                       # AI-56 acceptance: 120 s
const HOLD_SPEED_TOL_MPS: float = 5.0                                           # AI-56: the old Dart loiter flew v_cruise 110
const SINK_MPS: float = 1.0                                                     # AI-56: steady radial speed floor (measured -0.05)
const BEFORE_GUARD_ERR_M: Dictionary = {&"dart": 64.8, &"lancer": 43.6}   # main at 9ce09bc, this rig
const BEFORE_L2B_ERR_M: float = 141.0225                                        # main at 9ce09bc, SC-06 second Dart (sim/steer law, unchanged)


func _shipped() -> ContentSet:
	return Ai16Kit.content()


# Test 1: a Dart with the shipped values ordered MOVE to a point move_agl_m (bot_profiles.json opening_book) above the flat ground,
# arriving from 2 km out, holds a horizontal orbit radius in [hold - 1 build cell, sqrt(reach^2 - move_agl^2)] (reach =
# BookParams.reach_m(outpost_presence_radius_m): 260.4 m at the shipped values) over 60 s after a 60 s settle.
func test_a_move_arrival_holds_the_hold_orbit_inside_presence_reach() -> void:
	var c: ContentSet = _shipped()
	var bp: BookParams = Ai23Kit.params()
	var dp: DartParams = DartParams.from_content(BridgeParams.autopilot_raw(c, &"ap_dart"), OrbitKit.ship(c, &"dart"), c)
	assert_float(bp.move_agl_m).is_greater_equal(dp.deck_agl)   # think_move flies the point's own AGL (else default_move_agl_m)
	var hold: float = float(c.order_rules.raw["hold_orbit_radius_m"])
	var reach: float = bp.reach_m(c.economy.outpost_presence_radius_m)
	var hi: float = sqrt(reach * reach - bp.move_agl_m * bp.move_agl_m)
	var lo: float = hold - BookParams.cell_m()
	assert_float(hi).is_equal_approx(260.4, 0.05)
	for bearing: float in [0.0, 90.0, 225.0]:
		var w: SimWorld = OrbitKit.world(c, &"dart")
		var centre_dir: Vector3 = Vector3(1, 0, 0)
		var from: Vector3 = DartKit.offset(centre_dir, 2000.0 * sin(deg_to_rad(bearing)), 2000.0 * cos(deg_to_rad(bearing)))
		var p: Vector3 = DartKit.above(w, from, bp.move_agl_m)
		var id: int = OrbitKit.spawn_at(w, c, &"dart", p, DartKit.heading(p, centre_dir))
		var centre: Vector3 = DartKit.above(w, centre_dir, bp.move_agl_m)
		OrbitKit.order(w, id, OrderSpec.make(OrderSpec.Kind.MOVE, 0, centre))
		var s: OrbitKit.Stats = OrbitKit.measure(w, id, centre, hold, SETTLE_S, WINDOW_S)
		var what: String = s.text("MOVE from bearing %.0f, band [%.1f, %.1f]" % [bearing, lo, hi], hold)
		print(what)
		assert_bool(s.left_order).override_failure_message(what).is_false()
		assert_int(s.n).override_failure_message(what).is_equal(WINDOW_S * OrbitKit.HZ)
		assert_float(s.lo).override_failure_message(what).is_greater_equal(lo)
		assert_float(s.hi).override_failure_message(what).is_less_equal(hi)
		assert_bool(s.tags.keys() == [AiTag.Tag.MOVE]).override_failure_message(what).is_true()


# HOLD (Dart, Bomber, Scout) holds hold_orbit_radius_m within one build cell; GUARD (Dart, Lancer) holds
# guard_orbit_radius_m with a mean radius error no larger than before AI-53 (and within one build cell).
func test_hold_and_guard_orbits_hold_their_radius() -> void:
	var c: ContentSet = _shipped()
	var cell: float = BookParams.cell_m()
	var runs: Array = [[&"dart", OrderSpec.Kind.HOLD, 80.0], [&"bomber", OrderSpec.Kind.HOLD, 150.0],
		[&"scout", OrderSpec.Kind.HOLD, 150.0], [&"dart", OrderSpec.Kind.GUARD, 80.0], [&"lancer", OrderSpec.Kind.GUARD, 80.0]]
	for run: Array in runs:
		var cls: StringName = run[0]
		var kind: int = run[1]
		var agl: float = run[2]
		var guard: bool = kind == OrderSpec.Kind.GUARD
		var radius: float = float(c.order_rules.raw["guard_orbit_radius_m" if guard else "hold_orbit_radius_m"])
		var w: SimWorld = OrbitKit.world(c, cls)
		var centre_dir: Vector3 = Vector3(1, 0, 0)
		var id: int = OrbitKit.spawn(w, c, cls, centre_dir, 600.0, agl)
		var centre: Vector3 = DartKit.above(w, centre_dir, agl)
		OrbitKit.order(w, id, OrderSpec.make(kind, 0, centre))
		var s: OrbitKit.Stats = OrbitKit.measure(w, id, centre, radius, SETTLE_S, WINDOW_S)
		var what: String = s.text("%s %s" % [cls, "GUARD" if guard else "HOLD"], radius)
		print(what)
		assert_bool(s.left_order).override_failure_message(what).is_false()
		assert_float(s.lo).override_failure_message(what).is_greater_equal(radius - cell)
		assert_float(s.hi).override_failure_message(what).is_less_equal(radius + cell)
		if guard:
			assert_float(s.mean_err).override_failure_message(what).is_less_equal(float(BEFORE_GUARD_ERR_M[cls]))


# AI-56 (AI-53 Architect F4): with no friendly pad a RETURN LOITERs over home on the DB9 orbit law (one orbit law). A
# Dart and a Bomber spawned over the flat datum at no_pad_loiter_altitude_m hold that altitude (within one build cell,
# never sinking faster than SINK_MPS), the hold speed (within HOLD_SPEED_TOL_MPS) and the hold radius (within one build
# cell) for LOITER_S after a SETTLE_S settle. Before (main at 16c18b0, the P-only `_loiter` at v_cruise): Dart 313.3 m
# at 109.7 m/s (63.3 m out), Bomber 285.0 m at 68.2 m/s (35.0 m out); after: both 250.0 m, Dart 69.8-70.1, Bomber
# 67.7-67.8 m/s (its HOLD orbit flies the same 67.7), AGL 399.8-400.3 m, radial speed >= -0.05 m/s.
func test_the_no_pad_loiter_holds_its_altitude_speed_and_radius_for_120_s() -> void:
	var c: ContentSet = _shipped()
	var alt: float = float(c.order_rules.raw["no_pad_loiter_altitude_m"])
	var radius: float = float(c.order_rules.raw["hold_orbit_radius_m"])
	var cell: float = BookParams.cell_m()
	for cls: StringName in [&"dart", &"bomber"]:
		var sd: ShipDef = OrbitKit.ship(c, cls)
		var dp: DartParams = DartParams.from_content(BridgeParams.autopilot_raw(c, sd.autopilot), sd, c)
		var d: AiDriver = AiDriver.new(Rng.new(3))
		var w: SimWorld = OrbitKit.world_on(c, cls, d)
		var id: int = OrbitKit.spawn(w, c, cls, Vector3(1, 0, 0), 0.0, alt)
		OrbitKit.order(w, id, OrderSpec.make(OrderSpec.Kind.RETURN))
		for _k: int in OrbitKit.HZ:
			w.step()
			var _e: Array[SimEvent] = w.drain_events()
		var centre: Vector3 = d.state.home[EntityId.slot(id)]   # no pad: home = where the brain first thought
		var s: OrbitKit.Stats = OrbitKit.measure(w, id, centre, radius, SETTLE_S, LOITER_S)
		var what: String = s.text("%s no-pad LOITER at %.0f m AGL, hold %.0f m/s" % [cls, alt, dp.hold_speed], radius)
		print(what)
		assert_bool(s.left_order).override_failure_message(what).is_false()
		assert_int(s.n).override_failure_message(what).is_equal(LOITER_S * OrbitKit.HZ)
		assert_bool(s.tags.keys() == [AiTag.Tag.LOITER]).override_failure_message(what).is_true()
		assert_float(s.lo).override_failure_message(what).is_greater_equal(radius - cell)
		assert_float(s.hi).override_failure_message(what).is_less_equal(radius + cell)
		assert_float(s.agl_lo).override_failure_message(what).is_greater_equal(alt - cell)
		assert_float(s.agl_hi).override_failure_message(what).is_less_equal(alt + cell)
		assert_float(s.vr_lo).override_failure_message(what).is_greater_equal(-SINK_MPS)
		assert_float(s.v_lo).override_failure_message(what).is_greater_equal(dp.hold_speed - HOLD_SPEED_TOL_MPS)
		assert_float(s.v_hi).override_failure_message(what).is_less_equal(dp.hold_speed + HOLD_SPEED_TOL_MPS)


# AI-56: one orbit law: DartModes has no second (LOITER) orbit function; the no-pad LOITER calls `_orbit`.
func test_dart_modes_has_one_orbit_law() -> void:
	var names: PackedStringArray = PackedStringArray()
	for m: Dictionary in (DartModes as Script).get_script_method_list():
		var _ok: bool = names.append(str(m["name"]))
	assert_bool(names.has("_orbit")).is_true()
	assert_bool(names.has("_loiter")).override_failure_message(", ".join(names)).is_false()


# The L2b hold (SC-06: two Darts RETURN to one pad 1 s apart, the second holds) is LandingController's orbit (sim/steer),
# not DartModes': its mean radius error over the HOLD ticks is no larger than before AI-53.
func test_the_l2b_hold_radius_error_is_no_larger_than_before() -> void:
	var sc: LandingScenario = LandingScenario.new(Terrain.new(), RulesDef.LIFT_SPEED_SCALED)
	sc.world.service_ticks = 20 * 30
	var pad_dir: Vector3 = Ai05Kit.geo(40.0, 22.5)
	var pad: int = sc.world.add_pad(pad_dir)
	var p0: Vector3 = _at(pad_dir, 2000.0, 90.0, 300.0)
	var p1: Vector3 = _at(pad_dir, 2110.0, 92.0, 300.0)
	var _a: int = sc.add_ship(&"dart", p0, DartKit.heading(p0, pad_dir), 110.0, pad, true)
	var _b: int = sc.add_ship(&"dart", p1, DartKit.heading(p1, pad_dir), 110.0, pad, false)
	var acc: PackedFloat64Array = PackedFloat64Array([0.0, 0.0])   # sum |err|, HOLD ticks
	sc.on_tick = func(s: LandingScenario, t: int) -> void:
		if t == 30:
			s.start_return(1, pad)
		var id: int = s.world.ids[1]
		if s.world.flying(1) and s.pilots[1].phase(id, s.st) == LandingController.Phase.HOLD:
			var q: Vector3 = s.world.ss[1].p
			acc[0] += absf(q.angle_to(s.world.pos(pad)) * Sphere.PLANET_RADIUS - s.pilots[1].prm.hold_radius_m)
			acc[1] += 1.0
	assert_bool(sc.run(240 * 30)).is_true()
	var err: float = acc[0] / maxf(acc[1], 1.0)
	var what: String = "SC-06 L2b hold: mean |err| %.4f m over %d ticks (before %.4f)" % [err, int(acc[1]), BEFORE_L2B_ERR_M]
	print(what)
	assert_float(acc[1]).override_failure_message(what).is_greater(0.0)
	assert_float(err).override_failure_message(what).is_less_equal(BEFORE_L2B_ERR_M)


static func _at(center: Vector3, dist: float, az_deg: float, agl: float) -> Vector3:
	var f: Basis = Sphere.tangent_frame(center)
	var az: float = deg_to_rad(az_deg)
	var b: Vector3 = f.y * cos(az) + f.x * sin(az)
	var r: float = Sphere.PLANET_RADIUS
	return (center * cos(dist / r) + b * sin(dist / r)) * (r + agl)
