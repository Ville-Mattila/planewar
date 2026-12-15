extends GdUnitTestSuite
## TA-31: QualityManager: selection, benchmark verdict, settings hook, downshift under a synthetic load, live match rows.

var _tiers: Array[QualityTierDef]
var _vp: SubViewport
var _fps: int


func before_test() -> void:
	_tiers = Ai16Kit.content().quality_tiers
	_vp = auto_free(SubViewport.new()) as SubViewport
	add_child(_vp)
	_fps = Engine.max_fps


func after_test() -> void:
	Engine.max_fps = _fps


func _pc() -> QualityProbe:
	var p: QualityProbe = QualityProbe.new()
	p.processor_count = 12
	return p


func _mgr(probe: QualityProbe = null) -> QualityManager:
	var m: QualityManager = auto_free(QualityManager.new()) as QualityManager
	add_child(m)
	assert_int(m.setup(_tiers, probe if probe != null else _pc(), _vp)).is_equal(OK)
	return m


func test_tiers_are_ordered_low_medium_high() -> void:
	var m: QualityManager = _mgr()
	assert_array(m.tier_ids()).is_equal([&"low", &"medium", &"high"])
	assert_int(m.setup([] as Array[QualityTierDef], null, null)).is_equal(ERR_INVALID_DATA)


func test_first_run_uses_the_platform_default_then_the_benchmark() -> void:
	var m: QualityManager = _mgr()
	assert_that(m.current.id).is_equal(&"high")
	assert_bool(m.needs_benchmark()).is_true()
	var seen: Array[StringName] = []
	var _c: int = m.tier_changed.connect(func(t: QualityTierDef, why: StringName) -> void: seen.append(t.id); seen.append(why))
	m.on_benchmark(15.0)
	assert_that(m.current.id).is_equal(&"medium")
	assert_array(seen).is_equal([&"medium", &"benchmark"])
	assert_bool(m.needs_benchmark()).is_false()
	assert_float(_vp.scaling_3d_scale).is_equal_approx(0.85, 0.001)


func test_deck_default_is_medium() -> void:
	var p: QualityProbe = _pc()
	p.is_deck = true
	assert_that(_mgr(p).current.id).is_equal(&"medium")


func test_benchmark_node_end_to_end() -> void:
	var m: QualityManager = _mgr()
	var b: QualityBenchmark = m.start_benchmark(self)
	b.work_override = func() -> float: return 30.0
	var n: int = 0
	while b.is_running() and n < 1000:
		b.step(1.0 / 60.0)
		n += 1
	assert_that(m.current.id).is_equal(&"low")
	assert_that(m.auto_tier).is_equal(&"low")


func test_settings_hook_round_trip_and_override() -> void:
	var m: QualityManager = _mgr()
	m.on_benchmark(15.0)
	var prefs: Dictionary = m.to_prefs()
	assert_that(prefs[QualityManager.KEY_AUTO]).is_equal("medium")
	var m2: QualityManager = _mgr()
	m2.apply_prefs(prefs)
	assert_that(m2.current.id).is_equal(&"medium")
	assert_bool(m2.needs_benchmark()).is_false()
	m2.set_preference(&"low")
	assert_that(m2.current.id).is_equal(&"low")
	assert_that(m2.to_prefs()[QualityManager.KEY_PREF]).is_equal("low")
	m2.set_preference(&"nonsense")
	assert_that(m2.preference).is_equal(&"low")
	m2.set_preference(&"auto")
	assert_that(m2.current.id).is_equal(&"medium")
	m2.apply_prefs({"quality_tier": "bogus"})
	assert_that(m2.preference).is_equal(&"auto")


func test_downshift_under_synthetic_load_steps_down_once_and_never_up() -> void:
	var m: QualityManager = _mgr()
	m.monitoring = true
	var downs: Array[StringName] = []
	var _c: int = m.tier_changed.connect(func(t: QualityTierDef, why: StringName) -> void:
		if why == QualityManager.REASON_DOWNSHIFT:
			downs.append(t.id))
	var t: float = 0.0
	while t < 22.0 + 12.0 and downs.is_empty():
		var _s: bool = m.step(1.0 / 25.0)   # HIGH targets 60 fps: 25 fps average is 2.4x over
		t += 1.0 / 25.0
	assert_array(downs).is_equal([&"medium"])
	assert_that(m.current.id).is_equal(&"medium")
	assert_bool(m.needs_benchmark()).is_true()   # a downshift is session-only: nothing is stored
	assert_that(m.to_prefs()[QualityManager.KEY_AUTO]).is_equal("")
	assert_int(m.downshifts).is_equal(1)
	for i: int in 3000:
		var _s2: bool = m.step(1.0 / 144.0)   # recovery does not raise the tier
	assert_that(m.current.id).is_equal(&"medium")
	m.on_benchmark(2.0)   # a fresh verdict of HIGH in the same session does not raise it
	assert_that(m.current.id).is_equal(&"medium")
	m.set_preference(&"high")   # only an explicit user choice does
	assert_that(m.current.id).is_equal(&"high")
	var next_session: QualityManager = _mgr()
	next_session.apply_prefs(m.to_prefs())
	assert_that(next_session.current.id).is_equal(&"high")


