extends GdUnitTestSuite
## ART-29 (R0 A-79 (2)): `StartRefineries` reads the baked `start_refinery_s<n>` nodes; `EconomyHub.spawn_start_kit`
## stands the Refinery there when the Core is the baked start slot's, and keeps the `start_refinery_dist_m` rule
## toward Home Field A otherwise. Cradle: the same point as the rule; anvil: bearing 70, 480 m (02 s9.2).

const R: float = Sphere.PLANET_RADIUS
const SLOT0: Vector3 = Vector3(0.923879533, 0.382683432, 0.0)    # start slot 0 of cradle and anvil (lon 22.5)
const CRADLE_FIELD_A: Vector3 = Vector3(0.838630392, 0.544700895, 0.0)   # home_field_a_s0 of cradle
const MAPS: String = "res://content/maps/"


func _world(map_id: StringName) -> SimWorld:
	var w: SimWorld = SimWorld.new(WorldTestKit.content())
	var map: MapDef = MapDef.new()
	map.id = map_id
	var res: Result = w.load_map(map, 7, WorldTestKit.rules())
	assert(res.ok, res.message)
	w.add_player(0, 0, &"", PlayerTable.KIND_HUMAN)
	return w


func sr_dir() -> Vector3:
	var sr: StartRefineries = StartRefineries.new()
	var _n: int = sr.load_map_dir(MAPS + "anvil")
	return sr.dir_for(0, SLOT0)


func _refinery_pos(w: SimWorld) -> Vector3:
	return w.store().pos[EconomyTestKit.find(w, &"refinery")]


func _bearing_deg(from: Vector3, to: Vector3) -> float:
	var n: Vector3 = from.normalized()
	var east: Vector3 = Vector3.BACK.cross(n).normalized()
	var north: Vector3 = n.cross(east)
	var t: Vector3 = to.normalized() - n * to.normalized().dot(n)
	return fposmod(rad_to_deg(atan2(t.dot(east), t.dot(north))), 360.0)


func test_load_map_dir_reads_one_refinery_per_start_slot() -> void:
	var sr: StartRefineries = StartRefineries.new()
	assert_int(sr.load_map_dir(MAPS + "anvil")).is_equal(8)
	assert_int(sr.load_map_dir(MAPS + "anvil")).is_equal(8)            # a second call never doubles it
	assert_int(sr.load_map_dir(MAPS + "tiny_test")).is_equal(0)        # no baked refinery: the rule applies
	assert_int(sr.load_map_dir(MAPS + "no_such_map")).is_equal(-1)


func test_dir_for_needs_the_baked_core() -> void:
	var sr: StartRefineries = StartRefineries.new()
	var _n: int = sr.load_map_dir(MAPS + "anvil")
	for k: int in 8:
		var core: Vector3 = Vector3(cos(deg_to_rad(22.5 + 45.0 * k)), sin(deg_to_rad(22.5 + 45.0 * k)), 0.0)
		assert_bool(sr.dir_for(k, core) != Vector3.ZERO).is_true()
	assert_vector(sr.dir_for(0, SLOT0 + Vector3(0.0, 0.0, 2.0 / R))).is_not_equal(Vector3.ZERO)   # a few metres off still the baked Core
	assert_vector(sr.dir_for(0, Vector3.RIGHT)).is_equal(Vector3.ZERO)  # another Core position: the rule applies
	assert_vector(sr.dir_for(9, SLOT0)).is_equal(Vector3.ZERO)          # no such start slot


func test_cradle_refinery_is_where_the_rule_puts_it() -> void:
	var w: SimWorld = _world(&"cradle")
	assert_bool(w.spawn_start_kit(0, SLOT0, CRADLE_FIELD_A)).is_true()
	var eco: EconomyDef = WorldTestKit.content().economy
	var along: Vector3 = (CRADLE_FIELD_A - SLOT0 * CRADLE_FIELD_A.dot(SLOT0)).normalized()
	var a: float = eco.start_refinery_dist_m / R
	var rule: Vector3 = SLOT0 * cos(a) + along * sin(a)             # EconomyHub._step, the pre-ART-29 point
	var refinery: int = EconomyTestKit.find(w, &"refinery")
	assert_int(w.store().anchor_cell[refinery]).is_equal(Sphere.cell_of(rule, Sphere.GRID_BUILD))   # same build cell as the rule
	assert_float(acos(clampf(_refinery_pos(w).normalized().dot(rule), -1.0, 1.0)) * R).is_less(WorldDefs.build_cell_m())   # 02 s9.2: bearing 90, 500 m


func test_anvil_refinery_follows_the_recipe_bearing() -> void:
	var w: SimWorld = _world(&"anvil")
	var field_a: Vector3 = Vector3(0.0, 0.0, 0.0)
	var feats: Variant = JSON.parse_string(FileAccess.get_file_as_string(MAPS + "anvil/features.json"))
	for n: Variant in (feats as Dictionary)["nodes"]:
		if (n as Dictionary)["id"] == "home_field_a_s0":
			var v: Array = (n as Dictionary)["dir"]
			field_a = Vector3(v[0], v[1], v[2])
	assert_bool(w.spawn_start_kit(0, SLOT0, field_a)).is_true()
	var core: Vector3 = w.store().pos[EconomyTestKit.find(w, &"core")]
	var ref: Vector3 = _refinery_pos(w)
	assert_float(_bearing_deg(core, ref)).is_equal_approx(70.0, 2.0)         # 02 s9.2: bearing 70 ...
	assert_float(Sphere.great_circle(core, ref)).is_equal_approx(480.0, WorldDefs.build_cell_m())
	assert_int(w.store().anchor_cell[EconomyTestKit.find(w, &"refinery")]).is_equal(Sphere.cell_of(sr_dir(), Sphere.GRID_BUILD))   # ... 480 m


## The shipped match path (MatchWorldBuilder) lays out all 8 kits; every structure's worst footprint slope must be
## buildable (Build._check_cells would reject above build_max_slope_deg). Returns the worst per slot.
func _worst_slopes(map_id: StringName) -> PackedFloat32Array:
	var setup: MatchSetup = MatchSetup.new()
	setup.map_id = map_id
	for k: int in 8:
		var _a: MatchSetup = setup.add(MatchSlot.make(k, k % 2, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var w: SimWorld = MatchWorldBuilder.build_world(setup, WorldTestKit.content())
	assert_object(w).is_not_null()
	var out: PackedFloat32Array = PackedFloat32Array()
	var _r: int = out.resize(8)
	var b: Build = w.economy().build
	var st: EntityStore = w.store()
	for s: int in st.structures:
		if st.owner[s] >= 8:
			continue   # the neutral Relay Stations
		var worst: float = 0.0
		for c: int in b.footprint_cells(st.def_id[s], st.anchor_cell[s], b.rot[s]):
			worst = maxf(worst, b.grid.slope_deg(c))
		out[st.owner[s]] = maxf(out[st.owner[s]], worst)
	return out


func test_every_start_kit_footprint_is_buildable_on_every_slot() -> void:
	var limit: float = WorldTestKit.content().economy.build_max_slope_deg
	for map_id: StringName in [&"cradle", &"anvil"]:
		var worst: PackedFloat32Array = _worst_slopes(map_id)
		for k: int in 8:
			assert_float(worst[k]).override_failure_message("%s slot %d worst slope %.1f" % [map_id, k, worst[k]]).is_less_equal(limit)
