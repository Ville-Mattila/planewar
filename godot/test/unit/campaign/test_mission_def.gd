extends GdUnitTestSuite
## GD-29: the mission schema (02 s16.3) as MissionDef: the doc example, named errors, R0 A-185 sun_axis, enum pins.


func _base(extra: Dictionary = {}) -> Dictionary:
	var d: Dictionary = {"id": "m_x", "map": "cradle", "player_slot": 0, "teams": [[0], [1]], "rules": {},
			"assist_options": ["economy"], "objectives": [{"id": "o1", "kind": "SURVIVE_UNTIL", "params": {"s": 10}}], "fail": []}
	d.merge(extra, true)
	return d


func test_doc_example_parses_clean() -> void:
	var text: String = FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../docs/examples/02/16-3-mission-data-godot-content-campaign-mnn-id-json-03.json"))
	var m: MissionDef = MissionDef.from_json(text)
	assert_array(m.errors).is_empty()
	assert_str(String(m.id)).is_equal("m05_long_night")
	assert_int(m.player_slot).is_equal(2)
	assert_int(m.objectives.size()).is_equal(6)
	assert_bool(m.is_valid()).is_true()


func test_rules_map_to_match_rules_names() -> void:
	var m: MissionDef = MissionDef.from_dict(_base({"rules": {"sun_period_s": 2160, "sun_axis": "x", "sun_phase_deg": 90,
			"cold_trap_sunlit_mult": 0.5, "core_exposure_s": 1500, "hard_end_s": 2400}}))
	assert_array(m.errors).is_empty()
	assert_float(m.sun_period_s).is_equal(2160.0)
	assert_float(m.sun_phase_deg).is_equal(90.0)
	assert_float(m.cold_trap_sunlit_mult).is_equal(0.5)
	assert_float(m.core_exposure_s).is_equal(1500.0)
	assert_float(m.hard_end_s).is_equal(2400.0)


func test_sun_axis_other_than_x_fails_the_load_with_a_named_error() -> void:
	for bad: Variant in ["y", "z", "", 1, null]:
		var m: MissionDef = MissionDef.from_dict(_base({"rules": {"sun_axis": bad}}))
		assert_bool(m.is_valid()).is_false()
		assert_str(m.error_of(MissionDef.ERR_SUN_AXIS)).is_not_empty()


func test_sun_axis_absent_or_x_is_accepted() -> void:
	assert_bool(MissionDef.from_dict(_base()).is_valid()).is_true()
	assert_bool(MissionDef.from_dict(_base({"rules": {"sun_axis": "x"}})).is_valid()).is_true()


func test_runtime_refuses_a_mission_with_a_bad_sun_axis() -> void:
	var m: MissionDef = MissionDef.from_dict(_base({"rules": {"sun_axis": "y"}}))
	var rt: MissionRuntime = MissionRuntime.new(m, MissionSinkSpy.new())
	assert_int(rt.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(rt.load_error()).starts_with(MissionDef.ERR_SUN_AXIS)


func test_unknown_kinds_are_named_errors() -> void:
	var m: MissionDef = MissionDef.from_dict(_base({"objectives": [{"id": "o1", "kind": "DANCE"}], "fail": [{"kind": "SULK"}]}))
	assert_int(m.errors.size()).is_equal(2)
	assert_str(m.error_of(MissionDef.ERR_KIND)).contains("DANCE")


func test_assist_tag_must_be_offered() -> void:
	var o: Dictionary = {"id": "o1", "kind": "SURVIVE_UNTIL", "params": {"s": 5}, "assist": "pilot"}
	var m: MissionDef = MissionDef.from_dict(_base({"objectives": [o]}))
	assert_str(m.error_of(MissionDef.ERR_ASSIST)).is_not_empty()
	var ok: MissionDef = MissionDef.from_dict(_base({"objectives": [o], "assist_options": ["pilot"]}))
	assert_array(ok.errors).is_empty()


func test_param_and_shape_errors() -> void:
	var objs: Array = [{"id": "a", "kind": "CAMERA_TIER", "params": {"tier": "orbit"}}, {"id": "a", "kind": "LAND", "params": {"mode": "fly"}},
			{"id": "c", "kind": "NO_EVENT", "params": {}}, {"id": "d", "kind": "STOCKPILE", "params": {}}]
	var m: MissionDef = MissionDef.from_dict(_base({"objectives": objs, "teams": [[5]],
			"triggers": [{"at_s": 1, "do": "DIALOGUE", "key": "wrong.key"}]}))
	assert_str(m.error_of(MissionDef.ERR_DUPLICATE)).is_not_empty()
	assert_str(m.error_of(MissionDef.ERR_SHAPE)).contains("player_slot")
	assert_int(m.errors.filter(func(e: String) -> bool: return e.begins_with(MissionDef.ERR_PARAM)).size()).is_equal(6)


func test_enemy_delivers_requires_a_def() -> void:
	var m: MissionDef = MissionDef.from_dict(_base({"fail": [{"kind": "ENEMY_DELIVERS", "params": {"count": 3}}]}))
	assert_str(m.error_of(MissionDef.ERR_PARAM)).contains("'def'")


func test_missing_required_fields_and_bad_json() -> void:
	assert_bool(MissionDef.from_dict({"id": "x"}).is_valid()).is_false()
	assert_str(MissionDef.from_json("[1]").error_of(MissionDef.ERR_SHAPE)).is_not_empty()
	assert_bool(MissionDef.from_json("{oops").is_valid()).is_false()


func test_every_documented_kind_is_known() -> void:
	assert_int(MissionDef.OBJECTIVE_KINDS.size()).is_equal(22)
	assert_array(Array(MissionDef.FAIL_KINDS)).contains_exactly(["CORE_LOST", "ALLY_CORE_LOST", "ENTITY_LOST", "ENEMY_DELIVERS", "POWER_BELOW", "TIME_UP"])


func test_name_tables_match_the_sim_enums() -> void:
	assert_array(Array(MissionDef.EVENT_NAMES)).is_equal(SimEvent.Kind.keys())
	assert_array(Array(MissionDef.ALERT_NAMES)).is_equal(AlertKind.Kind.keys())
	assert_array(Array(MissionDef.GRADE_NAMES)).is_equal(LandingGrade.Grade.keys())
	assert_array(Array(MissionDef.ORDER_NAMES)).is_equal(OrderSpec.Kind.keys())
