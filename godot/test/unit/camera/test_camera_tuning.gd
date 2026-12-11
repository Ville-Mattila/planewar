extends GdUnitTestSuite
## UX-11: CameraTuning reads content/ui/camera.json (R0 A-43); ChaseController.SPEC_DEFAULTS are its documented
## defaults (equal to the recorded file); D0 comes from the ship def's presentation.camera.chase_distance_m and
## falls back to camera.json chase.distance_m when absent (R0 A-177), on a fixture def for both paths.


func _dart_dict() -> Dictionary:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://content/defs/ships.json"))
	var ships: Dictionary = raw
	var list: Array = ships["ships"]
	for s: Variant in list:
		var d: Dictionary = s
		if str(d.get("id", "")) == "dart":
			return d.duplicate(true)
	return {}


func test_load_file_reads_sections_and_nested_blocks() -> void:
	var t: CameraTuning = CameraTuning.load_file()
	assert_bool(t.data.is_empty()).is_false()
	assert_float(t.num("chase", "distance_m", -1.0)).is_equal(35.0)
	assert_float(t.num("chase/turret", "pivot_m", -1.0)).is_equal(8.0)
	assert_float(t.num("chase/ground", "distance_m", -1.0)).is_equal(18.0)
	assert_float(t.num("chase", "no_such_key", 7.5)).is_equal(7.5)
	assert_float(t.num("no_such_section/x", "y", 2.0)).is_equal(2.0)
	assert_bool(t.section("chase/distance_m").is_empty()).is_true()


func test_as_num_and_as_flag_fall_back_on_wrong_types() -> void:
	var d: Dictionary = {"i": 3, "f": 1.5, "s": "x", "b": true}
	assert_float(CameraTuning.as_num(d, "i", 0.0)).is_equal(3.0)
	assert_float(CameraTuning.as_num(d, "f", 0.0)).is_equal(1.5)
	assert_float(CameraTuning.as_num(d, "s", 9.0)).is_equal(9.0)
	assert_bool(CameraTuning.as_flag(d, "b", false)).is_true()
	assert_bool(CameraTuning.as_flag(d, "i", false)).is_false()


func test_spec_defaults_equal_the_recorded_chase_section() -> void:
	var t: CameraTuning = CameraTuning.load_file()
	var chase: Dictionary = t.section("chase")
	for key: String in ChaseController.SPEC_DEFAULTS:
		var spec: Variant = ChaseController.SPEC_DEFAULTS[key]
		if spec is Dictionary:
			var block: Dictionary = spec
			for sub: String in block:
				assert_float(t.num("chase/" + key, sub, -999.0)).override_failure_message(key + "/" + sub) \
					.is_equal(CameraTuning.as_num(block, sub, 0.0))
		elif spec is bool:
			var sb: bool = spec
			assert_bool(CameraTuning.as_flag(chase, key, not sb)).override_failure_message(key).is_equal(sb)
		else:
			assert_float(CameraTuning.as_num(chase, key, -999.0)).override_failure_message(key) \
				.is_equal(CameraTuning.as_num(ChaseController.SPEC_DEFAULTS, key, 0.0))
	# Every recorded chase number is consumed (death is UX-14's death cam).
	for key: String in chase:
		if key == "_doc" or key == "death":
			continue
		assert_bool(ChaseController.SPEC_DEFAULTS.has(key)).override_failure_message(key).is_true()


func test_chase_distance_reads_presentation_camera_block() -> void:
	assert_float(CameraTuning.chase_distance({"camera": {"chase_distance_m": 47}}, 35.0)).is_equal(47.0)
	assert_float(CameraTuning.chase_distance({"camera": {"chase_distance_m": 23.5}}, 35.0)).is_equal(23.5)
	assert_float(CameraTuning.chase_distance({}, 35.0)).is_equal(35.0)
	assert_float(CameraTuning.chase_distance({"camera": {}}, 35.0)).is_equal(35.0)
	assert_float(CameraTuning.chase_distance({"camera": {"chase_distance_m": 0}}, 35.0)).is_equal(35.0)
	assert_float(CameraTuning.chase_distance({"camera": "x"}, 35.0)).is_equal(35.0)


func test_fixture_def_with_camera_block_sets_d0() -> void:
	var d: Dictionary = _dart_dict()
	var pres: Dictionary = d["presentation"]
	pres["camera"] = {"chase_distance_m": 58}
	var def: ShipDef = ShipDef.from_dict(d)
	var c: ChaseController = ChaseController.new(CameraTuning.load_file())
	c.set_ship(def.v_cruise, def.v_dive_max, def.presentation.raw)
	assert_float(c.chase_distance()).is_equal(58.0)


