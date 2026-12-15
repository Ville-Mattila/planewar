extends GdUnitTestSuite
## ART-16: VFX set A (07 s6): per-id live caps, the particle-quad budget under a 2,000-quad stress, the debris
## MultiMesh, weapon effects, router debris and the scorch quad.

const SURFACE: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)

var _pool: VfxPool
var _by_look: Dictionary = {}   ## buffer-row look key -> effect id (built once)


func before_test() -> void:
	_pool = auto_free(VfxPool.new())
	add_child(_pool)
	_pool.setup(256)


func test_budget_table_covers_the_catalog_set_a_ids() -> void:
	for id: StringName in [&"vfx_muzzle_flash", &"vfx_tracer", &"vfx_hit_spark", &"vfx_rocket_flame", &"vfx_flak_burst",
			&"vfx_rail_beam", &"vfx_bomb_impact_s", &"vfx_bomb_impact_l", &"vfx_debris"]:
		assert_bool(VfxBudget.TABLE.has(id)).is_true()
		assert_bool(VfxCatalog.has(id)).is_true()
	assert_int(VfxBudget.cap(&"vfx_muzzle_flash")).is_equal(32)
	assert_int(VfxBudget.cap(&"vfx_rail_beam")).is_equal(4)
	assert_int(VfxBudget.cap(&"vfx_bomb_impact_l")).is_equal(3)
	assert_int(VfxBudget.cap(&"vfx_debris")).is_equal(200)
	assert_int(VfxBudget.cap(&"vfx_unlisted")).is_equal(VfxBudget.DEFAULT_CAP)
	assert_int(VfxBudget.quads(&"vfx_hit_spark")).is_equal(6)
	assert_int(VfxBudget.quads(&"vfx_unlisted")).is_equal(1)


func test_per_id_cap_recycles_the_oldest_of_that_id() -> void:
	for i: int in 10:
		assert_bool(_pool.spawn(&"vfx_rail_beam", SURFACE + Vector3(float(i), 0.0, 0.0))).is_true()
		_pool.update(0.01)
	assert_int(_pool.live_of(&"vfx_rail_beam")).is_equal(VfxBudget.cap(&"vfx_rail_beam"))
	assert_int(_pool.active_count()).is_equal(4)
	assert_int(_pool.live_quads()).is_equal(4 * VfxBudget.quads(&"vfx_rail_beam"))


func test_caps_hold_for_every_id_under_spam() -> void:
	var ids: PackedStringArray = VfxCatalog.ids()
	for round_i: int in 40:
		for id: String in ids:
			var _s: bool = _pool.spawn(StringName(id), SURFACE)
	for id: String in ids:
		assert_int(_pool.live_of(StringName(id))).is_less_equal(VfxBudget.cap(StringName(id)))


## (shape, tint, intensity, life, size) of an effect id: the look the batch instance buffer carries (spawned at scale 1).
func _key(shape: int, tint: Color, intensity: float, life: float, size: float) -> String:
	return "%d|%s|%.3f|%.3f|%.2f" % [shape, tint.to_html(false), intensity, life, size]


## Quads of the live instances, recounted from the batches' instance buffers (independent of `live_quads()`).
func _recount(pool: VfxPool) -> int:
	if _by_look.is_empty():
		for id: String in VfxCatalog.ids():
			var sid: StringName = StringName(id)
			var k: String = _key(VfxCatalog.shape(sid), VfxCatalog.color(sid), VfxCatalog.intensity(sid), VfxCatalog.life_s(sid), VfxCatalog.size_m(sid))
			assert_bool(_by_look.has(k)).is_false()   # every catalog id is told apart by its buffer row
			_by_look[k] = sid
	var total: int = 0
	for shape: int in pool.get_child_count():
		var batch: VfxBatch = pool.get_child(shape) as VfxBatch
		for i: int in batch.count:
			var cu: Color = batch.custom_of(i)
			total += VfxBudget.quads(_by_look[_key(shape, batch.color_of(i), cu.a, cu.g, batch.transform_of(i).basis.y.length())])
	return total


