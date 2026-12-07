extends GdUnitTestSuite
## ART-16: VFX set A (07 s6): per-id live caps, the particle-quad budget under a 2,000-quad stress, the debris
## MultiMesh, weapon effects, router debris and the scorch quad.

const SURFACE: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)

var _pool: VfxPool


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


func test_two_thousand_quad_stress_respects_the_tier_cap() -> void:
	for cap: int in [500, 1000, 2000]:
		_pool.clear()
		_pool.quad_cap = cap
		_pool.dropped = 0
		var ids: PackedStringArray = VfxCatalog.ids()
		for i: int in 6000:
			var id: StringName = StringName(ids[i % ids.size()])
			var _s: bool = _pool.spawn(id, SURFACE + Vector3(float(i % 50), 0.0, 0.0), 1.0)
			if i % 7 == 0:
				_pool.update(0.016)
			assert_int(_pool.live_quads()).is_less_equal(cap)
	# 2,000 quads asked at once on a pool big enough for them: the budget refuses the overflow.
	_pool.clear()
	_pool.quad_cap = 2000
	_pool.dropped = 0
	var big: VfxPool = auto_free(VfxPool.new())
	add_child(big)
	big.setup(2100)
	big.quad_cap = 2000
	var ok: int = 0
	for i: int in 2100:
		if big.spawn(&"vfx_unlisted_quad_probe", SURFACE):
			ok += 1
	assert_int(ok).is_equal(0)   # unknown ids spawn nothing
	for i: int in 2100:
		var _s2: bool = big.spawn(&"vfx_hit_spark", SURFACE)
		var _s3: bool = big.spawn(&"vfx_dust_plume", SURFACE)
		var _s4: bool = big.spawn(&"vfx_exhaust_burst", SURFACE)
		var _s5: bool = big.spawn(&"vfx_explosion_ship", SURFACE)
		var _s6: bool = big.spawn(&"vfx_bomb_impact_s", SURFACE)
	assert_int(big.live_quads()).is_less_equal(2000)
	assert_int(big.live_quads()).is_greater(0)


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
	var node: MeshInstance3D = _pool.get_child(0) as MeshInstance3D
	assert_float(node.global_transform.origin.distance_to((a + b) * 0.5)).is_less(0.001)
	assert_float(node.transform.basis.z.length()).is_equal_approx(100.0, 0.01)
	assert_float(node.transform.basis.x.length()).is_equal_approx(2.0, 0.01)
	_pool.update(0.1)
	assert_float(node.transform.basis.z.length()).is_equal_approx(100.0, 0.01)
	_pool.update(0.2)
	assert_bool(node.visible).is_false()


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