func test_fixture_def_without_camera_block_falls_back_to_camera_json() -> void:
	var d: Dictionary = _dart_dict()
	var pres: Dictionary = d["presentation"]
	pres.erase("camera")
	var def: ShipDef = ShipDef.from_dict(d)
	var t: CameraTuning = CameraTuning.from_dict({"chase": {"distance_m": 41.0}})
	var c: ChaseController = ChaseController.new(t)
	c.set_ship(def.v_cruise, def.v_dive_max, def.presentation.raw)
	assert_float(c.chase_distance()).is_equal(41.0)
	c.set_ship(def.v_cruise, def.v_dive_max)
	assert_float(c.chase_distance()).is_equal(41.0)


func test_every_content_ship_d0_is_its_def_value() -> void:
	# GD-60 (R0 A-177): the def path, not the fallback (only the Dart equals camera.json's 35).
	var want: Dictionary = {"dart": 35.0, "scout": 23.0, "lancer": 47.0, "hauler": 47.0, "bomber": 58.0}
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://content/defs/ships.json"))
	var ships: Dictionary = raw
	var list: Array = ships["ships"]
	var seen: int = 0
	var c: ChaseController = ChaseController.new(CameraTuning.load_file())
	for s: Variant in list:
		var def: ShipDef = ShipDef.from_dict(s as Dictionary)
		var cam: Dictionary = def.presentation.raw.get("camera", {})
		c.set_ship(def.v_cruise, def.v_dive_max, def.presentation.raw)
		assert_float(c.chase_distance()).override_failure_message(def.id) \
			.is_equal(CameraTuning.as_num(cam, "chase_distance_m", -1.0))
		if want.has(def.id):
			var w: float = want[def.id]
			assert_float(c.chase_distance()).override_failure_message(def.id).is_equal(w)
			seen += 1
	assert_int(seen).is_equal(want.size())


func test_ground_mode_falls_back_to_ground_distance() -> void:
	var c: ChaseController = ChaseController.new(CameraTuning.load_file())
	c.set_mode(ChaseController.Mode.GROUND)
	assert_float(c.chase_distance()).is_equal(18.0)
	c.set_ship(10.0, 20.0, {"camera": {"chase_distance_m": 24}})
	assert_float(c.chase_distance()).is_equal(24.0)


func test_empty_tuning_uses_spec_defaults() -> void:
	var c: ChaseController = ChaseController.new()
	assert_float(c.chase_distance()).is_equal(35.0)
	assert_float(c.fov_user_deg).is_equal(70.0)
	assert_float(rad_to_deg(c.up_rate_max)).is_equal_approx(300.0, 1e-3)
	assert_bool(c.roll_fade_by_vertical).is_true()


func test_transition_and_death_spec_defaults_equal_camera_json() -> void:
	# UX-14 (MODULE.md "Data owned"): the new classes' fallback consts are the recorded values, key by key, and
	# every recorded number is consumed.
	var t: CameraTuning = CameraTuning.load_file()
	var tr: Dictionary = t.section("transitions")
	for key: String in TransitionPlayer.SPEC_DEFAULTS:
		var want: float = TransitionPlayer.SPEC_DEFAULTS[key]
		var got: float = t.num("orbit", key, -999.0) if key == "a_max_m" else CameraTuning.as_num(tr, key, -999.0)
		assert_float(got).override_failure_message("transitions/" + key).is_equal(want)
	for key: String in tr:
		if key == "_doc" or key == "possess_turn_floor":
			continue
		assert_bool(TransitionPlayer.SPEC_DEFAULTS.has(key)).override_failure_message("transitions/" + key).is_true()
	var death: Dictionary = t.section("chase/death")
	for key: String in DeathCam.SPEC_DEATH:
		assert_float(CameraTuning.as_num(death, key, -999.0)).override_failure_message("death/" + key) \
			.is_equal(CameraTuning.as_num(DeathCam.SPEC_DEATH, key, 0.0))
	for key: String in death:
		if key != "_doc":
			assert_bool(DeathCam.SPEC_DEATH.has(key)).override_failure_message("death/" + key).is_true()
	assert_str(str(death.get("_doc", ""))).contains("06 s5.2")


func test_death_cam_falls_back_to_the_chase_spec_defaults() -> void:
	var dc: DeathCam = DeathCam.new(CameraTuning.from_dict({}))
	assert_float(dc.orbit_m()).is_equal(40.0)
	assert_float(dc.hold_s()).is_equal(1.5)