func test_two_thousand_quad_stress_saturates_and_respects_the_tier_cap() -> void:
	var ids: PackedStringArray = VfxCatalog.ids()
	var cap_sum: int = 0
	for id: String in ids:
		cap_sum += VfxBudget.cap(StringName(id)) * VfxBudget.quads(StringName(id))
	assert_int(cap_sum).is_greater(2000)   # the per-id caps alone cannot hold the pool under 2,000
	for cap: int in [500, 1000, 2000]:
		var big: VfxPool = auto_free(VfxPool.new())
		add_child(big)
		big.setup(700)   # enough slots that `quad_cap`, not the slot count, is the binding limit
		big.quad_cap = cap
		var peak: int = 0
		for i: int in 3000:
			var _s: bool = big.spawn(StringName(ids[i % ids.size()]), SURFACE + Vector3(float(i % 50), 0.0, 0.0))
			if i % 500 == 499:
				big.update(0.001)   # a sliver of time: nothing expires, the load stays saturated
			assert_int(big.live_quads()).is_less_equal(cap)
			assert_int(_recount(big)).is_equal(big.live_quads())
			peak = maxi(peak, big.live_quads())
		assert_int(big.dropped).is_greater(0)   # the budget refused spawns: it is the binding limit
		assert_int(peak).is_greater(cap - VfxBudget.quads(&"vfx_bomb_impact_l"))   # saturated to within one heavy effect


func test_quads_are_released_when_effects_expire() -> void:
	var _a: bool = _pool.spawn(&"vfx_hit_spark", SURFACE)
	var _b: bool = _pool.spawn(&"vfx_flak_burst", SURFACE)
	assert_int(_pool.live_quads()).is_equal(VfxBudget.quads(&"vfx_hit_spark") + VfxBudget.quads(&"vfx_flak_burst"))
	_pool.update(10.0)
	assert_int(_pool.live_quads()).is_equal(0)
	assert_int(_pool.active_count()).is_equal(0)


func test_budget_drops_count_and_spawn_reports_false() -> void:
	_pool.quad_cap = 10
	assert_bool(_pool.spawn(&"vfx_hit_spark", SURFACE)).is_true()   # 6 quads
	assert_bool(_pool.spawn(&"vfx_flak_burst", SURFACE)).is_false()   # 8 more: over 10
	assert_int(_pool.dropped).is_equal(1)
	assert_int(_pool.live_quads()).is_equal(6)


func test_span_stretches_between_two_points() -> void:
	var a: Vector3 = SURFACE
	var b: Vector3 = SURFACE + Vector3(0.0, 0.0, 100.0)
	assert_bool(_pool.spawn_span(&"vfx_rail_beam", a, b, 2.0)).is_true()
	var batch: VfxBatch = _pool.get_child(VfxCatalog.shape(&"vfx_rail_beam")) as VfxBatch
	assert_int(batch.count).is_equal(1)
	var xf: Transform3D = batch.transform_of(0)
	assert_float(xf.origin.distance_to((a + b) * 0.5)).is_less(0.001)
	assert_float(xf.basis.z.length()).is_equal_approx(100.0, 0.01)
	assert_float(xf.basis.x.length()).is_equal_approx(2.0, 0.01)
	assert_float(batch.custom_of(0).b).is_equal(VfxPool.MODE_SPAN)   # the shader leaves a span's basis alone
	_pool.update(0.1)
	assert_float(batch.transform_of(0).basis.z.length()).is_equal_approx(100.0, 0.01)
	_pool.update(0.2)
	assert_int(batch.count).is_equal(0)
	assert_int(_pool.active_count()).is_equal(0)


func test_weapon_vfx_spawn_the_listed_effects() -> void:
	var w: WeaponVfx = WeaponVfx.new(_pool)
	assert_bool(w.muzzle(SURFACE, Vector3.RIGHT)).is_true()
	assert_bool(w.rocket_flame(SURFACE, Vector3.BACK)).is_true()
	assert_bool(w.flak_burst(SURFACE)).is_true()
	assert_bool(w.rail_beam(SURFACE, SURFACE + Vector3(0.0, 50.0, 0.0))).is_true()
	assert_int(int(_pool.counts.get(&"vfx_muzzle_flash", 0))).is_equal(2)   # muzzle + flak flash
	assert_int(int(_pool.counts.get(&"vfx_rocket_flame", 0))).is_equal(1)
	assert_int(int(_pool.counts.get(&"vfx_flak_burst", 0))).is_equal(1)
	assert_int(int(_pool.counts.get(&"vfx_rail_beam", 0))).is_equal(1)
	assert_bool(WeaponVfx.new(null).muzzle(SURFACE, Vector3.UP)).is_false()


