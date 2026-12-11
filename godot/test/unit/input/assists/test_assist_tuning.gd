extends GdUnitTestSuite
## UX-62: `AssistProfile.build_tuned` reads its numbers from a plain `assists.json` snapshot; `build` is the 06 s3.6 defaults;
## AimAssist and CruiseAssist read their numbers from the profile; a changed assists.json changes the content hash.

const PAD: int = InputClass.Kind.GAMEPAD
const FULL_PREFS: Dictionary = {"tier": 2}


func _shipped() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + "assists.json"))
	assert_bool(parsed is Dictionary).is_true()
	var d: Dictionary = parsed
	return d


func test_shipped_assists_json_equals_the_build_defaults() -> void:
	var a: AssistProfile = AssistProfile.build(-1, PAD, false, FULL_PREFS)
	var b: AssistProfile = AssistProfile.build_tuned(-1, PAD, false, FULL_PREFS, _shipped())
	for prop: Dictionary in a.get_property_list():
		if int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE != 0:
			var n: String = str(prop["name"])
			assert_that(b.get(n)).override_failure_message("field " + n).is_equal(a.get(n))


func test_changed_numbers_change_the_profile() -> void:
	var t: Dictionary = _shipped()
	t["aim_range_m"] = 500
	t["aim_hold_s"] = 1.5
	t["aim_oppose"] = 0.7
	t["level_delay_s"] = 0.4
	t["throttle_gain_mps"] = 20
	t["throttle_brake_mps"] = 30
	t["theta_trim_deg"] = 6
	var aim: Dictionary = (t["aim_assist_deg"] as Dictionary).duplicate()
	aim["FULL"] = 8
	t["aim_assist_deg"] = aim
	var cr: Dictionary = (t["cruise"] as Dictionary).duplicate()
	cr["heading_gain"] = 2.0
	cr["max_bank_deg"] = 20
	cr["yaw_coord"] = 0.5
	t["cruise"] = cr
	var p: AssistProfile = AssistProfile.build_tuned(-1, PAD, false, FULL_PREFS, t)
	assert_float(p.aim_range_m).is_equal(500.0)
	assert_float(p.aim_hold_s).is_equal(1.5)
	assert_float(p.aim_oppose).is_equal(0.7)
	assert_float(p.level_delay_s).is_equal(0.4)
	assert_float(p.throttle_gain_mps).is_equal(20.0)
	assert_float(p.throttle_brake_mps).is_equal(30.0)
	assert_float(p.theta_trim_deg).is_equal(6.0)
	assert_float(p.aim_assist_deg).is_equal(8.0)
	assert_float(p.aim_assist_k).is_equal(0.4)
	assert_float(p.cruise_heading_gain).is_equal(2.0)
	assert_float(p.cruise_max_bank_deg).is_equal(20.0)
	assert_float(p.cruise_yaw_coord).is_equal(0.5)
	assert_float(p.cruise_max_climb_deg).is_equal(15.0)


func test_missing_keys_fall_back_to_the_defaults() -> void:
	var p: AssistProfile = AssistProfile.build_tuned(-1, PAD, false, FULL_PREFS, {})
	assert_float(p.aim_assist_deg).is_equal(6.0)
	assert_float(p.aim_range_m).is_equal(800.0)
	assert_float(p.cruise_max_bank_deg).is_equal(30.0)


func test_theta_trim_for_uses_the_ship_override() -> void:
	var t: Dictionary = {"theta_trim_deg": 4, "theta_trim_overrides_deg": {"dart": 7}}
	assert_float(AssistProfile.theta_trim_for(t, &"dart")).is_equal(7.0)
	assert_float(AssistProfile.theta_trim_for(t, &"bomber")).is_equal(4.0)
	assert_float(AssistProfile.theta_trim_for({}, &"dart")).is_equal(4.0)


