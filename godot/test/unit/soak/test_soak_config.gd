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
