extends GdUnitTestSuite
## AI-58 / AI-27: `ContentSet.bot_blocks` / `ContentDB.bot_blocks` carry the `perception`, `threat`, `opening_book` and `military` blocks of
## bot_profiles.json; a missing file leaves the dictionary empty; a block that is not an object is dropped.

const DEFS: String = "res://content/defs/"


func _texts() -> Dictionary:
	var out: Dictionary = {}
	for f: String in DirAccess.get_files_at(DEFS):
		if f.ends_with(".json"):
			out[f] = FileAccess.get_file_as_string(DEFS + f)
	return out


func test_loader_carries_the_four_blocks() -> void:
	var s: ContentSet = ContentLoader.build(_texts(), {})
	assert_bool(s.ok()).is_true()
	assert_array(s.bot_blocks.keys()).contains_exactly_in_any_order(["perception", "threat", "opening_book", "military", "economy"])
	var ob: Dictionary = s.bot_blocks["opening_book"]
	assert_float(float(ob["book_end_s"])).is_equal(300.0)
	var perc: Dictionary = s.bot_blocks["perception"]
	assert_bool(perc.has("team")).is_true()


func test_missing_file_leaves_blocks_empty() -> void:
	var t: Dictionary = _texts()
	t.erase("bot_profiles.json")
	var s: ContentSet = ContentLoader.build(t, {})
	assert_bool(s.ok()).is_true()
	assert_bool(s.bot_blocks.is_empty()).is_true()


func test_non_object_block_is_dropped() -> void:
	var t: Dictionary = _texts()
	var top: Dictionary = JSON.parse_string(str(t["bot_profiles.json"]))
	top["threat"] = [1, 2]
	top["perception"] = "x"
	t["bot_profiles.json"] = JSON.stringify(top)
	var s: ContentSet = ContentLoader.build(t, {})
	assert_bool(s.bot_blocks.has("threat")).is_false()
	assert_bool(s.bot_blocks.has("perception")).is_false()
	assert_bool(s.bot_blocks.has("opening_book")).is_true()


func test_content_db_adopts_the_blocks() -> void:
	var r: Result = ContentDB.load_all()
	assert_bool(r.ok).is_true()
	assert_bool(ContentDB.bot_blocks.has("opening_book")).is_true()
	assert_bool(ContentDB.bot_blocks.has("threat")).is_true()
	assert_bool(ContentDB.bot_blocks.has("perception")).is_true()
