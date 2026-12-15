extends GdUnitTestSuite
## ART-43: `VfxPool` draws live effects through one MultiMesh per `VfxCatalog.Shape` (07 s5.3 particle draw row), the
## growth and fade live in the shader, and the router flashes the explosion lights for a lost structure.

const SURFACE: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
const MAX_DRAW_ITEMS: int = 8

var _pool: VfxPool


func before_test() -> void:
	_pool = auto_free(VfxPool.new())
	add_child(_pool)
	_pool.setup(700)
	_pool.quad_cap = 100000


func _batch(shape: int) -> VfxBatch:
	return _pool.get_child(shape) as VfxBatch


func _spam(n: int) -> void:
	var ids: PackedStringArray = VfxCatalog.ids()
	for i: int in n:
		var _s: bool = _pool.spawn(StringName(ids[i % ids.size()]), SURFACE + Vector3(float(i % 40), 0.0, 0.0))


func test_draw_items_owned_by_the_pool_stay_at_or_under_eight() -> void:
	assert_int(_pool.get_child_count()).is_equal(VfxCatalog.Shape.size())
	for n: int in [0, 1, 50, 700, 3000]:
		_spam(n)
		var draws: int = 0
		for c: Node in _pool.get_children():
			assert_bool(c is VfxBatch).is_true()   # no per-effect node, only the shape batches
			draws += (c as VfxBatch).draw_calls()
		assert_int(draws).is_less_equal(MAX_DRAW_ITEMS)
		assert_int(_pool.get_child_count()).is_equal(VfxCatalog.Shape.size())


func test_no_node_is_added_per_effect() -> void:
	_spam(2000)
	_pool.update(0.01)
	assert_int(_pool.get_child_count()).is_equal(VfxCatalog.Shape.size())
	assert_int(_pool.active_count()).is_greater(0)


func test_batches_hold_exactly_the_live_effects() -> void:
	_spam(600)
	for step: int in 12:
		_pool.update(0.15)
		var total: int = 0
		for k: int in VfxCatalog.Shape.size():
			var b: VfxBatch = _batch(k)
			assert_int(b.multimesh.visible_instance_count).is_equal(b.count)
			total += b.count
			for i: int in b.count:   # dense index and owning slot agree both ways
				var slot: int = b.slots[i]
				assert_int(_pool._dense[slot]).is_equal(i)
				assert_int(_pool._shape[slot]).is_equal(k)
				assert_int(_pool._live[slot]).is_equal(1)
		assert_int(total).is_equal(_pool.active_count())
	assert_int(_pool.active_count()).is_equal(0)


func test_a_full_pool_recycles_slots_without_growing_the_batch() -> void:
	var small: VfxPool = auto_free(VfxPool.new())
	add_child(small)
	small.setup(4)
	for i: int in 9:
		assert_bool(small.spawn(&"vfx_hit_spark", SURFACE + Vector3(float(i), 0.0, 0.0))).is_true()
	var b: VfxBatch = small.get_child(VfxCatalog.shape(&"vfx_hit_spark")) as VfxBatch
	assert_int(b.count).is_equal(4)
	assert_int(small.active_count()).is_equal(4)
	assert_int(small.live_quads()).is_equal(4 * VfxBudget.quads(&"vfx_hit_spark"))


func test_instance_carries_tint_birth_life_mode_and_intensity() -> void:
	var id: StringName = &"vfx_explosion_ship"
	_pool.update(0.5)   # a non-zero pool clock
	assert_bool(_pool.spawn(id, SURFACE, 2.0)).is_true()
	var b: VfxBatch = _batch(VfxCatalog.shape(id))
	var cu: Color = b.custom_of(0)
	assert_float(cu.r).is_equal_approx(0.5, 0.0001)
	assert_float(cu.g).is_equal_approx(VfxCatalog.life_s(id), 0.0001)
	assert_float(cu.b).is_equal(VfxPool.MODE_SWELL)
	assert_float(cu.a).is_equal_approx(VfxCatalog.intensity(id), 0.0001)
	assert_float(b.color_of(0).r).is_equal_approx(VfxCatalog.color(id).r, 0.001)
	assert_float(b.transform_of(0).basis.y.length()).is_equal_approx(VfxCatalog.size_m(id) * 2.0, 0.001)   # base size; the shader swells it


func test_shader_computes_growth_and_fade_from_the_pool_clock() -> void:
	var m: ShaderMaterial = _pool.material_for(&"vfx_hit_spark")
	assert_bool(m.shader.code.contains("INSTANCE_CUSTOM")).is_true()
	assert_bool(m.shader.code.contains("sqrt(t)")).is_true()
	_pool.update(0.25)
	_pool.update(0.25)
	assert_float(m.get_shader_parameter(&"clock") as float).is_equal_approx(0.25, 0.0001)   # nothing live: the clock restarts each update
	var _s: bool = _pool.spawn(&"vfx_hit_spark", SURFACE)
	_pool.update(0.1)
	_pool.update(0.05)
	assert_float(m.get_shader_parameter(&"clock") as float).is_equal_approx(0.4, 0.0001)
	assert_float(m.get_shader_parameter(&"shrink_fraction") as float).is_equal_approx(VfxPool.SHRINK_FRACTION, 0.0001)


