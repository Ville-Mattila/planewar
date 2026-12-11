extends GdUnitTestSuite
## AI-21 (05 s11.1): capture -> JSON -> replay reproduces the same mode / target; FakeSimView answers like a SimView
## over its records (vision, ids_near masks); the recorded situations under situations/ replay to their `expect`.

const DIR: String = "res://test/unit/sim_ai/situations/"


# [world, driver, ATTACK-ordered Dart ENGAGEd on a Bomber, the Bomber] after 1.5 s of a live fight.
func _fight() -> Array:
	var w: SimWorld = DartKit.world(11)
	var d: AiDriver = DartKit.driver(w)
	var cruise: DartKit.CruiseBrain = DartKit.CruiseBrain.new(DartKit.gains_of(&"bomber"), w.terrain())
	d.set_brain(DartKit.class_of(&"bomber"), cruise)
	var home: Vector3 = Vector3(1, 0, 0)
	var _core: int = DartKit.spawn(w, &"core", 0, DartKit.above(w, home, 0.0), Vector3.ZERO, Vector3(0, 1, 0))
	var pb: Vector3 = DartKit.above(w, DartKit.offset(home, 0.0, 600.0), 400.0)
	var hb: Vector3 = DartKit.heading(pb, DartKit.above(w, DartKit.offset(home, 500.0, 600.0), 400.0))
	var bomber: int = DartKit.spawn(w, &"bomber", DartKit.FOE, pb, hb * 70.0, hb)
	cruise.heading[bomber] = hb
	var pd: Vector3 = DartKit.above(w, DartKit.offset(home, -300.0, 600.0), 400.0)
	var dart: int = DartKit.spawn(w, &"dart", 0, pd, hb * 90.0, hb)
	DartKit.order(w, dart, OrderSpec.make(OrderSpec.Kind.ATTACK, bomber))
	for _k: int in 45:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	return [w, d, dart, bomber]


func test_live_capture_roundtrips_through_json_and_replays_the_same_decision() -> void:
	var f: Array = _fight()
	var w: SimWorld = f[0] as SimWorld
	var d: AiDriver = f[1] as AiDriver
	var dart: int = f[2] as int
	var s: int = EntityId.slot(dart)
	assert_int(d.state.mode[s]).is_equal(AiTag.Tag.ENGAGE)   # the fight is on: the capture is of a real decision
	assert_int(d.state.target[s]).is_equal(f[3] as int)
	var cap: Dictionary = SituationCapture.capture(w.view(), d.state, dart)
	var parsed: Dictionary = SituationCapture.parse(SituationCapture.to_json(cap))
	assert_bool(parsed.is_empty()).is_false()
	assert_int(SituationCapture.inum(SituationCapture.dict(parsed, "expect"), "mode")).is_equal(AiTag.Tag.ENGAGE)
	assert_int(SituationCapture.inum(SituationCapture.dict(parsed, "expect"), "target")).is_equal(f[3] as int)
	var r: Dictionary = SituationReplay.replay(parsed)
	assert_int(r["mode"] as int).is_equal(AiTag.Tag.ENGAGE)
	assert_int(r["target"] as int).is_equal(f[3] as int)
	assert_int(SituationCapture.arr(parsed, "others").size()).is_greater_equal(1)   # the Bomber (and the Core pad) in view


func test_capture_lists_only_what_the_team_sees() -> void:
	var f: Array = _fight()
	var w: SimWorld = f[0] as SimWorld
	var d: AiDriver = f[1] as AiDriver
	var cap: Dictionary = SituationCapture.capture(w.view(), d.state, f[2] as int, 8000.0)
	var team: int = w.view().team(f[2] as int)
	for o: Variant in SituationCapture.arr(cap, "others"):
		var e: Dictionary = SituationCapture.dict_of(o)
		assert_bool(w.view().visible_to(team, SituationCapture.inum(e, "id"))).is_true()
		assert_bool(SituationCapture.flag(e, "visible")).is_true()


func test_capture_of_a_dead_id_is_empty_and_parse_refuses_bad_input() -> void:
	var f: Array = _fight()
	var w: SimWorld = f[0] as SimWorld
	assert_bool(SituationCapture.capture(w.view(), (f[1] as AiDriver).state, 0).is_empty()).is_true()
	assert_bool(SituationCapture.parse("not json").is_empty()).is_true()
	assert_bool(SituationCapture.parse("[1]").is_empty()).is_true()
	assert_bool(SituationCapture.parse("{\"version\": 99}").is_empty()).is_true()


func test_apply_state_is_the_inverse_of_state_of() -> void:
	var f: Array = _fight()
	var d: AiDriver = f[1] as AiDriver
	var s: int = EntityId.slot(f[2] as int)
	var a: Dictionary = SituationCapture.state_of(d.state, s)
	var st2: AiState = AiState.new()
	SituationCapture.apply_state(st2, s, SituationCapture.dict(SituationCapture.parse("{\"version\":1,\"x\":%s}" % JSON.stringify(a)), "x"))
	assert_bool(SituationCapture.state_of(st2, s) == a).is_true()


