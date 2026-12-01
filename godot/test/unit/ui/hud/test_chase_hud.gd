extends GdUnitTestSuite
## UX-51: the Chase HUD scene hosts the status cluster and barrel readout at their anchors and feeds them from a
## LocalSimView for the possessed entity (06 s4.3). Possess a Siege Crawler and a Dart: the barrel readout shows only
## for the Crawler; nothing possessed hides both.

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
	var r: CommandResult = _w.apply_command(Command.possess(0, id))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)
	_w.step()
	_host.possessed_id = id
	_host.refresh()


func test_hidden_when_nothing_possessed() -> void:
	_host.refresh()
	assert_bool(_hud.status.visible).is_false()
	assert_bool(_hud.barrel.visible).is_false()


func test_barrel_readout_only_for_the_crawler() -> void:
	_possess(_crawler)
	assert_bool(_hud.status.visible).is_true()
	assert_bool(_hud.barrel.visible).is_true()
	assert_int(_hud.barrel.lines().size()).is_equal(3)
	var _r: CommandResult = _w.apply_command(Command.release(0))
	_w.step()
	_possess(_dart)
	assert_bool(_hud.status.visible).is_true()
	assert_bool(_hud.barrel.visible).is_false()
	assert_int(_hud.barrel.lines().size()).is_equal(0)


func test_hides_again_after_release() -> void:
	_possess(_crawler)
	var _r: CommandResult = _w.apply_command(Command.release(0))
	_w.step()
	_host.refresh()
	assert_bool(_hud.status.visible).is_false()
	assert_bool(_hud.barrel.visible).is_false()


func test_another_players_unit_is_not_shown() -> void:
	_host.possessed_id = _crawler        # never possessed by player 0
	_host.refresh()
	assert_int(_host.active_id()).is_equal(0)
	assert_bool(_hud.barrel.visible).is_false()


func test_layout_centres_the_drawn_content_and_barrel_above_it() -> void:
	var canvas: Vector2 = Vector2(1280.0, 720.0)
	_hud.layout(canvas)
	var c: Rect2 = _hud.status.content_rect()
	var drawn: Rect2 = Rect2(_hud.status.position + c.position, c.size)
	var b: Rect2 = Rect2(_hud.barrel.position, _hud.barrel.size)
	assert_float(drawn.get_center().x).is_equal_approx(640.0, 1.0)
	assert_float(drawn.end.y).is_equal_approx(canvas.y - HudMath.param("chase_margin_du"), 0.01)
	assert_float(b.get_center().x).is_equal_approx(640.0, 1.0)
	assert_float(drawn.position.y - b.end.y).is_equal_approx(HudMath.param("chase_gap_du"), 0.01)
	assert_bool(Rect2(Vector2.ZERO, canvas).encloses(drawn)).is_true()
	assert_bool(Rect2(Vector2.ZERO, canvas).encloses(b)).is_true()


## 06 s4.3 rects at the 720 x 340 reference canvas (du): prompt / toast, feed ticker, speed / altitude blocks, stick
## BOMB and BOOST buttons. The stick zone (x 72-272) is separate: a 216 du centred strip cannot clear it (see _STICK).
const _STICK: Rect2 = Rect2(72.0, 100.0, 200.0, 240.0)
const _STICK_SLIVER_MAX_DU: float = 20.0     # the strip may enter the stick zone's right edge by this much (visual only, MOUSE_FILTER_IGNORE)


func _reference_rects() -> Array[Rect2]:
	return [Rect2(150.0, 88.0, 420.0, 44.0), Rect2(180.0, 52.0, 360.0, 28.0), Rect2(150.0, 142.0, 120.0, 56.0),
			Rect2(450.0, 142.0, 120.0, 56.0), Rect2(504.0, 264.0, 64.0, 64.0),
			Rect2(508.0, 200.0, 56.0, 56.0), Rect2(616.0, 76.0, 56.0, 56.0)]   # last = RELEASE


func _drawn(c: Rect2) -> Rect2:
	return Rect2(_hud.status.position + c.position, c.size)