func test_one_shared_material_and_hand_set_aabb() -> void:
	var first: ShaderMaterial = _pool.material_for(&"vfx_hit_spark")
	for id: String in VfxCatalog.ids():
		assert_object(_pool.material_for(StringName(id))).is_same(first)
	assert_object(_pool.material_for(&"vfx_nope")).is_null()
	for k: int in VfxCatalog.Shape.size():
		var b: VfxBatch = _batch(k)
		assert_object(b.material_override).is_same(first)
		assert_float(b.multimesh.custom_aabb.size.x).is_greater(Sphere.PLANET_RADIUS * 2.0)
		assert_int(b.multimesh.instance_count).is_equal(700)


func test_prewarm_draws_every_shape_through_the_shared_material() -> void:
	var ids: PackedStringArray = VfxPrewarm.load_list()
	assert_int(VfxPrewarm.run(_pool, ids, SURFACE)).is_equal(ids.size())
	for k: int in VfxCatalog.Shape.size():
		assert_int(_batch(k).multimesh.visible_instance_count).is_greater(0)
	VfxPrewarm.finish(_pool)
	for k: int in VfxCatalog.Shape.size():
		assert_int(_batch(k).multimesh.visible_instance_count).is_equal(0)
	assert_int(_pool.live_quads()).is_equal(0)


func test_clear_empties_every_batch_and_the_counters() -> void:
	_spam(300)
	_pool.clear()
	assert_int(_pool.active_count()).is_equal(0)
	assert_int(_pool.live_quads()).is_equal(0)
	assert_int(_pool.live_of(&"vfx_hit_spark")).is_equal(0)
	for k: int in VfxCatalog.Shape.size():
		assert_int(_batch(k).count).is_equal(0)
	assert_bool(_pool.spawn(&"vfx_hit_spark", SURFACE)).is_true()
	assert_int(_pool.active_count()).is_equal(1)


# --- router hook (ExplosionLights) ---

func _lights() -> ExplosionLights:
	var l: ExplosionLights = auto_free(ExplosionLights.new())
	add_child(l)
	l.setup()
	return l


func _lost(pos: Vector3) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = SimEvent.Kind.STRUCTURE_LOST
	e.pos = pos
	return e


func test_router_flashes_a_light_for_a_lost_structure_only() -> void:
	var r: VfxRouter = VfxRouter.new(_pool)
	r.lights = _lights()
	var view: StubSimView = StubSimView.new()
	var _n: int = r.handle(_lost(SURFACE), view)
	assert_int(r.lights.active_count()).is_equal(1)
	var death: SimEvent = SimEvent.new()
	death.kind = SimEvent.Kind.DEATH
	death.pos = SURFACE
	var _m: int = r.handle(death, view)
	assert_int(r.lights.active_count()).is_equal(1)


func test_router_without_lights_or_with_a_zero_cap_draws_no_light() -> void:
	var r: VfxRouter = VfxRouter.new(_pool)
	var view: StubSimView = StubSimView.new()
	assert_int(r.handle(_lost(SURFACE), view)).is_equal(1)   # no lights attached: the effect still spawns
	r.lights = _lights()
	r.lights.set_cap(0)
	var _n: int = r.handle(_lost(SURFACE), view)
	assert_int(r.lights.active_count()).is_equal(0)


func test_every_catalog_tint_reaches_the_instance_colour_on_all_shapes() -> void:
	var shapes: Dictionary = {}
	for id: String in VfxCatalog.ids():
		var sid: StringName = StringName(id)
		var p: VfxPool = auto_free(VfxPool.new())
		add_child(p)
		p.setup(4)
		assert_bool(p.spawn(sid, SURFACE)).is_true()
		var sh: int = VfxCatalog.shape(sid)
		shapes[sh] = true
		var c: Color = (p.get_child(sh) as VfxBatch).color_of(0)
		var want: Color = VfxCatalog.color(sid)
		assert_float(c.r).is_equal_approx(want.r, 0.0001)
		assert_float(c.g).is_equal_approx(want.g, 0.0001)
		assert_float(c.b).is_equal_approx(want.b, 0.0001)
		assert_float(c.a).is_equal_approx(want.a, 0.0001)
	assert_int(shapes.size()).is_equal(VfxCatalog.Shape.size())
	# non-1.0 channels: cyan scaffold (QUAD) and yellow muzzle flash (QUAD) are not white
	var cyan: Color = VfxCatalog.color(&"vfx_build_scaffold")
	assert_float(cyan.r).is_less(0.5)
	assert_float(VfxCatalog.color(&"vfx_muzzle_flash").b).is_less(0.8)


func test_clock_rebases_without_changing_any_effect_phase() -> void:
	var id: StringName = &"vfx_alert_ring"
	assert_bool(_pool.spawn_static(id, SURFACE, 5000.0)).is_true()
	var m: ShaderMaterial = _pool.material_for(id)
	var b: VfxBatch = _batch(VfxCatalog.shape(id))
	for k: int in 3:
		_pool.update(400.0)
	assert_float(m.get_shader_parameter(&"clock") as float).is_equal_approx(1200.0, 0.01)
	assert_float(b.custom_of(0).r).is_equal_approx(0.0, 0.0001)
	var phase_before: float = 1200.0 - b.custom_of(0).r
	_pool.update(1.0)   # past REBASE_S: clock and birth shift together
	var clock: float = m.get_shader_parameter(&"clock") as float
	assert_float(clock).is_equal_approx(201.0, 0.01)
	assert_float(b.custom_of(0).r).is_equal_approx(-VfxPool.REBASE_S, 0.01)
	assert_float(clock - b.custom_of(0).r).is_equal_approx(phase_before + 1.0, 0.01)   # phase advanced by the 1 s only
	assert_int(_pool.active_count()).is_equal(1)
