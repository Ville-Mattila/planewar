extends GdUnitTestSuite
## UX-68: ground units show no FUEL / bombs / rockets rows or cooldown rings (only a ship that has fuel shows FUEL); at
## REGULAR the Landing guide bars sit left of the pitch ladder and the ship silhouette keep-out at 16:9 and 16:10.

const CANVASES: Array[Vector2] = [Vector2(1280.0, 720.0), Vector2(1280.0, 800.0), Vector2(1152.0, 720.0), Vector2(800.0, 500.0)]

var _w: SimWorld
var _dart: int = 0
var _crawler: int = 0
var _hud: ChaseHud
var _host: ChaseHudHost


func before_test() -> void:
	if not ContentDB.is_loaded():
		var _l: Result = ContentDB.load_all()
	_w = WorldTestKit.world()
	_dart = WorldTestKit.spawn(_w, &"dart", 0, 0, WorldTestKit.at(500.0), Vector3(0, 40, 0))
	_crawler = WorldTestKit.spawn(_w, &"siege_crawler", 0, 0, WorldTestKit.at(7.0, -2500.0))
	_hud = auto_free(load("res://scenes/ui/chase_hud.tscn").instantiate()) as ChaseHud
	add_child(_hud)
	_host = auto_free(ChaseHudHost.new()) as ChaseHudHost
	_host.hud = _hud
	_host.view = _w.view()
	_host.local_player = 0


func _possess(id: int) -> void:
	assert_int(_w.apply_command(Command.possess(0, id)).code).is_equal(CommandResult.Code.ACCEPTED)
	_w.step()
	_host.possessed_id = id
	_host.refresh()


func _labels() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for r: PackedStringArray in _hud.status.rows():
		out.append(r[0])
	return out


func test_crawler_hud_has_no_fuel_row_and_no_flight_rings() -> void:
	_possess(_crawler)
	assert_array(_hud.status.row_ids()).is_equal([&"ammo"])
	assert_bool(_labels().has(tr(&"hud.cons.fuel"))).is_false()
	assert_bool(_hud.status.rings_shown()).is_false()


func test_dart_hud_keeps_all_four_rows_and_the_rings() -> void:
	_possess(_dart)
	assert_array(_hud.status.row_ids()).is_equal([&"fuel", &"ammo", &"bombs", &"rockets"])
	assert_bool(_hud.status.rings_shown()).is_true()


func test_crawler_strip_is_narrower_and_inside_the_budget() -> void:
	_hud.set_profile(UiScale.Profile.COMPACT)
	_possess(_dart)
	var full: Rect2 = _hud.status.content_rect()
	_possess_crawler_after_release()
	var gnd: Rect2 = _hud.status.content_rect()
	assert_float(gnd.size.x).is_less(full.size.x)
	assert_float(gnd.size.y).is_less_equal(HudMath.param("strip_max_h_du"))


func _possess_crawler_after_release() -> void:
	var _r: CommandResult = _w.apply_command(Command.release(0))
	_w.step()
	_possess(_crawler)


func test_regular_stack_is_shorter_for_a_crawler() -> void:
	_possess(_dart)
	var full: float = _hud.status.content_rect().size.y
	_possess_crawler_after_release()
	assert_float(_hud.status.content_rect().size.y).is_less(full)


func test_regular_guide_content_clears_ladder_and_keepout_at_16_9_and_16_10() -> void:
	_possess(_dart)
	_hud.set_profile(UiScale.Profile.REGULAR)
	for canvas: Vector2 in CANVASES:
		_hud.layout(canvas)
		var c: Rect2 = _hud.guide.content_rect()
		var drawn: Rect2 = Rect2(_hud.guide.position + c.position, c.size)   # labels, bars, cue and pad ring
		assert_bool(drawn.intersects(ChaseLayout.ladder_rect(canvas))).is_false()
		assert_bool(drawn.intersects(ChaseLayout.keepout_rect(canvas))).is_false()
		assert_bool(Rect2(Vector2.ZERO, canvas).encloses(drawn)).is_true()


func test_regular_guide_bar_rects_clear_the_ladder() -> void:
	var fs: float = float(HudText.font_size(UiScale.Profile.REGULAR))
	for canvas: Vector2 in CANVASES:
		var g: Rect2 = ChaseLayout.guide_rect(canvas, UiScale.Profile.REGULAR)
		for row: int in 3:
			var bar: Rect2 = Rect2(g.position + Vector2(0.0, float(row) * fs * 2.4 + fs + HudMath.param("guide_bar_dy_du")),
					Vector2(HudMath.param("gauge_width_du"), HudMath.param("gauge_height_du")))
			assert_bool(bar.intersects(ChaseLayout.ladder_rect(canvas))).is_false()
			assert_bool(bar.intersects(ChaseLayout.keepout_rect(canvas))).is_false()


func test_compact_guide_keeps_the_centre_anchor() -> void:
	var canvas: Vector2 = Vector2(720.0, 340.0)
	var g: Rect2 = ChaseLayout.guide_rect(canvas)
	assert_float(g.get_center().x).is_equal_approx(360.0, 0.01)
	assert_float(g.position.y).is_equal_approx(210.0, 1.0)
	assert_bool(_hud.profile == UiScale.Profile.REGULAR).is_true()
