extends GdUnitTestSuite
## AI-54 (BUG-6 follow-up): the LandingWorld fake mirrors the A-158 landing band (R0 B.33 A-158, as sim Collision does
## since BUG-6): the pad volume's upper bound is r + 0.5 + g, g = max(0, (Terrain.surface_point(ship direction) -
## pos[pad]) . up[pad]). Fixture: a 15 degree plane with a pad at its centre (height 0 there), a ship 8 m uphill
## resting on the ground, so its altitude above the deck is r + 2.14 m, above r + 0.5 and only inside the band through g.

const OFF_UPHILL_M: float = 8.0   ## AI-54 acceptance: the touchdown 8 m uphill of the pad centre
const SLOPE_DEG: float = 15.0


## Ground is a plane through the pad centre (height 0), rising by `k` (tan of the slope) per metre of arc uphill.
class PlaneTerrain extends Terrain:
	var center: Vector3 = Vector3.RIGHT
	var uphill: Vector3 = Vector3.UP
	var k: float = 0.0

	func height_at(dir: Vector3) -> float:
		return k * Sphere.PLANET_RADIUS * (dir - center).dot(uphill)


func test_a_15_degree_pad_takes_an_8_m_uphill_touchdown_as_landed() -> void:
	var t: PlaneTerrain = PlaneTerrain.new()
	t.center = Ai05Kit.geo(40.0, 22.5)
	t.uphill = Sphere.tangent_frame(t.center).y
	t.k = tan(deg_to_rad(SLOPE_DEG))
	var world: LandingWorld = LandingWorld.new(t, FlightTestKit.common(), FlightTestKit.rules(RulesDef.LIFT_SPEED_SCALED))
	var pad: int = world.add_pad(t.center)
	var dart: ShipDef = FlightTestKit.ship(&"dart")
	var ground_dir: Vector3 = t.center * cos(OFF_UPHILL_M / Sphere.PLANET_RADIUS) \
		+ t.uphill * sin(OFF_UPHILL_M / Sphere.PLANET_RADIUS)
	var p: Vector3 = ground_dir.normalized() * (Sphere.PLANET_RADIUS + t.height_at(ground_dir) + dart.bounding_radius)
	var n: Vector3 = p.normalized()
	# Tail-down ship (fwd = pad normal, so the tilt is 0), at rest, resting on the slope.
	var s: ShipState = FlightTestKit.spawn(dart, p, n, t.uphill, Vector3.ZERO)
	var _id: int = world.add_ship(dart, s)
	var alt: float = (p - world.pad_pos[0]).dot(world.pad_up[0])
	# Premise: above the plain A-31 band (r + 0.5), so only the A-158 g term admits the ship.
	assert_float(alt).override_failure_message("alt %.2f must exceed r + 0.5 = %.2f" % [alt, dart.bounding_radius + 0.5]) \
		.is_greater(dart.bounding_radius + 0.5)
	world.step_ship(0, PilotInput.new())
	var td: Vector4 = world.touchdown[0]
	var what: String = "outcome %d td %s" % [world.outcome[0], td]
	assert_int(world.outcome[0]).override_failure_message(what).is_equal(LandingWorld.Outcome.LANDED)
	assert_int(world.dock_pad[0]).override_failure_message(what).is_equal(pad)
	assert_float(td.x).override_failure_message(what).is_less_equal(FlightTestKit.common().landing_safe_v_vert)