func _check_compact(shield: bool) -> void:
	_possess(_crawler)
	_hud.set_profile(UiScale.Profile.COMPACT)
	_hud.status.shield_shown = shield
	_hud.status.shield_left_s = 30.0
	var canvas: Vector2 = Vector2(720.0, 340.0)
	_hud.layout(canvas)
	var drawn: Rect2 = _drawn(_hud.status.content_rect())
	var b: Rect2 = Rect2(_hud.barrel.position, _hud.barrel.size)
	var centre: Vector2 = canvas * 0.5
	assert_float(drawn.size.x).is_less_equal(216.0)
	assert_float(drawn.size.y).is_less_equal(40.0)
	assert_float(drawn.get_center().x).is_equal_approx(centre.x, 1.0)
	assert_float(drawn.end.y).is_equal_approx(canvas.y - HudMath.param("chase_margin_du"), 0.01)
	assert_float(drawn.position.y - b.end.y).is_equal_approx(HudMath.param("chase_gap_du"), 0.01)
	assert_bool(drawn.intersects(ChaseLayout.guide_rect(canvas))).is_false()
	assert_float(drawn.position.y - ChaseLayout.guide_rect(canvas).end.y).is_greater_equal(HudMath.param("chase_gap_du") - 0.01)
	var gd: Rect2 = Rect2(_hud.guide.position + _hud.guide.content_rect().position, _hud.guide.content_rect().size)   # what the guide really draws (UX-57)
	assert_bool(ChaseLayout.guide_rect(canvas).encloses(gd)).is_true()
	assert_bool(gd.intersects(drawn)).is_false()
	for r: Rect2 in _reference_rects():
		assert_bool(gd.intersects(r)).is_false()
	for r: Rect2 in _reference_rects():
		assert_bool(drawn.intersects(r)).is_false()
		assert_bool(b.intersects(r)).is_false()
	assert_bool(b.intersects(_STICK)).is_false()
	assert_float(drawn.intersection(_STICK).size.x).is_less_equal(_STICK_SLIVER_MAX_DU)
	assert_bool(b.has_point(centre)).is_false()
	assert_bool(Rect2(Vector2.ZERO, canvas).encloses(drawn)).is_true()
	assert_bool(Rect2(Vector2.ZERO, canvas).encloses(b)).is_true()
	var chip: Rect2 = Rect2(_hud.chip.position, _hud.chip.size)
	assert_bool(_hud.chip.visible).is_equal(shield)
	assert_bool(Rect2(Vector2.ZERO, canvas).encloses(chip)).is_true()
	for r: Rect2 in _reference_rects():
		assert_bool(chip.intersects(r)).is_false()
	assert_float(chip.position.y).is_greater_equal(44.0)           # below the top bar
	assert_bool(chip.intersects(Rect2(0.0, 52.0, 160.0, 90.0))).is_false()       # PiP


func test_compact_720x340_no_badge_clears_everything() -> void:
	_check_compact(false)


func test_compact_720x340_shield_chip_clears_everything() -> void:
	_check_compact(true)


func test_regular_800x500_keeps_the_stack_anchor_and_badge_in_the_cluster() -> void:
	_possess(_crawler)
	_hud.status.shield_shown = true
	var canvas: Vector2 = Vector2(800.0, 500.0)
	_hud.layout(canvas)
	var drawn: Rect2 = _drawn(_hud.status.content_rect())
	var b: Rect2 = Rect2(_hud.barrel.position, _hud.barrel.size)
	assert_bool(_hud.status.strip()).is_false()
	assert_bool(_hud.chip.visible).is_false()
	assert_float(drawn.get_center().x).is_equal_approx(400.0, 1.0)
	assert_float(drawn.end.y).is_equal_approx(canvas.y - HudMath.param("chase_margin_du"), 0.01)
	assert_float(drawn.position.y - b.end.y).is_equal_approx(HudMath.param("chase_gap_du"), 0.01)
	assert_bool(b.has_point(canvas * 0.5)).is_false()
	assert_bool(drawn.intersects(ChaseLayout.guide_rect(canvas))).is_false()
	assert_float(drawn.position.y - ChaseLayout.guide_rect(canvas).end.y).is_greater_equal(HudMath.param("chase_gap_du"))


## UX-57: COMPACT strip <= strip_max_w_du x strip_max_h_du with the shipped font at the strip text size, per locale.
func test_strip_fits_budget_in_every_shipped_locale() -> void:
	_hud.set_profile(UiScale.Profile.COMPACT)
	assert_int(HudText.strip_font_size()).is_greater_equal(12)
	var saved: String = TranslationServer.get_locale()
	for loc: String in ["en", "fi"]:
		TranslationServer.set_locale(loc)
		var rc: Rect2 = _hud.status.content_rect()
		print("UX-57 strip %s: %.1f x %.1f du" % [loc, rc.size.x, rc.size.y])
		assert_float(rc.size.x).is_less_equal(HudMath.param("strip_max_w_du"))
		assert_float(rc.size.y).is_less_equal(HudMath.param("strip_max_h_du"))
	TranslationServer.set_locale(saved)


## UX-57: the Landing guide is ship-only and yields to the barrel readout (06 s6.4).
func _on_sphere(alt: float, east: float) -> Vector3:
	return WorldTestKit.at(0.0, east).normalized() * (Sphere.PLANET_RADIUS + alt)


