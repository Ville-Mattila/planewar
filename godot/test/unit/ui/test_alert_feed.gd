extends GdUnitTestSuite
## AlertDefs, AlertFeed, AlertJump (UX-23; docs/06 s7.4, R0 C3-21).

const FAR: Vector3 = Vector3(0.0, 6000.0, 0.0)
const OTHER: Vector3 = Vector3(6000.0, 0.0, 0.0)


func _push(f: AlertFeed, kind: AlertKind.Kind, p: Vector3, t: float) -> AlertItem:
	return f.push(kind, 7, p, t)


func test_every_alert_kind_mapped() -> void:
	assert_int(AlertDefs.count()).is_equal(AlertKind.Kind.size())
	assert_int(AlertDefs.unmapped().size()).is_equal(0)
	for k: int in AlertKind.Kind.size():
		assert_str(String(AlertDefs.text_id(k))).is_equal("alert.%s" % (AlertKind.Kind.keys()[k] as String).to_lower())
		assert_bool(TranslationServer.translate(AlertDefs.text_id(k)) != String(AlertDefs.text_id(k))).is_true()


func test_priorities_and_lanes_from_table() -> void:
	assert_int(AlertDefs.priority(AlertKind.Kind.CORE_UNDER_ATTACK)).is_equal(0)
	assert_str(String(AlertDefs.lane(AlertKind.Kind.CORE_SHIELD_DOWN))).is_equal("banner")
	assert_str(String(AlertDefs.lane(AlertKind.Kind.ADJUTANT))).is_equal("Adjutant")
	assert_int(AlertDefs.priority(AlertKind.Kind.BUILD_DONE)).is_equal(3)


func test_coalesce_same_kind_same_cell_within_15s() -> void:
	var f: AlertFeed = AlertFeed.new()
	var a: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 0.0)
	assert_bool(f.last_was_new).is_true()
	var b: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 15.0)
	assert_bool(f.last_was_new).is_false()
	assert_object(b).is_same(a)
	assert_int(a.count).is_equal(2)
	assert_str(a.suffix()).is_equal("x2")
	var c: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 30.1)   # 15.1 s after the last repeat
	assert_object(c).is_not_same(a)
	assert_int(f.items.size()).is_equal(2)


func test_no_coalesce_across_cells_or_kinds() -> void:
	var f: AlertFeed = AlertFeed.new()
	var _a: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 0.0)
	var _b: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, OTHER, 1.0)
	var _c: AlertItem = _push(f, AlertKind.Kind.STRUCTURE_LOST, FAR, 2.0)
	assert_int(f.items.size()).is_equal(3)


func test_rows_per_profile_and_newest_first() -> void:
	assert_int(AlertFeed.max_rows(UiScale.Profile.COMPACT)).is_equal(3)
	assert_int(AlertFeed.max_rows(UiScale.Profile.REGULAR)).is_equal(6)
	var f: AlertFeed = AlertFeed.new()
	for i: int in 8:
		var _x: AlertItem = f.push(AlertKind.Kind.BUILD_DONE, i, Vector3(6000.0 * cos(float(i) * 0.3), 6000.0 * sin(float(i) * 0.3), 0.0), float(i))
	var rows: Array[AlertItem] = f.rows(8.0, AlertFeed.max_rows(UiScale.Profile.COMPACT))
	assert_int(rows.size()).is_equal(3)
	assert_int(rows[0].subject).is_equal(7)
	assert_int(rows[2].subject).is_equal(5)
	assert_int(f.rows(8.0, 6).size()).is_equal(6)


func test_expiry_after_60s() -> void:
	var f: AlertFeed = AlertFeed.new()
	var _a: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 0.0)
	assert_int(f.rows(60.0, 6).size()).is_equal(1)
	assert_int(f.rows(60.1, 6).size()).is_equal(0)
	f.expire(61.0)
	assert_int(f.items.size()).is_equal(0)


