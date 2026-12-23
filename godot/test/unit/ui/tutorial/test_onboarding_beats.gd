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


## Equal values; JSON numbers may arrive as float or int.
func _same(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(str(a)), float(str(b)))
	return str(a) == str(b)


## What a mission file gets wrong against the table rows; empty when it matches.
func _mismatches(def: MissionDef, rows: Array[Dictionary]) -> Array[String]:
	var out: Array[String] = []
	var by_id: Dictionary = {}
	for o: Variant in def.objectives:
		by_id[(o as Dictionary).get("id", "")] = o
	for r: Dictionary in rows:
		var got: Dictionary = by_id.get(r["id"], {})
		var got_params: Dictionary = got.get("params", {})
		if str(got.get("kind", "")) != str(r["kind"]):
			out.append("%s kind" % r["id"])
		if got.get("optional", false) != r.get("optional", false):
			out.append("%s optional" % r["id"])
		if str(got.get("assist", "")) != str(r.get("assist", "")):
			out.append("%s assist" % r["id"])
		var want: Dictionary = r.get("params", {})
		for k: Variant in want:
			if not _same(got_params.get(k, ""), want[k]):
				out.append("%s params.%s" % [r["id"], k])
		if r.has("gate_count"):
			var gates: Array = got_params.get("points", got_params.get("features", []))
			if gates.size() != roundi(float(str(r["gate_count"]))):
				out.append("%s gates" % r["id"])
	return out


## Once GD-30 ships a mission file, it must carry the table's ids, kinds, params, flags and gate count.
func test_mission_files_match_the_table() -> void:
	for m: StringName in MISSIONS:
		var path: String = "res://content/campaign/%s.json" % m
		if FileAccess.file_exists(path):
			var def: MissionDef = MissionDef.from_json(FileAccess.get_file_as_string(path))
			assert_array(_mismatches(def, OnboardingBeats.objectives(m))).is_empty()


func test_the_table_check_rejects_six_gates_and_a_wrong_assist() -> void:
	var rows: Array[Dictionary] = [_row(&"m01_landfall", "o_rings"), _row(&"m03_hands_off", "o_raiders")]
	var points: Array = [[0, 0, 0], [1, 0, 0], [2, 0, 0]]
	var def: MissionDef = MissionDef.new()
	def.objectives = [{"id": "o_rings", "kind": "REACH_GATES", "params": {"radius_m": 60, "points": points}},
			{"id": "o_raiders", "kind": "DESTROY", "assist": "pilot", "params": {"def": "dart", "count": 3}}]
	assert_array(_mismatches(def, rows)).is_empty()
	def.objectives = [{"id": "o_rings", "kind": "REACH_GATES", "params": {"radius_m": 60, "points": points + points}},
			{"id": "o_raiders", "kind": "DESTROY", "params": {"def": "dart", "count": 3}}]
	assert_array(_mismatches(def, rows)).contains_exactly(["o_rings gates", "o_raiders assist"])


func test_climb_gives_no_direction() -> void:
	for kind: int in CLASSES:
		assert_str(TranslationServer.translate(OnboardingText.key(&"m01_landfall", &"climb", kind))).is_equal("Climb!")


func test_gamepad_text_follows_the_glyph_set() -> void:
	var possess: OnboardingStep = OnboardingStep.from_dict({"id": "possess", "done_on": "event:possessed_tower"})
	assert_str(OnboardingText.prompt(&"m03_hands_off", possess, 0, InputClass.Kind.GAMEPAD, &"ps", null)).starts_with("[Triangle]")
	assert_str(OnboardingText.prompt(&"m03_hands_off", possess, 0, InputClass.Kind.GAMEPAD, &"nintendo", null)).starts_with("[X]")
	var named: RegEx = RegEx.create_from_string("D-pad|\\bpress [ABXY]\\b|\\b[LR][B123]\\b")
	for m: StringName in MISSIONS:
		for s: OnboardingStep in OnboardingBeats.steps(m):
			var raw: String = TranslationServer.translate(OnboardingText.key(m, s.id, InputClass.Kind.GAMEPAD))
			assert_object(named.search(raw)).override_failure_message(raw).is_null()


func test_anchors_are_fractions_with_a_centre_fallback() -> void:
	for m: StringName in MISSIONS:
		for s: OnboardingStep in OnboardingBeats.steps(m):
			var a: Vector2 = OnboardingBeats.anchor(s.anchor)
			assert_bool(Rect2(0, 0, 1, 1).has_point(a)).is_true()
	assert_vector(OnboardingBeats.anchor(&"nope")).is_equal(Vector2(0.5, 0.5))
	assert_str(OnboardingBeats.text_of("skip_pad_button")).is_equal("r3")
