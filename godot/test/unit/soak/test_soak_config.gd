extends GdUnitTestSuite
## TA-34: SoakConfig files (test/soak/configs) and their validation.

const DIR: String = "res://test/soak/configs/"


func test_the_three_caps_profile_configs_load() -> void:
	for profile: String in ["standard", "reduced", "lite"]:
		var c: SoakConfig = SoakConfig.load_file(DIR + profile + ".json")
		assert_str(c.error).is_empty()
		assert_str(String(c.caps_profile)).is_equal(profile)
		assert_int(c.minutes).is_equal(30)
		var caps: CapsDef = _content().match_rules.caps[c.caps_profile]
		assert_int(c.slots.size()).is_equal(caps.slots)
		assert_int(c.setup(c.seed_value).slots.size()).is_equal(c.slots.size())


func test_the_soak_a_config_plays_standard_to_a_match_end() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_a.json")
	assert_str(c.error).is_empty()
	assert_str(c.stop).is_equal("match_end")
	var hard_end_s: float = 0.0
	for m: ModeDef in _content().modes:
		if m.id == c.mode:
			hard_end_s = m.hard_end_s
	assert_float(c.minutes * 60.0).is_greater(hard_end_s)
	var d: Dictionary = _standard()
	d["stop"] = "never"
	assert_str(_read(d).error).contains("stop must be")


func test_a_missing_file_is_an_error() -> void:
	assert_str(SoakConfig.load_file(DIR + "nope.json").error).contains("no such config")


func test_a_missing_or_unknown_key_is_an_error() -> void:
	var d: Dictionary = _standard()
	var _e: bool = d.erase("seed")
	assert_str(_read(d).error).contains("'seed' is missing")
	d = _standard()
	d["sede"] = 1
	assert_str(_read(d).error).contains("unknown key 'sede'")


func test_a_team_short_of_the_slots_is_an_error() -> void:
	var d: Dictionary = _standard()
	d["teams"] = [0]
	assert_str(_read(d).error).contains("one team per slot")
	d = _standard()
	d["minutes"] = 0
	assert_str(_read(d).error).contains("positive")


func test_the_balance_configs_load_with_the_02_setups() -> void:
	var want: Dictionary = {"soak_a": ["pvp_team", 8, 6], "soak_b": ["pvp_1v1", 2, 6], "soak_c": ["pvp_1v1", 2, 9],
		"soak_d": ["pvp_1v1", 2, 3], "soak_e": ["pvp_2v2", 4, 3], "soak_f": ["pvp_team", 8, 2],
		"soak_f_commander_only": ["pvp_1v1", 2, 2]}
	for config_name: String in want:
		var c: SoakConfig = SoakConfig.load_file(DIR + config_name + ".json")
		assert_str(c.error).is_empty()
		assert_str(c.name).is_equal(config_name)
		var row: Array = want[config_name]
		assert_array([String(c.mode), c.slots.size(), c.matches]).is_equal(row)
		assert_int(c.setup(c.seed_value).slots.size()).is_equal(c.slots.size())


func test_maps_cycle_and_random_doctrines_repeat_with_the_seed() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_a.json")
	var maps: Array[String] = []
	for i: int in 4:
		maps.append(String(c.setup(c.seed_value + i, i).map_id))
	assert_array(maps).is_equal(["cradle", "anvil", "rimewater", "cradle"])
	var a: Dictionary = c.setup(77).to_dict()
	assert_dict(c.setup(77).to_dict()).is_equal(a)
	var seen: Dictionary = {}
	for seed_value: int in 20:
		for m: MatchSlot in c.setup(seed_value).slots:
			seen[m.doctrine] = true
	assert_int(seen.size()).is_equal(3)


func test_the_matrix_covers_all_nine_pairings() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_c.json")
	var pairs: Dictionary = {}
	for i: int in 9:
		var s: MatchSetup = c.setup(1, i)
		pairs["%s/%s" % [s.slots[0].doctrine, s.slots[1].doctrine]] = true
	assert_int(pairs.size()).is_equal(9)


func test_the_ladder_takes_its_rungs_in_turn_and_swaps_sides_each_round() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_d.json")
	var got: Array[String] = []
	for i: int in 6:
		var s: MatchSetup = c.setup(1, i)
		got.append("%s/%s" % [s.slots[0].difficulty, s.slots[1].difficulty])
	assert_array(got).is_equal(["easy/normal", "normal/hard", "hard/brutal", "normal/easy", "hard/normal", "brutal/hard"])


func test_a_bad_optional_key_value_is_an_error() -> void:
	var d: Dictionary = _standard()
	d["doctrines"] = "rondom"
	assert_str(_read(d).error).contains("doctrines must be")
	d = _standard()
	d["ladder"] = [["easy"]]
	assert_str(_read(d).error).contains("every ladder rung")


func _read(d: Dictionary) -> SoakConfig:
	var c: SoakConfig = SoakConfig.new()
	c.read(d)
	return c


func _standard() -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + "standard.json"))
	return d


func _content() -> ContentSet:
	if ContentDB.content_set() == null:
		var _r: Result = ContentDB.load_all()
	return ContentDB.content_set()
