extends GdUnitTestSuite
## UX-54: the match controller instantiates the Chase HUD under a HudRoot and feeds it the possessed entity: a possess /
## release cycle through the host, a load re-points the view, layout follows the root, the profile follows profile_changed.

var _mc: MatchController
var _c: ContentSet
var _root: HudRoot
var _host: ChaseHudHost


func before_test() -> void:
	if not ContentDB.is_loaded():
		var _l: Result = ContentDB.load_all()
	_c = Ai16Kit.content()
	_mc = auto_free(MatchController.new()) as MatchController
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 5
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	add_child(_mc)
	_root = auto_free(load("res://scenes/ui/hud_root.tscn").instantiate()) as HudRoot
	add_child(_root)
	_root.layout(Vector2i(1280, 720), 1.0, Rect2i())
	_host = _mc.attach_hud(_root)
	_mc.tick_once()


func _spawn(def: StringName, up: float) -> int:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var fwd: Vector3 = Vector3(0.0, 0.0, 1.0)
	var cmd: Command = CommandPayload.debug_spawn(0, int(_c.entity_index[def]), 0, 0, dir * (Sphere.PLANET_RADIUS + up), Vector3.ZERO, fwd)
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().def_id(e.a) == int(_c.entity_index[def]):
			return e.a
	return 0


func _possess(id: int) -> void:
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_host.refresh()


func test_hud_is_instantiated_under_the_root_and_wired() -> void:
	assert_object(_host.hud.get_parent()).is_same(_root)
	assert_object(_host.view).is_same(_mc.view())
	assert_int(_host.local_player).is_equal(0)
	assert_float(_host.shield_until_s).is_equal(_c.match_rules.core_shield_until_s)
	assert_object(_host.router).is_same(_mc.router)
	assert_object(_host.bindings).is_same(_mc.bindings)


func test_nothing_possessed_hides_both_widgets() -> void:
	assert_bool(_host.hud.status.visible).is_false()
	assert_bool(_host.hud.barrel.visible).is_false()


func test_possess_release_cycle_crawler_then_dart() -> void:
	var crawler: int = _spawn(&"siege_crawler", 0.0)
	var dart: int = _spawn(&"dart", 400.0)
	assert_int(crawler).is_not_equal(0)
	assert_int(dart).is_not_equal(0)
	_possess(crawler)
	assert_int(_host.possessed_id).is_equal(crawler)
	assert_bool(_host.hud.status.visible).is_true()
	assert_bool(_host.hud.barrel.visible).is_true()
	var _r: CommandResult = _mc.release()
	_mc.tick_once()
	_host.refresh()
	assert_int(_host.possessed_id).is_equal(0)
	assert_bool(_host.hud.status.visible).is_false()
	assert_bool(_host.hud.barrel.visible).is_false()
	_possess(dart)
	assert_bool(_host.hud.status.visible).is_true()
	assert_bool(_host.hud.barrel.visible).is_false()


func test_load_points_the_host_at_the_new_world() -> void:
	var bytes: PackedByteArray = _mc.save_bytes()
	var res: Result = _mc.load_bytes(bytes, _c)
	assert_bool(res.ok).is_true()
	assert_object(_host.view).is_same(_mc.view())


func test_layout_follows_resize_and_profile_follows_the_root() -> void:
	_root.layout(Vector2i(1600, 900), 1.0, Rect2i())
	assert_vector(_host.hud.size).is_equal_approx(_root.size, Vector2(0.5, 0.5))
	_root.layout(Vector2i(1280, 720), 2.5, Rect2i())
	assert_int(_host.hud.profile).is_equal(UiScale.Profile.COMPACT)
	assert_int(_host.hud.status.profile).is_equal(UiScale.Profile.COMPACT)


func test_a_second_attach_returns_the_same_host_and_adds_nothing() -> void:
	var kids: int = _root.get_child_count()
	var conns: int = _mc.possession_changed.get_connections().size()
	assert_object(_mc.attach_hud(_root)).is_same(_host)
	assert_int(_root.get_child_count()).is_equal(kids)
	assert_int(_mc.possession_changed.get_connections().size()).is_equal(conns)
