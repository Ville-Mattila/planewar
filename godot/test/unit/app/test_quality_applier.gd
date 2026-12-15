extends GdUnitTestSuite
## TA-31: every engine-level 03 s13 row is applied from the tier def (scale, MSAA, shadows, LOD threshold, max fps).

var _tiers: Array[QualityTierDef]
var _vp: SubViewport
var _sun: DirectionalLight3D
var _fps: int


func before_test() -> void:
	_tiers = Ai16Kit.content().quality_tiers
	_vp = auto_free(SubViewport.new()) as SubViewport
	_vp.size = Vector2i(1920, 1080)
	add_child(_vp)
	_sun = auto_free(DirectionalLight3D.new()) as DirectionalLight3D
	add_child(_sun)
	_fps = Engine.max_fps


func after_test() -> void:
	Engine.max_fps = _fps


func _t(id: StringName) -> QualityTierDef:
	for t: QualityTierDef in _tiers:
		if t.id == id:
			return t
	return null


func test_low() -> void:
	var s: float = QualityApplier.apply_engine(_t(&"low"), QualityProbe.new(), _vp, _sun)
	assert_float(s).is_equal_approx(0.75, 0.001)
	assert_float(_vp.scaling_3d_scale).is_equal_approx(0.75, 0.001)
	assert_int(_vp.msaa_3d).is_equal(Viewport.MSAA_DISABLED)
	assert_bool(_sun.shadow_enabled).is_false()
	assert_float(_vp.mesh_lod_threshold).is_equal(3.0)
	assert_int(Engine.max_fps).is_equal(30)


func test_medium_and_the_deck_variants() -> void:
	var _s: float = QualityApplier.apply_engine(_t(&"medium"), QualityProbe.new(), _vp, _sun)
	assert_float(_vp.scaling_3d_scale).is_equal_approx(0.85, 0.001)
	assert_int(_vp.msaa_3d).is_equal(Viewport.MSAA_2X)
	assert_float(_vp.mesh_lod_threshold).is_equal(3.0)
	assert_int(Engine.max_fps).is_equal(60)
	var deck: QualityProbe = QualityProbe.new()
	deck.is_deck = true
	_vp.size = Vector2i(1280, 800)
	var _s2: float = QualityApplier.apply_engine(_t(&"medium"), deck, _vp, _sun)
	assert_float(_vp.scaling_3d_scale).is_equal_approx(1.0, 0.001)
	assert_float(_vp.mesh_lod_threshold).is_equal(1.0)


func test_high_turns_on_sun_shadows() -> void:
	var _s: float = QualityApplier.apply_engine(_t(&"high"), QualityProbe.new(), _vp, _sun)
	assert_float(_vp.scaling_3d_scale).is_equal_approx(1.0, 0.001)
	assert_int(_vp.msaa_3d).is_equal(Viewport.MSAA_4X)
	assert_bool(_sun.shadow_enabled).is_true()
	assert_int(_sun.directional_shadow_mode).is_equal(DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS)
	assert_float(_sun.directional_shadow_max_distance).is_equal(800.0)
	assert_float(_vp.mesh_lod_threshold).is_equal(1.0)
	assert_int(Engine.max_fps).is_equal(0)


func test_going_down_turns_shadows_off_again_and_nulls_are_tolerated() -> void:
	var _a: float = QualityApplier.apply_engine(_t(&"high"), QualityProbe.new(), _vp, _sun)
	var _b: float = QualityApplier.apply_engine(_t(&"medium"), QualityProbe.new(), _vp, _sun)
	assert_bool(_sun.shadow_enabled).is_false()
	var _c: float = QualityApplier.apply_engine(_t(&"low"), QualityProbe.new(), null, null)
	assert_int(QualityApplier.msaa_of(3)).is_equal(Viewport.MSAA_2X)
