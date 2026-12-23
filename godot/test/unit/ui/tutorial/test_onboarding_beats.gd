extends GdUnitTestSuite
## UX-36: the M1/M2/M3 beats data, per-class prompt variants and the acceptance table shared with GD-30.

const CLASSES: Array[int] = [InputClass.Kind.TOUCH, InputClass.Kind.GAMEPAD, InputClass.Kind.POINTER]
const MISSIONS: Array[StringName] = [&"m01_landfall", &"m02_two_kill_speeds", &"m03_hands_off"]
const MAX_WORDS: int = 12


func before() -> void:
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	TranslationServer.set_locale("en")


func _row(mission: StringName, id: String) -> Dictionary:
	for r: Dictionary in OnboardingBeats.objectives(mission):
		if r["id"] == id:
			return r
	return {}


func test_missions_and_escalation_numbers() -> void:
	assert_array(OnboardingBeats.mission_ids()).contains_exactly(MISSIONS)
	assert_float(OnboardingBeats.num("pulse_s")).is_equal(20.0)
	assert_float(OnboardingBeats.num("arrow_s")).is_equal(45.0)
	assert_float(OnboardingBeats.num("skip_s")).is_equal(90.0)
	assert_int(OnboardingText.skip_button()).is_not_equal(Glyphs.UNBOUND)


func test_every_step_has_three_short_variants_and_a_known_icon() -> void:
	for m: StringName in MISSIONS:
		for s: OnboardingStep in OnboardingBeats.steps(m):
			assert_bool(UiIcons.has(s.icon)).override_failure_message(s.icon).is_true()
			for kind: int in CLASSES:
				var key: StringName = OnboardingText.key(m, s.id, kind)
				var raw: String = TranslationServer.translate(key)
				assert_str(raw).override_failure_message("missing %s" % key).is_not_equal(String(key))
				assert_int(raw.split(" ", false).size()).override_failure_message(raw).is_less_equal(MAX_WORDS)
				var shown: String = OnboardingText.prompt(m, s, 0, kind, &"xbox", null)
				assert_bool(shown.contains("{") or shown.contains("[-]")).override_failure_message(shown).is_false()


func test_btn_placeholder_uses_the_class_binding() -> void:
	var step: OnboardingStep = OnboardingStep.from_dict({"id": "dock", "done_on": "objective:o_dock"})
	assert_str(OnboardingText.prompt(&"m01_landfall", step, 0, InputClass.Kind.GAMEPAD, &"xbox", null)).is_equal("[X] Hold to land")
	assert_str(OnboardingText.binding_label(InputClass.Kind.POINTER, &"kbm", null, &"release")).is_equal("R")
	assert_str(OnboardingText.binding_label(InputClass.Kind.TOUCH, &"touch", null, &"dock")).is_equal("Dock")
	assert_str(OnboardingText.binding_label(InputClass.Kind.POINTER, &"kbm", null, &"nothing")).is_equal(Glyphs.unbound_label())
	assert_str(OnboardingText.skip_text(InputClass.Kind.GAMEPAD, &"xbox")).is_equal("[RS] Hold to skip this step")
	assert_str(OnboardingText.skip_text(InputClass.Kind.TOUCH, &"touch")).is_equal("Skip this step")


func test_counter_text() -> void:
	var rings: OnboardingStep = OnboardingBeats.steps(&"m01_landfall")[2]
	assert_str(OnboardingText.prompt(&"m01_landfall", rings, 1, InputClass.Kind.GAMEPAD, &"xbox", null)).ends_with("1/3")


func test_m1_requires_three_gates_and_a_dock_of_either_mode() -> void:
	var dock: Dictionary = _row(&"m01_landfall", "o_dock")
	assert_str(str(dock["kind"])).is_equal("LAND")
	assert_str(str((dock["params"] as Dictionary)["mode"])).is_equal("any")
	assert_bool(dock.get("optional", false)).is_false()
	assert_bool(_row(&"m01_landfall", "opt_manual_land").get("optional", false)).is_true()
	for s: OnboardingStep in OnboardingBeats.steps(&"m01_landfall"):
		if s.objective_id() == &"o_rings":
			assert_int(s.total).is_equal(3)


func test_every_objective_step_is_in_the_table() -> void:
	for m: StringName in MISSIONS:
		for s: OnboardingStep in OnboardingBeats.steps(m):
			if s.objective_id() != &"":
				assert_bool(_row(m, String(s.objective_id())).is_empty()).override_failure_message(str(s.done_on)).is_false()


## The rows are valid MissionDef objectives; GD-30 adds gate positions and radius.
func test_table_rows_make_a_valid_mission_def() -> void:
	for m: StringName in MISSIONS:
		var rows: Array = []
		for r: Dictionary in OnboardingBeats.objectives(m):
			var d: Dictionary = r.duplicate(true)
			if d["kind"] == "REACH_GATES":
				d["params"] = {"radius_m": 60, "points": [[0, 0, 0], [1, 0, 0], [2, 0, 0]]}
			rows.append(d)
		var def: MissionDef = MissionDef.from_dict({"id": String(m), "map": "cradle", "player_slot": 0, "teams": [[0]],
				"assist_options": ["pilot"], "objectives": rows, "fail": []})
		assert_array(def.errors).is_empty()


## Once GD-30 ships a mission file, it must carry the table's ids, kinds, params and flags.
func test_mission_files_match_the_table() -> void:
	for m: StringName in MISSIONS:
		var path: String = "res://content/campaign/%s.json" % m
		if not FileAccess.file_exists(path):
			continue
		var def: MissionDef = MissionDef.from_json(FileAccess.get_file_as_string(path))
		var by_id: Dictionary = {}
		for o: Variant in def.objectives:
			by_id[(o as Dictionary).get("id", "")] = o
		for r: Dictionary in OnboardingBeats.objectives(m):
			var got: Dictionary = by_id.get(r["id"], {})
			assert_str(str(got.get("kind", ""))).override_failure_message("%s %s" % [m, r["id"]]).is_equal(str(r["kind"]))
			assert_bool(got.get("optional", false)).is_equal(r.get("optional", false))
			var want: Dictionary = r.get("params", {})
			for k: Variant in want:
				assert_str(str((got.get("params", {}) as Dictionary).get(k, ""))).is_equal(str(want[k]))


func test_anchors_are_fractions_with_a_centre_fallback() -> void:
	for m: StringName in MISSIONS:
		for s: OnboardingStep in OnboardingBeats.steps(m):
			var a: Vector2 = OnboardingBeats.anchor(s.anchor)
			assert_bool(Rect2(0, 0, 1, 1).has_point(a)).is_true()
	assert_vector(OnboardingBeats.anchor(&"nope")).is_equal(Vector2(0.5, 0.5))
	assert_str(OnboardingBeats.text_of("skip_pad_button")).is_equal("r3")
