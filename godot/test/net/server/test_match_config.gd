extends GdUnitTestSuite
## NET-22: MatchConfig parsing and validation (04 s9.3), bot difficulty against the bot_profiles.json tier ids (A-181).

const USER_A: String = "aaaaaaaa-1111-4222-8333-444444444444"
const USER_B: String = "bbbbbbbb-1111-4222-8333-444444444444"


static func _dict() -> Dictionary:
	return {"match_id": "3f2b8c1e-9a4d-4e6f-8b21-5c7d9e0a1b2c", "mode": "pvp_1v1", "map_id": "cradle", "team_count": 2.0, "slots": [0.0, 2.0],
			"caps_profile": "standard", "core_exposure_s": 1200.0, "hard_end_s": 1800.0, "join_window_s": 60.0,
			"load_timeout_s": 60.0, "countdown_s": 5.0, "reconnect_grace_s": 120.0, "doctrine_pick_s": 20.0,
			"adjutant_policy": "economy", "bot_tier": "brutal", "vs_bot": true, "rating_weight": 0.5,
			"players": [{"user_id": USER_A, "slot": 0.0, "team": 0.0, "doctrine": 255.0, "display_name": "a"},
					{"user_id": USER_B, "slot": 2.0, "team": 1.0, "role": "spectator"}]}


func test_from_dict_reads_every_field_and_skips_spectators() -> void:
	var c: MatchConfig = MatchConfig.from_dict(_dict(), WorldTestKit.content())
	assert_array(Array(c.errors)).is_empty()
	assert_bool(c.ok()).is_true()
	assert_str(c.match_id).is_equal("3f2b8c1e-9a4d-4e6f-8b21-5c7d9e0a1b2c")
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


func test_every_player_needs_a_uuid_user_id_of_their_own() -> void:
	var content: ContentSet = WorldTestKit.content()
	var seated: MatchConfig = MatchConfig.from_dict(_dict(), content)
	assert_array(Array(seated.player_user_id)).contains_exactly([USER_A])
	var two: Array = [{"user_id": USER_A, "slot": 0, "team": 0}, {"user_id": USER_B, "slot": 2, "team": 1}]
	for bad: Variant in [null, "", "u", 5, USER_A, USER_A.to_upper()]:   # null = the key is absent
		var d: Dictionary = _dict()
		var players: Array = two.duplicate(true)
		if bad == null:
			var p: Dictionary = players[1]
			var _e: bool = p.erase("user_id")
		else:
			players[1]["user_id"] = bad
		d["players"] = players
		assert_bool(MatchConfig.from_dict(d, content).ok()).override_failure_message(str(bad)).is_false()
	var spectator: Dictionary = _dict()
	spectator["players"] = [{"user_id": USER_A, "slot": 0, "team": 0}, {"user_id": USER_A, "slot": 2, "team": 1, "role": "spectator"}]
	assert_bool(MatchConfig.from_dict(spectator, content).ok()).is_false()
	var built: MatchConfig = MatchConfig.for_mode(&"pvp_1v1", "cradle", 2, content)   # code-built configs too
	built.add_player(0, 0)
	assert_array(Array(built.validate(content))).contains(["player user_id is not a unique UUID"])
	built.player_user_id[0] = USER_A
	assert_array(Array(built.validate(content))).is_empty()
	built.add_player(2, 1, 255, "b", USER_A.to_upper())
	assert_array(Array(built.validate(content))).contains(["player user_id is not a unique UUID"])


func test_bad_values_are_named_in_errors() -> void:
	var cases: Array[Array] = [["bot_tier", "insane"], ["bot_tier", "adjutant_economy"], ["mode", "nope"],
			["map_id", "moon"], ["caps_profile", "huge"], ["slots", [0, 0]], ["team_count", 9],
			["adjutant_policy", "full"], ["players", [{"user_id": USER_A, "slot": 4, "team": 0}]], ["players", [{"user_id": USER_A, "slot": 0, "team": 2}]],
			["players", [{"user_id": USER_A, "slot": 0, "team": 0, "doctrine": 99}]]]
	for case: Array in cases:
		var d: Dictionary = _dict()
		d[case[0]] = case[1]
		assert_bool(MatchConfig.from_dict(d, WorldTestKit.content()).ok()).override_failure_message(str(case)).is_false()
	var missing: Dictionary = _dict()
	var _e: bool = missing.erase("hard_end_s")
	assert_array(Array(MatchConfig.from_dict(missing, WorldTestKit.content()).errors)).contains(["missing hard_end_s"])


func test_the_shared_cases_are_accepted_and_refused_like_by_the_schema() -> void:
	var cases: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://test/net/server/fixtures/match_config_cases.json"))
	for key: String in ["good", "bad"]:
		for row: Dictionary in cases[key]:
			var d: Dictionary = (cases["base"] as Dictionary).duplicate(true)
			d.merge(row["set"] as Dictionary, true)
			var c: MatchConfig = MatchConfig.from_dict(d, WorldTestKit.content())
			assert_bool(c.ok()).override_failure_message("%s: %s %s" % [key, row["name"], c.errors]).is_equal(key == "good")


func test_validate_range_checks_a_config_built_in_code() -> void:
	var content: ContentSet = WorldTestKit.content()
	for change: Array in [["join_window_s", 1e300], ["reconnect_grace_s", -1.0], ["hard_end_s", -5.0], ["countdown_s", INF],
			["rating_weight", 7.0], ["spectators_max", 100000], ["match_id", "not-a-uuid"]]:
		var c: MatchConfig = MatchConfig.for_mode(&"pvp_1v1", "cradle", 2, content)
		c.set(str(change[0]), change[1])
		assert_array(Array(c.validate(content))).override_failure_message(str(change)).is_not_empty()


func test_tiny_test_is_a_debug_build_map_only() -> void:
	assert_bool(MatchConfig.map_allowed("tiny_test", true)).is_true()
	assert_bool(MatchConfig.map_allowed("tiny_test", false)).is_false()
	assert_bool(MatchConfig.map_allowed("cradle", false)).is_true()
	assert_bool(MatchConfig.map_allowed("moon", true)).is_false()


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


func test_a_pvp_match_of_three_teams_is_refused_until_the_delay_is_ruled() -> void:
	var content: ContentSet = WorldTestKit.content()
	for mode: StringName in [&"pvp_team", &"custom"]:
		var c: MatchConfig = MatchConfig.for_mode(mode, "cradle", 6, content)
		c.team_count = 3
		for i: int in c.player_slot.size():
			c.player_team[i] = i % 3
		var refused: bool = str(c.validate(content)).contains("teams needs a ruling")
		assert_bool(refused).is_equal(mode == &"pvp_team")

