extends GdUnitTestSuite
## TA-31: MatchView builds the QualityManager's tier, publishes its live objects, and a downshift reaches them.


var _scale: float = 1.0
var _fps: int = 0


func before_test() -> void:
	_scale = Engine.time_scale
	_fps = Engine.max_fps


func after_test() -> void:
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false


func test_match_view_follows_the_manager_and_a_downshift_lowers_the_live_rows() -> void:
	var c: ContentSet = Ai16Kit.content()
	var vp: SubViewport = auto_free(SubViewport.new()) as SubViewport
	add_child(vp)
	var q: QualityManager = auto_free(QualityManager.new()) as QualityManager
	add_child(q)
	var probe: QualityProbe = QualityProbe.new()
	assert_int(q.setup(c.quality_tiers, probe, vp)).is_equal(OK)
	q.set_preference(&"high")
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	add_child(mc)
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"tiny_test"
	s.seed_value = 7
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(1, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	assert_bool(mc.start(s, c, true).ok).is_true()
	var cam: Camera3D = auto_free(Camera3D.new()) as Camera3D
	add_child(cam)
	var mount: Node3D = auto_free(Node3D.new()) as Node3D
	add_child(mount)
	var mv: MatchView = MatchView.new()
	mv.quality = q
	mount.add_child(mv)
	assert_int(mv.bind(mc, c, cam)).is_equal(OK)
	assert_that(mv.tier.id).is_equal(&"high")
	assert_int(mv.view_config.view_cap).is_equal(800)
	assert_float(mv.planet_config.split_k).is_equal(2.5)
	assert_bool(q.monitoring).is_true()
	assert_bool(q.downshift()).is_true()
	assert_int(mv.view_config.view_cap).is_equal(400)
	assert_float(mv.planet_config.split_k).is_equal_approx(2.2, 0.0001)
	assert_float(mv.renderer.scheduler.budget_ms_per_frame).is_equal_approx(3.0, 0.0001)
	assert_int(mv.trails.capacity).is_equal(512)
	mv.queue_free()
	await get_tree().process_frame
	assert_bool(q.monitoring).is_false()
