extends GdUnitTestSuite
## Every shipped mission loads through `MissionDef.from_json` (GD-30): it alone catches duplicate objective ids, a
## `player_slot` on no team and an assist tag the mission does not offer. Headless runs: test/sim/campaign/test_missions.gd.

const DIR: String = "res://content/campaign/"


func _ids() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for file: String in DirAccess.get_files_at(DIR):
		if file.ends_with(".json"):
			var _a: bool = out.append(file.get_basename())
	out.sort()
	return out


func test_every_shipped_mission_loads() -> void:
	assert_array(Array(_ids())).contains(["m01_landfall", "m02_two_kill_speeds", "m03_hands_off"])
	for id: String in _ids():
		var m: MissionDef = MissionDef.from_json(FileAccess.get_file_as_string(DIR + id + ".json"))
		assert_array(m.errors).override_failure_message("%s: %s" % [id, m.errors]).is_empty()
		assert_str(String(m.id)).is_equal(id)


func test_every_bot_script_is_a_replace_book() -> void:
	var content: ContentSet = Ai16Kit.content()
	for id: String in _ids():
		var m: MissionDef = MissionDef.from_json(FileAccess.get_file_as_string(DIR + id + ".json"))
		for bot: Variant in m.bots:
			var entry: Dictionary = bot
			var script: String = str(entry.get("script", ""))
			if script.is_empty():
				continue
			var found: bool = false
			for book: BuildOrderDef in content.build_orders:
				if String(book.id) == script:
					found = str(book.raw.get("mode", "")) == "replace"
			assert_bool(found).override_failure_message("%s: script %s" % [id, script]).is_true()
