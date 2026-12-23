extends GdUnitTestSuite
## NET-22: MatchConfig parsing and validation (04 s9.3), bot difficulty against the bot_profiles.json tier ids (A-181).


static func _dict() -> Dictionary:
	return {"match_id": "abc", "mode": "pvp_1v1", "map_id": "cradle", "team_count": 2.0, "slots": [0.0, 2.0],
			"caps_profile": "standard", "core_exposure_s": 1200.0, "hard_end_s": 1800.0, "join_window_s": 60.0,
			"load_timeout_s": 60.0, "countdown_s": 5.0, "reconnect_grace_s": 120.0, "doctrine_pick_s": 20.0,
			"adjutant_policy": "economy", "bot_tier": "brutal", "vs_bot": true, "rating_weight": 0.5,
			"players": [{"slot": 0.0, "team": 0.0, "doctrine": 255.0, "display_name": "a"},
					{"slot": 2.0, "team": 1.0, "role": "spectator"}]}


func test_from_dict_reads_every_field_and_skips_spectators() -> void:
	var c: MatchConfig = MatchConfig.from_dict(_dict(), WorldTestKit.content())
	assert_array(Array(c.errors)).is_empty()
	assert_bool(c.ok()).is_true()
	assert_str(c.match_id).is_equal("abc")
	assert_int(c.team_count).is_equal(2)
	assert_array(Array(c.slots)).contains_exactly([0, 2])
	assert_float(c.doctrine_pick_s).is_equal(20.0)
	assert_str(String(c.bot_tier)).is_equal("brutal")
	assert_bool(c.vs_bot).is_true()
	assert_float(c.rating_weight).is_equal(0.5)
	assert_array(Array(c.player_slot)).contains_exactly([0])
	assert_array(Array(c.player_name)).contains_exactly(["a"])
	assert_int(c.team_of(2)).is_equal(1)
	var none: Dictionary = _dict()
	none["hard_end_s"] = null
	assert_float(MatchConfig.from_dict(none, WorldTestKit.content()).hard_end_s).is_equal(-1.0)


func test_bad_values_are_named_in_errors() -> void:
	var cases: Array[Array] = [["bot_tier", "insane"], ["bot_tier", "adjutant_economy"], ["mode", "nope"],
			["map_id", "moon"], ["caps_profile", "huge"], ["slots", [0, 0]], ["team_count", 9],
			["adjutant_policy", "full"], ["players", [{"slot": 4, "team": 0}]], ["players", [{"slot": 0, "team": 2}]],
			["players", [{"slot": 0, "team": 0, "doctrine": 99}]]]
	for case: Array in cases:
		var d: Dictionary = _dict()
		d[case[0]] = case[1]
		assert_bool(MatchConfig.from_dict(d, WorldTestKit.content()).ok()).override_failure_message(str(case)).is_false()
	var missing: Dictionary = _dict()
	var _e: bool = missing.erase("hard_end_s")
	assert_array(Array(MatchConfig.from_dict(missing, WorldTestKit.content()).errors)).contains(["missing hard_end_s"])


func test_the_schema_tier_enum_is_the_bot_profiles_tier_ids() -> void:
	var content: ContentSet = WorldTestKit.content()
	var text: String = FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://") + "../tools/schemas/match_config.schema.json")
	var schema: Dictionary = JSON.parse_string(text)
	var props: Dictionary = schema["properties"]
	var tier: Dictionary = props["bot_tier"]
	var ids: Array = tier["enum"]
	var rows: Array = content.bot_profiles.map(func(b: BotProfileDef) -> String: return String(b.id))
	assert_array(ids).contains_exactly(rows.filter(func(s: String) -> bool: return not s.begins_with("adjutant_")))
	var maps: Dictionary = props["map_id"]
	assert_array(maps["enum"] as Array).contains_exactly(Array(MatchConfig.MAP_IDS))
