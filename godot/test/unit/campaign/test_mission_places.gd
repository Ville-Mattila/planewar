extends GdUnitTestSuite
## GD-64 (R0 B.41 A-195 (2)): `MissionPlaces` resolves every anchor, the offset, the facing and the height, on hand-made features.

const FEATURES: Dictionary = {
	"nodes": [{"id": "home_field_a_s1", "kind": "ore_field", "slot": 1, "dir": [0.0, 0.9396926, 0.3420201]}],
	"named_features": [{"id": "rim", "type": "crater", "dir": [1.0, 0.0, 0.0]}],
	"start_slots": [{"slot": 1, "dir": [0.0, 1.0, 0.0], "facing_dir": [0.0, 0.0, 1.0]}],
}
const EPS: Vector3 = Vector3(0.0001, 0.0001, 0.0001)


func _places(entities: Array, start_kit: Variant = null) -> MissionPlaces:
	var m: MissionDef = MissionDef.from_dict({"id": "m", "map": "cradle", "player_slot": 1, "teams": [[1]], "rules": {"start_kit": start_kit},
			"objectives": [{"id": "o1", "kind": "SURVIVE_UNTIL", "params": {"s": 1}}], "fail": [], "entities": entities})
	assert_array(m.errors).is_empty()
	return MissionPlaces.new(m, FEATURES, 300.0)


func _tagged(place: Dictionary) -> Dictionary:
	return {"tag": "t", "place": place}


func test_each_anchor() -> void:
	assert_vector(_places([_tagged({"lat": 90, "lon": 0})]).dir(0)).is_equal_approx(Vector3.BACK, EPS)
	assert_vector(_places([_tagged({"lat": 0, "lon": 90})]).dir(0)).is_equal_approx(Vector3.UP, EPS)
	assert_vector(_places([_tagged({"feature": "rim"})]).dir(0)).is_equal_approx(Vector3.RIGHT, EPS)
	assert_vector(_places([_tagged({"feature": "home_field_a_s1"})]).dir(0)).is_equal_approx(Vector3(0.0, 0.9396926, 0.3420201), EPS)
	assert_vector(_places([_tagged({"slot": 1})]).dir(0)).is_equal_approx(Vector3.UP, EPS)


func test_offset_and_facing_use_the_compass() -> void:
	var p: MissionPlaces = _places([_tagged({"feature": "rim", "bearing_deg": 90, "distance_m": 900, "facing_deg": 90, "alt_m": 250})])
	assert_float(Sphere.great_circle(Vector3.RIGHT, p.dir(0))).is_equal_approx(900.0, 0.5)
	assert_float(rad_to_deg(Sphere.bearing(Vector3.RIGHT, p.dir(0)))).is_equal_approx(90.0, 0.1)
	assert_float(p.dir(0).y).is_greater(0.0)                       # east of +X is +Y
	assert_float(p.facing(0).dot(Vector3.UP)).is_greater(0.98)
	assert_float(p.alt_m(0)).is_equal(250.0)
	var north: MissionPlaces = _places([_tagged({"feature": "rim", "bearing_deg": 0, "distance_m": 600})])
	assert_float(north.dir(0).z).is_greater(0.0)
	assert_vector(north.facing(0)).is_equal_approx(Vector3(-north.dir(0).z, 0.0, north.dir(0).x), EPS)   # facing defaults to north


func test_dock_resolves_to_the_pad_s_place() -> void:
	var p: MissionPlaces = _places([{"tag": "base", "def": "core", "slot": 1, "place": {"feature": "rim"}},
			{"tag": "ship", "def": "dart", "slot": 1, "place": {"dock": "tag:base"}}], [])
	assert_vector(p.dir(1)).is_equal(p.dir(0))
	var kit: MissionPlaces = _places([{"def": "dart", "slot": 1, "place": {"dock": "core"}}, {"def": "dart", "slot": 1, "place": {"dock": "shipyard"}}])
	assert_vector(kit.dir(0)).is_equal_approx(Vector3.UP, EPS)
	assert_float(Sphere.great_circle(kit.dir(0), kit.dir(1))).is_equal_approx(300.0, 0.5)


func test_the_kit_shipyard_is_where_the_sim_stands_it() -> void:
	var setup: MatchSetup = MatchSetup.new()
	var _a: MatchSetup = setup.add(MatchSlot.make(1, 0, &"", PlayerTable.KIND_HUMAN))
	var c: ContentSet = Ai16Kit.content()
	var w: SimWorld = MatchWorldBuilder.build_world(setup, c)
	var m: MissionDef = MissionDef.from_dict({"id": "m", "map": "cradle", "player_slot": 1, "teams": [[1]], "objectives": [], "fail": [],
			"entities": [{"def": "dart", "slot": 1, "place": {"dock": "shipyard"}}]})
	var p: MissionPlaces = MissionPlaces.new(m, MatchWorldBuilder.map_features(setup), c.economy.start_adjacent_dist_m)
	var yard: Vector3 = w.store().pos[EconomyTestKit.find(w, &"shipyard", 1)]
	assert_float(Sphere.great_circle(yard, p.dir(0))).is_less(WorldDefs.build_cell_m() * 2.0)


func test_positions_hold_features_and_tags_at_height() -> void:
	var p: MissionPlaces = _places([{"tag": "ring", "place": {"feature": "rim", "alt_m": 300}}])
	var at: Dictionary = p.positions(func(_d: Vector3) -> float: return 12.0)
	assert_int(at.size()).is_equal(3)
	assert_vector(at[&"rim"]).is_equal_approx(Vector3.RIGHT * (Sphere.PLANET_RADIUS + 12.0), Vector3.ONE * 0.01)
	assert_vector(at[&"ring"]).is_equal_approx(Vector3.RIGHT * (Sphere.PLANET_RADIUS + 312.0), Vector3.ONE * 0.01)


func test_an_unknown_feature_or_slot_is_an_error() -> void:
	var p: MissionPlaces = _places([_tagged({"feature": "nope"}), {"tag": "u", "place": {"slot": 7, "bearing_deg": 10, "distance_m": 50}}])
	assert_int(p.errors.size()).is_equal(2)
	assert_vector(p.dir(0)).is_equal(Vector3.ZERO)
	assert_vector(p.dir(1)).is_equal(Vector3.ZERO)
	assert_int(p.positions(func(_d: Vector3) -> float: return 0.0).size()).is_equal(2)