func test_debris_flies_ballistically_and_expires() -> void:
	var d: DebrisPool = auto_free(DebrisPool.new())
	add_child(d)
	d.setup()
	assert_int(d.capacity()).is_equal(DebrisPool.CAPACITY)
	d.burst(SURFACE, Vector3.BACK, 10)
	d.update(0.0)
	assert_int(d.live_count()).is_equal(10)
	assert_int(d.instance_total()).is_equal(10)
	var p0: Vector3 = d.position_at(0, 0.0)
	assert_float(p0.distance_to(SURFACE)).is_less(0.001)
	var t: float = 0.5
	var p1: Vector3 = d.position_at(0, t)
	assert_float(p1.length()).is_greater_equal(SURFACE.length() - 0.01)
	d.update(DebrisPool.LIFE_S + 0.1)
	assert_int(d.live_count()).is_equal(0)
	assert_int(d.instance_total()).is_equal(0)


func test_debris_ring_never_exceeds_capacity() -> void:
	var d: DebrisPool = auto_free(DebrisPool.new())
	add_child(d)
	d.setup()
	for i: int in 30:
		d.burst(SURFACE, Vector3.BACK, 20)
	d.update(0.016)
	assert_int(d.live_count()).is_equal(DebrisPool.CAPACITY)
	assert_int(d.instance_total()).is_equal(DebrisPool.CAPACITY)
	for k: int in DebrisPool.KINDS:
		var mm: MultiMeshPool = d.get_child(k) as MultiMeshPool
		assert_int(mm.multimesh.visible_instance_count).is_less_equal(DebrisPool.CAPACITY)
	assert_int(d.get_child_count()).is_equal(DebrisPool.KINDS)


func test_router_death_throws_debris() -> void:
	var d: DebrisPool = auto_free(DebrisPool.new())
	add_child(d)
	d.setup()
	var router: VfxRouter = VfxRouter.new(_pool, null, d)
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.DEATH
	ev.pos = SURFACE
	var _n: int = router.handle(ev, StubSimView.new())
	d.update(0.0)
	assert_int(d.live_count()).is_equal(VfxRouter.DEBRIS_DEATH)


func test_router_throws_debris_and_leaves_scorch() -> void:
	var decals: DecalPool = auto_free(DecalPool.new())
	add_child(decals)
	decals.setup_decals()
	var d: DebrisPool = auto_free(DebrisPool.new())
	add_child(d)
	d.setup()
	var router: VfxRouter = VfxRouter.new(_pool, decals, d)
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.BOMB_IMPACT
	ev.pos = SURFACE
	var view: StubSimView = StubSimView.new()
	assert_int(router.handle(ev, view)).is_equal(1)
	assert_int(decals.live_count()).is_equal(1)
	d.update(0.0)
	assert_int(d.live_count()).is_equal(VfxRouter.DEBRIS_BOMB)
	ev.kind = SimEvent.Kind.STRUCTURE_LOST
	var _n: int = router.handle(ev, view)
	d.update(0.0)
	assert_int(d.live_count()).is_equal(VfxRouter.DEBRIS_BOMB + VfxRouter.DEBRIS_STRUCTURE)
	ev.kind = SimEvent.Kind.DOCKED
	var _m: int = router.handle(ev, view)
	d.update(0.0)
	assert_int(d.live_count()).is_equal(VfxRouter.DEBRIS_BOMB + VfxRouter.DEBRIS_STRUCTURE)


func test_scorch_quads_cap_at_256() -> void:
	var decals: DecalPool = auto_free(DecalPool.new())
	add_child(decals)
	decals.setup_decals()
	for i: int in 600:
		decals.add(SURFACE + Vector3(float(i), 0.0, 0.0), Vector3.BACK, VfxRouter.SCORCH_RADIUS_M)
	assert_int(decals.live_count()).is_equal(DecalPool.CAPACITY)
	assert_int(decals.multimesh.visible_instance_count).is_equal(DecalPool.CAPACITY)