func test_aim_assist_reads_range_hold_and_oppose_from_the_profile() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 0.0)
	c.targets_pos = PackedVector3Array([c.pos + Vector3(30.0, 0.0, -400.0)])
	c.targets_vel = PackedVector3Array([Vector3.ZERO])
	var p: AssistProfile = AssistProfile.build(-1, PAD, false, FULL_PREFS)
	var out: PilotInput = PilotInput.new()
	AimAssist.apply_profile(c, p, 0.0, out)
	assert_float(out.yaw).is_less(0.0)
	p.aim_range_m = 300.0   # target now out of range
	out = PilotInput.new()
	AimAssist.apply_profile(c, p, 0.0, out)
	assert_float(out.yaw).is_equal(0.0)
	p.aim_range_m = 800.0
	p.aim_hold_s = 2.0
	out = PilotInput.new()
	AimAssist.apply_profile(c, p, 1.5, out)
	assert_float(out.yaw).is_less(0.0)
	p.aim_oppose = 0.9
	out = AssistKit.raw(0.0, 0.8)   # 0.8 no longer counts as strong opposing input
	AimAssist.apply_profile(c, p, 0.0, out)
	assert_float(out.yaw).is_less(0.8)


func test_cruise_reads_its_gains_from_the_profile() -> void:
	var st: AssistState = AssistState.new()
	CruiseAssist.capture(st, AssistKit.ctx())
	var c: AssistContext = AssistKit.ctx()
	c.basis = Basis(Vector3.UP, deg_to_rad(-10.0)) * c.basis
	var p: AssistProfile = AssistProfile.build(-1, PAD, false, FULL_PREFS)
	p.theta_trim_deg = 0.0
	var a: PilotInput = PilotInput.new()
	CruiseAssist.apply_profile(st, c, p, a)
	p.cruise_yaw_coord = 0.6
	var b: PilotInput = PilotInput.new()
	CruiseAssist.apply_profile(st, c, p, b)
	assert_float(b.yaw).is_equal_approx(a.yaw * 2.0, 0.0001)


func test_a_changed_assists_json_changes_the_content_hash() -> void:
	var texts: Dictionary = {}
	for f: String in DirAccess.get_files_at(FlightTestKit.REAL_DEFS_DIR):
		if f.ends_with(".json"):
			texts[f] = FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + f)
	var before: PackedByteArray = ContentHash.hash_texts(texts)
	var t: Dictionary = _shipped()
	t["aim_range_m"] = 801
	texts["assists.json"] = JSON.stringify(t)
	assert_bool(ContentHash.hash_texts(texts) == before).is_false()


func test_a_fresh_profile_equals_default_tuning() -> void:
	var p: AssistProfile = AssistProfile.new()
	var d: Dictionary = AssistProfile.default_tuning()
	var c: Dictionary = d["cruise"]
	assert_float(p.theta_trim_deg).is_equal(float(d["theta_trim_deg"]))
	assert_float(p.level_delay_s).is_equal(float(d["level_delay_s"]))
	assert_float(p.throttle_gain_mps).is_equal(float(d["throttle_gain_mps"]))
	assert_float(p.throttle_brake_mps).is_equal(float(d["throttle_brake_mps"]))
	assert_float(p.aim_range_m).is_equal(float(d["aim_range_m"]))
	assert_float(p.aim_hold_s).is_equal(float(d["aim_hold_s"]))
	assert_float(p.aim_oppose).is_equal(float(d["aim_oppose"]))
	assert_float(p.cruise_heading_gain).is_equal(float(c["heading_gain"]))
	assert_float(p.cruise_max_bank_deg).is_equal(float(c["max_bank_deg"]))
	assert_float(p.cruise_alt_gain_deg_per_m).is_equal(float(c["alt_gain_deg_per_m"]))
	assert_float(p.cruise_max_climb_deg).is_equal(float(c["max_climb_deg"]))
	assert_float(p.cruise_yaw_span_deg).is_equal(float(c["yaw_span_deg"]))
	assert_float(p.cruise_yaw_coord).is_equal(float(c["yaw_coord"]))


func test_deprecated_wrappers_match_the_profile_forms() -> void:
	var c: AssistContext = AssistKit.ctx(0.0, 0.0)
	c.targets_pos = PackedVector3Array([c.pos + Vector3(30.0, 0.0, -400.0)])
	c.targets_vel = PackedVector3Array([Vector3.ZERO])
	var p: AssistProfile = AssistProfile.new()
	p.aim_assist_deg = 6.0
	p.aim_assist_k = 0.4
	var a: PilotInput = PilotInput.new()
	var b: PilotInput = PilotInput.new()
	AimAssist.apply(c, 6.0, 0.4, 0.0, a)
	AimAssist.apply_profile(c, p, 0.0, b)
	assert_float(a.yaw).is_equal(b.yaw)
	assert_vector(AimAssist.pick(c, deg_to_rad(6.0))).is_equal(AimAssist.pick_within(c, deg_to_rad(6.0), p.aim_range_m))
