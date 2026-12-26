extends GdUnitTestSuite
## UX-59: placeholder meshes face outward (Godot draws clockwise faces, so the stored normal is opposite the
## right-hand one and points away from the solid), and the pad placeholder leaves the landing circle clear.


func _faces(mesh: ArrayMesh) -> Array:
	var a: Array = mesh.surface_get_arrays(0)
	return [a[Mesh.ARRAY_VERTEX], a[Mesh.ARRAY_NORMAL]]


## Every triangle: clockwise seen from its normal's side, and the normal points away from `centre_of(centroid)`.
func _assert_outward(mesh: ArrayMesh, centre_of: Callable, what: String) -> void:
	var f: Array = _faces(mesh)
	var v: PackedVector3Array = f[0]
	var n: PackedVector3Array = f[1]
	for t: int in floori(float(v.size()) / 3.0):
		var rh: Vector3 = (v[t * 3 + 1] - v[t * 3]).cross(v[t * 3 + 2] - v[t * 3]).normalized()
		assert_float(rh.dot(n[t * 3])).override_failure_message("%s tri %d winding" % [what, t]).is_less(-0.99)
		var mid: Vector3 = (v[t * 3] + v[t * 3 + 1] + v[t * 3 + 2]) / 3.0
		var centre: Vector3 = centre_of.call(mid)
		assert_float(n[t * 3].dot(mid - centre)).override_failure_message("%s tri %d inward" % [what, t]).is_greater(0.0)


func test_ship_ground_and_tower_faces_point_outward() -> void:
	_assert_outward(PlaceholderMeshes.mesh_for(DefRanges.K_SHIP), func(_m: Vector3) -> Vector3: return Vector3(0, 0.05, 0), "ship")
	_assert_outward(PlaceholderMeshes.mesh_for(DefRanges.K_GROUND), func(_m: Vector3) -> Vector3: return Vector3(0, 0.35, 0), "box")
	_assert_outward(PlaceholderMeshes.mesh_for(DefRanges.K_STRUCTURE), func(_m: Vector3) -> Vector3: return Vector3(0, 0.7, 0), "tower")


func test_pad_mesh_faces_point_outward() -> void:
	var block: Vector3 = Vector3(0, PlaceholderMeshes.PAD_DECK_TOP + PlaceholderMeshes.PAD_BLOCK_HEIGHT * 0.5, PlaceholderMeshes.PAD_BLOCK_Z)
	var deck: Vector3 = Vector3(0, (PlaceholderMeshes.PAD_DECK_TOP + PlaceholderMeshes.PAD_DECK_BOTTOM) * 0.5, 0)
	_assert_outward(PlaceholderMeshes.pad_mesh(), func(m: Vector3) -> Vector3:
		return block if m.y > PlaceholderMeshes.PAD_DECK_TOP + 0.001 else deck, "pad")


func test_flat_quad_front_faces_up() -> void:
	var f: Array = _faces(PlaceholderMeshes.flat_quad())
	var v: PackedVector3Array = f[0]
	for t: int in 2:
		assert_float((v[t * 3 + 1] - v[t * 3]).cross(v[t * 3 + 2] - v[t * 3]).y).is_less(0.0)
		assert_vector(f[1][t * 3]).is_equal_approx(Vector3.UP, Vector3.ONE * 0.001)


func test_pad_mesh_fits_the_far_budget_and_keeps_every_pad_clear() -> void:
	assert_int(PlaceholderMeshes.triangles_of(PlaceholderMeshes.pad_mesh())).is_between(1, PlaceholderMeshes.FAR_TRI_BUDGET)
	var content: ContentSet = WorldTestKit.content()
	var defs: WorldDefs = WorldDefs.new(content)
	var table: EntityClassTable = EntityClassTable.from_content(content)
	assert_int(table.group_count()).is_between(1, 8)
	var clear: float = PlaceholderMeshes.PAD_CLEAR * cos(PI / float(PlaceholderMeshes.HEX_SIDES))
	var v: PackedVector3Array = _faces(PlaceholderMeshes.pad_mesh())[0]
	for p: Vector3 in v:
		if p.y > PlaceholderMeshes.PAD_DECK_TOP + 0.001:
			assert_float(Vector2(p.x, p.z).length()).is_greater(clear)
	var pads: int = 0
	for d: StructureDef in content.structures:
		var mesh: ArrayMesh = table.group_mesh(table.group_of(d.def_id))
		if d.pad_radius_m > 0.0:
			pads += 1
			assert_object(mesh).override_failure_message(String(d.id)).is_same(PlaceholderMeshes.pad_mesh())
			var r: float = defs.radius_of(d.def_id)
			assert_float(d.pad_radius_m / r).is_less_equal(clear)
			# The deck stays under the tail of a docked Dart (centre 6 m up, tail 5.4 m below it).
			assert_float(PlaceholderMeshes.PAD_DECK_TOP * r).is_less(0.6)
		else:
			assert_object(mesh).override_failure_message(String(d.id)).is_same(PlaceholderMeshes.mesh_for(DefRanges.K_STRUCTURE))
	assert_int(pads).is_greater_equal(5)


## The wiring: what the player sees is the pad mesh, both as a pooled view and in the `_Far` pool.
func test_pooled_and_far_views_of_a_pad_structure_draw_the_pad_mesh() -> void:
	var table: EntityClassTable = EntityClassTable.from_content(WorldTestKit.content())
	var core: int = WorldTestKit.def_id(&"core")
	var at: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
	for view_cap: int in [4, 0]:
		var cfg: EntityViewConfig = EntityViewConfig.new()
		cfg.view_cap = view_cap
		var pool: EntityViewPool = auto_free(EntityViewPool.new()) as EntityViewPool
		add_child(pool)
		pool.setup(cfg, table, UnitMaterialCache.new())
		pool.cam_pos = at + Vector3(0.0, 0.0, 100.0)
		var v: StubSimView = StubSimView.new()
		var id: int = v.put(0, at, core, 0, 52.0)
		pool.sync(v, 0.0)
		if view_cap > 0:
			assert_object(pool.view_for(id).mesh).is_same(PlaceholderMeshes.pad_mesh())
		else:
			var far: MultiMeshPool = pool.far.pools[table.group_of(core)]
			assert_int(far.count).is_equal(1)
			assert_object(far.multimesh.mesh).is_same(PlaceholderMeshes.pad_mesh())