func _near_pad_dart() -> int:
	var _pad: int = WorldTestKit.spawn(_w, &"pad", 0, 0, _on_sphere(0.0, -2300.0))
	return WorldTestKit.spawn(_w, &"dart", 0, 0, _on_sphere(150.0, -2200.0))


func test_crawler_near_a_pad_shows_the_barrel_and_no_guide() -> void:
	var _pad: int = WorldTestKit.spawn(_w, &"pad", 0, 0, _on_sphere(0.0, -2300.0))
	_possess(_crawler)
	assert_bool(LandingHudData.from_view(_w.view(), _crawler, 0.0, 0.0).visible).is_true()    # the pad rule alone would show it
	assert_bool(_hud.barrel.visible).is_true()
	assert_bool(_hud.guide.visible).is_false()


func test_dart_near_a_pad_shows_the_guide_and_no_barrel() -> void:
	var near: int = _near_pad_dart()
	_possess(near)
	assert_bool(_hud.guide.visible).is_true()
	assert_bool(_hud.barrel.visible).is_false()


func test_guide_hides_when_far_from_a_pad_and_after_release() -> void:
	_possess(_dart)        # 500 m up, no pad: no guide
	assert_bool(_hud.guide.visible).is_false()
	var near: int = _near_pad_dart()
	var _r: CommandResult = _w.apply_command(Command.release(0))
	_w.step()
	_possess(near)
	assert_bool(_hud.guide.visible).is_true()
	_r = _w.apply_command(Command.release(0))
	_w.step()
	_host.refresh()
	assert_bool(_hud.guide.visible).is_false()


func test_guide_in_chase_truth_table() -> void:
	assert_bool(LandingMath.guide_in_chase(true, true, false)).is_true()
	assert_bool(LandingMath.guide_in_chase(true, true, true)).is_false()
	assert_bool(LandingMath.guide_in_chase(true, false, false)).is_false()
	assert_bool(LandingMath.guide_in_chase(false, true, false)).is_false()


## UX-57: the COMPACT Landing guide, measured with the shipped font at the strip text size, in every shipped locale:
## labels, bars, wrapped cues (all phases) and the pad ring fit guide_rect and keep guide_min_gap_du between them.
func test_compact_guide_text_fits_and_clears_in_every_shipped_locale() -> void:
	_hud.set_profile(UiScale.Profile.COMPACT)
	var saved: String = TranslationServer.get_locale()
	var box: Rect2 = Rect2(0.0, 0.0, HudMath.param("landing_guide_w_du"), HudMath.param("landing_guide_h_du"))
	for loc: String in ["en", "fi"]:
		TranslationServer.set_locale(loc)
		var labels: PackedStringArray = _hud.guide.worst_labels()
		var ring: Rect2 = GuideLayout.ring_rect(labels)
		assert_bool(box.encloses(ring)).is_true()
		for i: int in labels.size():
			var lab: Rect2 = GuideLayout.label_rect(i, labels[i])
			var bar: Rect2 = GuideLayout.bar_rect(i)
			assert_bool(box.encloses(lab)).override_failure_message("%s label %d %s" % [loc, i, lab]).is_true()
			assert_bool(box.encloses(bar)).is_true()
			assert_bool(GuideLayout.clear(lab, ring)).is_true()
			assert_bool(GuideLayout.clear(bar, ring)).is_true()
			assert_bool(GuideLayout.clear(lab, bar)).override_failure_message("%s label %d vs its own bar %s %s" % [loc, i, lab, bar]).is_true()
			if i > 0:       # the label under a bar clears it
				assert_bool(GuideLayout.clear(lab, GuideLayout.bar_rect(i - 1))).override_failure_message("%s label %d vs bar above" % [loc, i]).is_true()
		for cue: String in _hud.guide.all_cues():
			var cr: Rect2 = GuideLayout.cue_rect(cue, labels)
			print("UX-57 guide %s: cue '%s' %s ring %s" % [loc, cue, cr, ring])
			assert_bool(box.encloses(cr)).override_failure_message("%s cue '%s' %s outside %s" % [loc, cue, cr, box]).is_true()
			for i: int in labels.size():
				assert_bool(GuideLayout.clear(cr, GuideLayout.label_rect(i, labels[i]))).override_failure_message("%s cue '%s' vs label %d" % [loc, cue, i]).is_true()
				assert_bool(GuideLayout.clear(cr, GuideLayout.bar_rect(i))).is_true()
			if cue == TranslationServer.translate(&"hud.land.hover"):      # the ring only shows with the hover cue
				assert_bool(GuideLayout.clear(cr, ring)).override_failure_message("%s hover cue %s vs ring %s" % [loc, cr, ring]).is_true()
		assert_bool(box.encloses(_hud.guide.content_rect())).is_true()
	TranslationServer.set_locale(saved)