func test_a_phone_holding_30_fps_is_not_downshifted() -> void:
	var p: QualityProbe = _pc()
	p.is_mobile = true
	var m: QualityManager = _mgr(p)
	m.set_preference(&"high")
	m.monitoring = true
	assert_int(m.monitor.target_fps).is_equal(30)
	for i: int in 3000:   # 100 s at 30 fps
		var _s: bool = m.step(1.0 / 30.0)
	assert_that(m.current.id).is_equal(&"high")
	assert_int(Engine.max_fps).is_equal(30)
	var slow: bool = false
	for i: int in 2000:   # 20 fps does downshift it
		slow = m.step(1.0 / 20.0) or slow
	assert_bool(slow).is_true()


func test_downshift_is_inert_at_low_and_when_not_monitoring() -> void:
	var m: QualityManager = _mgr()
	m.set_preference(&"low")
	m.monitoring = true
	for i: int in 3000:
		var _s: bool = m.step(1.0 / 5.0)
	assert_that(m.current.id).is_equal(&"low")
	assert_int(m.downshifts).is_equal(0)
	m.set_preference(&"high")
	m.monitoring = false
	for i: int in 3000:
		var _s: bool = m.step(1.0 / 5.0)
	assert_that(m.current.id).is_equal(&"high")


func test_live_rows_apply_in_place_and_only_lower_while_bound() -> void:
	var m: QualityManager = _mgr()
	var tg: QualityTargets = QualityTargets.new()
	tg.planet_cfg = PlanetTierConfig.from_def(m.current)
	tg.view_cfg = EntityViewConfig.from_def(m.current)
	tg.projectiles = auto_free(ProjectilePools.new()) as ProjectilePools
	add_child(tg.projectiles)
	tg.projectiles.setup(ceili(float(tg.view_cfg.projectile_pool) / 6.0))
	tg.trails = auto_free(TrailPool.new()) as TrailPool
	add_child(tg.trails)
	tg.trails.setup_trails(tg.view_cfg.trail_segments)
	tg.vfx_pool = auto_free(VfxPool.new()) as VfxPool
	add_child(tg.vfx_pool)
	tg.vfx_pool.setup(16)
	m.bind_live(tg)
	assert_float(tg.planet_cfg.split_k).is_equal(2.5)
	assert_int(tg.view_cfg.view_cap).is_equal(800)
	assert_int(tg.vfx_pool.quad_cap).is_equal(2000)
	assert_bool(m.downshift()).is_true()   # medium
	assert_float(tg.planet_cfg.split_k).is_equal(2.2)
	assert_int(tg.planet_cfg.builds_per_frame).is_equal(4)
	assert_int(tg.planet_cfg.visible_chunks_cap).is_equal(120)
	assert_float(tg.planet_cfg.detail_range_m).is_equal(500.0)
	assert_int(tg.view_cfg.view_cap).is_equal(400)
	assert_float(tg.view_cfg.icon_band_start_m).is_equal(2500.0)
	assert_int(tg.trails.capacity).is_equal(512)
	assert_int(tg.vfx_pool.quad_cap).is_equal(1000)
	assert_bool(m.downshift()).is_true()   # low
	assert_int(tg.view_cfg.view_cap).is_equal(200)
	assert_int(tg.planet_cfg.max_depth).is_equal(5)
	assert_float(tg.view_cfg.icon_band_start_m).is_equal(1800.0)
	assert_int(tg.trails.capacity).is_equal(0)
	assert_bool(tg.trails.enabled()).is_false()
	assert_int(tg.projectiles.faces[0].capacity).is_equal(ceili(1024.0 / 6.0))
	assert_int(m.budget.local_lights).is_equal(4)
	assert_int(m.budget.explosion_lights).is_equal(0)
	assert_bool(m.downshift()).is_false()   # LOW is the floor
	m.set_preference(&"high")               # the match was allocated at HIGH, so HIGH is allowed again
	assert_that(m.current.id).is_equal(&"high")
	m.unbind_live()
	assert_bool(m.monitoring).is_false()