func test_fake_sim_view_answers_from_its_records() -> void:
	var v: FakeSimView = FakeSimView.new()
	v.now = 77
	v.observer_team = 0
	var a: FakeSimView.Rec = FakeSimView.Rec.new()
	a.id = EntityId.make(3, 1)
	a.team = 0
	a.kind = EntityStore.K_SHIP
	a.pos = Vector3(Sphere.PLANET_RADIUS + 100.0, 0.0, 0.0)
	var b: FakeSimView.Rec = FakeSimView.Rec.new()
	b.id = EntityId.make(4, 1)
	b.team = 1
	b.kind = EntityStore.K_SHIP
	b.pos = a.pos + Vector3(0.0, 50.0, 0.0)
	b.visible = false
	var c: FakeSimView.Rec = FakeSimView.Rec.new()
	c.id = EntityId.make(5, 1)
	c.team = 0
	c.kind = EntityStore.K_STRUCTURE
	c.pos = a.pos + Vector3(0.0, 0.0, 80.0)
	for r: FakeSimView.Rec in [a, b, c]:
		var _x: FakeSimView.Rec = v.add(r)
	assert_int(v.tick()).is_equal(77)
	assert_bool(v.alive(a.id)).is_true()
	assert_bool(v.alive(EntityId.make(9, 1))).is_false()
	assert_int(v.ids_near(a.pos, 100.0, Spatial.MASK_SHIP).size()).is_equal(2)
	assert_int(v.ids_near(a.pos, 100.0, Spatial.MASK_STRUCTURE).size()).is_equal(1)
	assert_int(v.ids_near(a.pos, 40.0, Spatial.MASK_SHIP).size()).is_equal(1)   # b at 50 m is out, a itself
	assert_bool(v.visible_to(0, b.id)).is_false()   # unseen enemy
	assert_bool(v.visible_to(0, c.id)).is_true()
	var out: PackedInt32Array = PackedInt32Array()
	assert_int(v.visible_enemy_ships(0, out)).is_equal(0)
	b.visible = true
	assert_int(v.visible_enemy_ships(0, out)).is_equal(1)
	assert_int(out[0]).is_equal(b.id)
	assert_int(v.structures().size()).is_equal(1)


func test_recorded_situations_replay_to_their_expected_decision() -> void:
	var seen: int = 0
	for f: String in DirAccess.get_files_at(DIR):
		if not f.ends_with(".json"):
			continue
		var d: Dictionary = SituationCapture.parse(FileAccess.get_file_as_string(DIR + f))
		assert_bool(d.is_empty()).override_failure_message(f).is_false()
		var r: Dictionary = SituationReplay.replay(d)
		var exp: Dictionary = SituationCapture.dict(d, "expect")
		assert_int(r["mode"] as int).override_failure_message("%s mode" % f).is_equal(SituationCapture.inum(exp, "mode"))
		assert_int(r["target"] as int).override_failure_message("%s target" % f).is_equal(SituationCapture.inum(exp, "target"))
		seen += 1
	assert_int(seen).is_greater_equal(1)


func test_sources_are_pure() -> void:
	var src: String = FileAccess.get_file_as_string("res://src/sim_ai/situation_capture.gd")
	for bad: String in ["extends Node", "await ", ".emit(", "Log.", "randf", "randi"]:
		assert_bool(src.contains(bad)).override_failure_message(bad).is_false()


# Vision fairness on replay: the same recorded AUTO Dart with the Bomber unseen (not in the capture) does not hold it.
func test_replay_without_the_enemy_in_view_drops_the_target() -> void:
	var d: Dictionary = SituationCapture.parse(FileAccess.get_file_as_string(DIR + "dart_auto_engages_enemy_in_range.json"))
	var foe: int = SituationCapture.inum(SituationCapture.dict(d, "expect"), "target")
	var kept: Array = []
	for o: Variant in SituationCapture.arr(d, "others"):
		if SituationCapture.inum(SituationCapture.dict_of(o), "id") != foe:
			kept.append(o)
	d["others"] = kept
	var r: Dictionary = SituationReplay.replay(d)
	assert_int(r["target"] as int).is_equal(0)
	assert_int(r["mode"] as int).is_not_equal(AiTag.Tag.ENGAGE)


# A pad outside the capture window is still recorded, so FakeSimView places it where it was, not at the origin.
func test_a_pad_beyond_the_radius_is_still_captured_with_its_position() -> void:
	var f: Array = _fight()
	var w: SimWorld = f[0] as SimWorld
	var dart: int = f[2] as int
	var pad: int = w.view().nearest_friendly_pad(dart)
	assert_int(pad).is_not_equal(0)
	var cap: Dictionary = SituationCapture.capture(w.view(), (f[1] as AiDriver).state, dart, 10.0)
	assert_int(SituationCapture.inum(SituationCapture.dict(cap, "pad"), "id")).is_equal(pad)
	var fake: FakeSimView = FakeSimView.new()
	var _id: int = fake.load_situation(SituationCapture.parse(SituationCapture.to_json(cap)))
	assert_bool(fake.alive(pad)).is_true()
	assert_vector(fake.pos(pad)).is_equal(w.view().pos(pad))
	assert_vector(fake.pos(pad)).is_not_equal(Vector3.ZERO)
