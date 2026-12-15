extends GdUnitTestSuite
## UiIcons (ART-20, docs/07 s7): 100 icons in one atlas, every 06 reference resolves.

const DEF_FILES: Array[String] = ["ships", "structures", "ground_units", "towers"]


func _json(path: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func test_one_hundred_icons_with_unique_in_bounds_cells() -> void:
	assert_int(UiIcons.count()).is_equal(100)
	var seen: Dictionary = {}
	for id: String in UiIcons.ids():
		assert_bool(id.begins_with("ico_")).is_true()
		var r: Rect2 = UiIcons.region(id)
		assert_float(r.size.x).is_equal(64.0)
		assert_bool(Rect2(0, 0, 1024, 512).encloses(r)).is_true()
		assert_bool(seen.has(r.position)).is_false()
		seen[r.position] = true


func test_every_alert_kind_has_an_icon() -> void:
	var kinds: int = AlertKind.Kind.size()
	assert_int(kinds).is_equal(32)
	for k: int in kinds:
		var id: String = UiIcons.for_alert(k)
		assert_bool(UiIcons.has(id)).override_failure_message("alert %d -> '%s'" % [k, id]).is_true()
	assert_str(UiIcons.for_alert(32)).is_empty()


func test_every_def_id_has_a_class_glyph() -> void:
	for f: String in DEF_FILES:
		var doc: Dictionary = _json("res://content/defs/%s.json" % f) as Dictionary
		for key: Variant in doc.keys():
			if doc[key] is Array:
				for e: Variant in (doc[key] as Array):
					var def_id: String = String((e as Dictionary)["id"])
					assert_bool(UiIcons.has(UiIcons.for_def(def_id))).override_failure_message(def_id).is_true()
	assert_bool(UiIcons.has(UiIcons.for_def("wreck"))).is_true()
	assert_str(UiIcons.for_def("nope")).is_empty()


func test_team_slots_follow_palette_shapes() -> void:
	var pal: Dictionary = _json("res://../tools/blender/palette.json") as Dictionary
	var team: Array = pal["team"] as Array
	assert_int(team.size()).is_equal(8)
	for i: int in team.size():
		var shape: String = String((team[i] as Dictionary)["shape"])
		assert_str(UiIcons.for_team_slot(i)).is_equal("ico_team_" + shape)
		assert_bool(UiIcons.has(UiIcons.for_team_slot(i))).is_true()
	assert_str(UiIcons.for_team_slot(8)).is_empty()
	assert_str(UiIcons.for_team_slot(-1)).is_empty()


func test_named_groups_resolve() -> void:
	for id: String in [UiIcons.for_resource("ore"), UiIcons.for_resource("ice"), UiIcons.for_resource("power"),
			UiIcons.for_status("ok"), UiIcons.for_status("warn"), UiIcons.for_status("danger"),
			UiIcons.for_frame("solid"), UiIcons.for_frame("brackets"), UiIcons.for_frame("dashed"),
			UiIcons.for_camera("chase"), UiIcons.for_camera("tactical"), UiIcons.for_camera("commander"),
			UiIcons.for_input_class("pointer"), UiIcons.for_input_class("gamepad"), UiIcons.for_input_class("touch"),
			UiIcons.for_doctrine("doctrine_vanguard"), UiIcons.for_doctrine("doctrine_bulwark"), UiIcons.for_doctrine("doctrine_foundry")]:
		assert_bool(UiIcons.has(id)).override_failure_message("'%s'" % id).is_true()


func test_doctrine_defs_name_existing_icons() -> void:
	var doc: Dictionary = _json("res://content/defs/doctrines.json") as Dictionary
	for d: Variant in (doc["doctrines"] as Array):
		var key: String = String(((d as Dictionary)["presentation"] as Dictionary)["icon"])
		assert_bool(UiIcons.has(UiIcons.for_doctrine(key))).override_failure_message(key).is_true()


func test_unknown_id_is_harmless() -> void:
	assert_bool(UiIcons.has("ico_nope")).is_false()
	assert_vector(UiIcons.region("ico_nope").size).is_equal(Vector2.ZERO)
	assert_object(UiIcons.texture("ico_nope")).is_null()


func test_texture_wraps_the_atlas_cell() -> void:
	var t: AtlasTexture = UiIcons.texture(UiIcons.for_resource("ore"))
	assert_object(t).is_not_null()
	assert_vector(t.get_size()).is_equal(Vector2(64, 64))


func test_every_icon_is_reachable_through_a_group_key() -> void:
	var reached: Dictionary = {}
	var m: Dictionary = _json("res://content/ui/icons.json") as Dictionary
	for g: Variant in m.keys():
		if str(g).begins_with("_"):
			continue
		var body: Variant = m[g]
		var vals: Array = (body as Array) if body is Array else (body as Dictionary).values()
		for v: Variant in vals:
			assert_bool(UiIcons.has(str(v))).override_failure_message(str(v)).is_true()
			reached[str(v)] = true
	assert_int(reached.size()).is_equal(UiIcons.count())
	assert_str(UiIcons.for_group("hud", "fuel")).is_equal("ico_hud_fuel")
	assert_str(UiIcons.for_group("menu", "nope")).is_empty()