func test_p0_banner_three_seconds() -> void:
	var f: AlertFeed = AlertFeed.new()
	var _a: AlertItem = _push(f, AlertKind.Kind.CORE_UNDER_ATTACK, FAR, 10.0)
	var _b: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, OTHER, 10.0)
	assert_object(f.banner(12.9)).is_not_null()
	assert_int(f.banner(12.9).kind).is_equal(AlertKind.Kind.CORE_UNDER_ATTACK)
	assert_object(f.banner(13.1)).is_null()


func test_filter_hides_lanes_but_never_the_banner() -> void:
	var f: AlertFeed = AlertFeed.new()
	var _a: AlertItem = _push(f, AlertKind.Kind.UNIT_LOST, FAR, 0.0)
	var _b: AlertItem = _push(f, AlertKind.Kind.CORE_EXPOSURE, OTHER, 0.0)
	var _c: AlertItem = f.push_chatter(&"alert.adjutant", {}, 0.0)
	assert_bool(f.toggle_lane(&"alerts")).is_true()
	assert_bool(f.toggle_lane(&"banner")).is_false()
	assert_int(f.rows(1.0, 6).size()).is_equal(2)
	assert_bool(f.toggle_lane(&"alerts")).is_true()
	assert_int(f.rows(1.0, 6).size()).is_equal(3)
	assert_bool(f.toggle_lane(&"chatter")).is_true()
	assert_int(f.rows(1.0, 6).size()).is_equal(2)


func test_on_event_reads_alert_payload() -> void:
	var f: AlertFeed = AlertFeed.new()
	var e: SimEvent = SimEvent.new()
	e.kind = SimEvent.Kind.ALERT
	e.a = AlertKind.Kind.LOW_POWER
	e.b = 42
	e.pos = FAR
	var it: AlertItem = f.on_event(e, 3.0)
	assert_int(it.subject).is_equal(42)
	assert_int(it.priority).is_equal(1)
	e.kind = SimEvent.Kind.DEATH
	assert_object(f.on_event(e, 3.0)).is_null()


func test_jump_per_context() -> void:
	var f: AlertFeed = AlertFeed.new()
	var core_alert: AlertItem = _push(f, AlertKind.Kind.CORE_UNDER_ATTACK, FAR, 0.0)
	var core: Vector3 = Vector3(100.0, 5990.0, 0.0)
	var p: AlertJump = AlertJump.plan(core_alert, AlertJump.Context.TACTICAL, core, 5)
	assert_int(p.action).is_equal(AlertJump.Action.JUMP_SELECT)
	assert_vector(p.pos).is_equal(core)
	assert_int(p.select_id).is_equal(5)
	var sub: AlertItem = _push(f, AlertKind.Kind.STRUCTURE_LOST, OTHER, 0.0)
	var c: AlertJump = AlertJump.plan(sub, AlertJump.Context.CHASE, core, 5)
	assert_int(c.action).is_equal(AlertJump.Action.PIP)
	assert_float(c.pip_s).is_equal(10.0)
	assert_int(c.select_id).is_equal(7)
	assert_int(AlertJump.plan(sub, AlertJump.Context.PEEK, core, 5).action).is_equal(AlertJump.Action.RELEASE_THEN_JUMP)


func test_feed_scene_instantiates_and_refreshes() -> void:
	var s: PackedScene = load("res://scenes/ui/alert_feed.tscn")
	var v: AlertFeedView = auto_free(s.instantiate())
	add_child(v)
	var _a: AlertItem = v.feed.push(AlertKind.Kind.UNIT_LOST, 1, FAR, 0.0)
	var _b: AlertItem = v.feed.push(AlertKind.Kind.UNIT_LOST, 1, FAR, 1.0)
	v.set_profile(UiScale.Profile.COMPACT)
	v.refresh(2.0)
	assert_str(AlertFeedView.line(v.feed.items[0])).contains("x2")
	var visible_rows: int = 0
	for c: Node in v.get_children():
		if c is Button and (c as Button).visible and (c as Button).text.contains("x2"):
			visible_rows += 1
	assert_int(visible_rows).is_equal(1)
