extends GdUnitTestSuite
## AI-58: every null path of `AiSession.make` (sim_ai/MODULE.md): a missing `threat` block, a missing `perception.team`, a
## missing `opening_book` block, a missing or bad `military` block (AI-27), an unreadable map_dir, a book that does not
## compile, and a ship or ground def whose autopilot is absent. Each returns null and leaves the reason in
## `AiSession.last_error` (sim_ai cannot log).

const MAP: String = "res://content/maps/cradle"


func _make(c: ContentSet, map_dir: String = MAP) -> AiDriver:
	var d: AiDriver = AiSession.make(c, Terrain.new(), map_dir, Rng.new(5), PackedInt32Array([0, 1]))
	if d == null:
		assert_str(AiSession.last_error).is_not_empty()
	return d


func test_missing_threat_block() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Dictionary = c.bot_blocks.duplicate(true)
	c.bot_blocks.erase("threat")
	var d: AiDriver = _make(c)
	c.bot_blocks = saved
	assert_object(d).is_null()
	assert_str(AiSession.last_error).contains("threat")


func test_missing_perception_team() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Dictionary = c.bot_blocks.duplicate(true)
	var p: Dictionary = c.bot_blocks["perception"]
	p.erase("team")
	var d: AiDriver = _make(c)
	c.bot_blocks = saved
	assert_object(d).is_null()


func test_missing_opening_book_block() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Dictionary = c.bot_blocks.duplicate(true)
	c.bot_blocks.erase("opening_book")
	var d: AiDriver = _make(c)
	c.bot_blocks = saved
	assert_object(d).is_null()


func test_missing_or_bad_military_block() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Dictionary = c.bot_blocks.duplicate(true)
	c.bot_blocks.erase("military")
	var d: AiDriver = _make(c)
	c.bot_blocks = saved.duplicate(true)
	assert_object(d).is_null()
	assert_str(AiSession.last_error).contains("military")
	var m: Dictionary = c.bot_blocks["military"]
	m["raid_classes"] = ["no_such_ship"]                    # AI-27: a class the content lacks
	var d2: AiDriver = _make(c)
	c.bot_blocks = saved
	assert_object(d2).is_null()
	assert_str(AiSession.last_error).contains("military")


func test_unreadable_map_dir() -> void:
	assert_object(_make(Ai16Kit.content(), "res://content/maps/no_such_map")).is_null()


func test_book_that_does_not_compile() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Dictionary = c.build_orders[0].raw
	c.build_orders[0].raw = {"id": "broken", "doctrine": "vanguard", "steps": []}
	var d: AiDriver = _make(c)
	c.build_orders[0].raw = saved
	assert_object(d).is_null()
	assert_str(AiSession.last_error).contains("broken")


func test_missing_autopilot_of_a_ship_and_of_a_ground_unit() -> void:
	var c: ContentSet = Ai16Kit.content()
	var saved: Array[AutopilotDef] = c.autopilots.duplicate()
	for id: StringName in [&"ap_lancer", &"ap_harvester"]:
		var kept: Array[AutopilotDef] = []
		for a: AutopilotDef in saved:
			if a.id != id:
				kept.append(a)
		c.autopilots = kept
		var d: AiDriver = _make(c)
		c.autopilots = saved
		assert_object(d).override_failure_message("%s absent: make must return null" % id).is_null()
		assert_str(AiSession.last_error).contains(String(id))
