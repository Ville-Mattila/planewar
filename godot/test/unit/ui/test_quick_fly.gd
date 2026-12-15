extends GdUnitTestSuite
## QuickFly and ReembodimentChooser (UX-23; docs/06 s7.6).

const FOCUS: Vector3 = Vector3(0.0, 6000.0, 0.0)


func before_test() -> void:
	var r: Result = ContentDB.load_all()
	assert_bool(r.ok).is_true()


func _at(d: float) -> Vector3:
	return FOCUS + Vector3(d, 0.0, 0.0)


func test_class_pref_and_distance() -> void:
	var v: FlyMockView = FlyMockView.new()
	v.add_ship(1, &"scout", 0, _at(0.0))
	v.add_ship(2, &"dart", 0, _at(300.0))      # 50 - 30 = 20 beats scout 10
	v.add_ship(3, &"lancer", 0, _at(2000.0))   # 40 - 200
	assert_int(QuickFly.pick(v, 0, FOCUS)).is_equal(2)
	assert_float(QuickFly.score(v, 2, 0, FOCUS)).is_equal_approx(20.0, 0.01)


func test_docked_and_serviced_dominates() -> void:
	var v: FlyMockView = FlyMockView.new()
	v.add_ship(1, &"dart", 0, _at(0.0))
	v.add_ship(2, &"hauler", 0, _at(5000.0), 1.0, 10, -1, 2, Vector3.ONE)
	assert_int(QuickFly.pick(v, 0, FOCUS)).is_equal(2)
	v.rec[2]["svc"] = Vector3(1.0, 0.5, 1.0)   # not fully serviced
	assert_int(QuickFly.pick(v, 0, FOCUS)).is_equal(1)


func test_eligibility_fuel_ammo_human_team() -> void:
	var v: FlyMockView = FlyMockView.new()
	v.add_ship(1, &"dart", 0, _at(0.0), 0.49)
	v.add_ship(2, &"dart", 0, _at(0.0), 1.0, 0)
	v.add_ship(3, &"dart", 0, _at(0.0), 1.0, 10, 2)
	v.add_ship(4, &"dart", 1, _at(0.0))
	assert_int(QuickFly.pick(v, 0, FOCUS)).is_equal(-1)
	assert_object(QuickFly.command(v, 0, 0, FOCUS)).is_null()
	v.add_ship(5, &"bomber", 0, _at(0.0), 0.5, 1)
	var c: Command = QuickFly.command(v, 0, 0, FOCUS)
	assert_int(c.kind).is_equal(Command.Kind.POSSESS)
	assert_int(c.target).is_equal(5)


func test_chooser_default_after_10s() -> void:
	var v: FlyMockView = FlyMockView.new()
	v.add_ship(1, &"dart", 0, _at(500.0))
	v.add_ship(2, &"dart", 0, _at(200.0))
	var ch: ReembodimentChooser = ReembodimentChooser.new()
	var got: Array = []
	var _c: int = ch.chosen.connect(func(c: ReembodimentChooser.Choice, cmd: Command) -> void: got.append([c, cmd]))
	ch.start(v, 0, 0, ContentDB.def_index(&"dart"), FOCUS)
	assert_int(ch.same_class_id).is_equal(2)
	assert_float(ch.same_class_dist_m).is_equal_approx(200.0, 0.01)
	ch.tick(9.9)
	assert_bool(ch.open).is_true()
	ch.tick(0.2)
	assert_bool(ch.open).is_false()
	assert_int(got.size()).is_equal(1)
	assert_int((got[0] as Array)[0]).is_equal(ReembodimentChooser.Choice.TIMEOUT)
	assert_object((got[0] as Array)[1]).is_null()
	assert_bool(ReembodimentChooser.is_default_view(ReembodimentChooser.Choice.TIMEOUT)).is_true()


func test_chooser_choices_and_keys() -> void:
	var v: FlyMockView = FlyMockView.new()
	v.add_ship(2, &"dart", 0, _at(200.0))
	var ch: ReembodimentChooser = ReembodimentChooser.new()
	var got: Array = []
	var _c: int = ch.chosen.connect(func(c: ReembodimentChooser.Choice, cmd: Command) -> void: got.append([c, cmd]))
	ch.start(v, 3, 0, ContentDB.def_index(&"dart"), FOCUS)
	assert_bool(ch.choose(0)).is_true()
	var cmd: Command = (got[0] as Array)[1]
	assert_int(cmd.kind).is_equal(Command.Kind.POSSESS)
	assert_int(cmd.target).is_equal(2)
	assert_bool(ch.choose(1)).is_false()   # closed
	ch.start(v, 3, 0, ContentDB.def_index(&"lancer"), FOCUS)   # no lancer: choice 0 disabled
	assert_bool(ch.choose(0)).is_false()
	assert_bool(ch.choose(2)).is_true()
	assert_int((got[1] as Array)[0]).is_equal(ReembodimentChooser.Choice.ROSTER)
	assert_int(ReembodimentChooser.index_for_key(KEY_1)).is_equal(0)
	assert_int(ReembodimentChooser.index_for_key(KEY_3)).is_equal(2)
	assert_int(ReembodimentChooser.index_for_key(KEY_4)).is_equal(-1)
	assert_int(ReembodimentChooser.index_for_button(JOY_BUTTON_A)).is_equal(0)
	assert_int(ReembodimentChooser.index_for_button(JOY_BUTTON_X)).is_equal(1)
	assert_int(ReembodimentChooser.index_for_button(JOY_BUTTON_Y)).is_equal(2)


func test_chooser_scene_instantiates() -> void:
	var s: PackedScene = load("res://scenes/ui/reembodiment_chooser.tscn")
	var n: ReembodimentChooserView = auto_free(s.instantiate())
	add_child(n)
	var v: FlyMockView = FlyMockView.new()
	n.open(v, 0, 0, ContentDB.def_index(&"dart"), FOCUS)
	assert_bool(n.visible).is_true()
	assert_bool(n.chooser.choose(1)).is_true()
	assert_bool(n.visible).is_false()
