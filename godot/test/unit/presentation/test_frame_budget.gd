extends GdUnitTestSuite
## ART-19: three tiers produce the stated caps; mobile triangle sum <= 305 k in the 07 s5.3 scene.

const TIERS_PATH: String = "res://content/defs/quality_tiers.json"


func _row(id: String) -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TIERS_PATH))
	var rows: Array = d["quality_tiers"]
	for r: Variant in rows:
		var row: Dictionary = r
		if row["id"] == id:
			return row
	return {}


func test_mobile_triangle_sum_within_305k() -> void:
	var low: int = FrameBudget.triangle_sum(_row("low"))
	assert_int(low).is_less_equal(FrameBudget.MOBILE_TRI_LIMIT)
	assert_int(low).is_greater(250000)


func test_triangle_sum_grows_with_tier() -> void:
	var m: int = FrameBudget.triangle_sum(_row("medium"))
	var h: int = FrameBudget.triangle_sum(_row("high"))
	assert_int(m).is_greater(FrameBudget.triangle_sum(_row("low")))
	assert_int(h).is_greater_equal(m)


func test_puff_cap_low_100_others_ring_size() -> void:
	assert_int(FrameBudget.puff_cap(_row("low"))).is_equal(100)
	assert_int(FrameBudget.puff_cap(_row("medium"))).is_equal(300)
	assert_int(FrameBudget.puff_cap(_row("high"))).is_equal(300)


func test_row_without_puff_cap_is_an_error_not_a_default() -> void:
	var raw: Dictionary = _row("medium").duplicate()
	var _e: bool = raw.erase("puff_cap")
	assert_int(FrameBudget.puff_cap(raw)).is_equal(0)   # logs an error, no silent 300


func test_apply_sets_quads_puffs_and_lights_per_tier() -> void:
	var pool: VfxPool = auto_free(VfxPool.new())
	add_child(pool)
	pool.setup()
	var puffs: SmokePuffPool = auto_free(SmokePuffPool.new())
	add_child(puffs)
	puffs.setup_puffs(300)
	var lights: ExplosionLights = auto_free(ExplosionLights.new())
	add_child(lights)
	lights.setup()
	var want: Dictionary = {"low": [500, 100, 0], "medium": [1000, 300, 2], "high": [2000, 300, 4]}
	for id: String in ["high", "medium", "low"]:
		FrameBudget.apply(_row(id), pool, puffs, lights)
		var w: Array = want[id]
		assert_int(pool.quad_cap).is_equal(w[0])
		assert_int(puffs.live_cap()).is_equal(w[1])
		assert_int(lights.cap).is_equal(w[2])


func test_puff_ring_wraps_at_live_cap() -> void:
	var puffs: SmokePuffPool = auto_free(SmokePuffPool.new())
	add_child(puffs)
	puffs.setup_puffs(300)
	puffs.set_live_cap(100)
	for i: int in 250:
		puffs.emit(Vector3(0.0, 0.0, 10000.0), 1)
	puffs.update(0.0)
	assert_int(puffs.live_count()).is_equal(100)
	puffs.set_live_cap(9999)
	assert_int(puffs.live_cap()).is_equal(300)


func test_explosion_lights_cap_recycle_and_expire() -> void:
	var lights: ExplosionLights = auto_free(ExplosionLights.new())
	add_child(lights)
	lights.setup()
	lights.set_cap(0)
	assert_bool(lights.flash(Vector3.ZERO)).is_false()
	lights.set_cap(2)
	for i: int in 5:
		assert_bool(lights.flash(Vector3(float(i), 0.0, 0.0))).is_true()
	assert_int(lights.active_count()).is_equal(2)
	lights.update(ExplosionLights.LIFE_S + 0.01)
	assert_int(lights.active_count()).is_equal(0)
	lights.flash(Vector3.ZERO)
	lights.set_cap(0)
	assert_int(lights.active_count()).is_equal(0)
