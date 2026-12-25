extends GdUnitTestSuite
## GD-64 (R0 B.41 A-195, A-200): the `entities`, `rules.start_kit` and start stock errors a `MissionDef` finds alone.

const CORE_0: Dictionary = {"tag": "base", "def": "core", "slot": 0, "place": {"slot": 0}}
const PLACE: Dictionary = {"lat": 1, "lon": 2}


func _def(entities: Array, rules: Dictionary = {"start_kit": [1]}, teams: Array = [[0], [1]]) -> MissionDef:
	return MissionDef.from_dict({"id": "m_x", "map": "cradle", "player_slot": 0, "teams": teams, "rules": rules, "fail": [],
			"objectives": [{"id": "o1", "kind": "SURVIVE_UNTIL", "params": {"s": 10}}], "entities": entities})


# The one error of `entry` placed after a Core of slot 0.
func _error(entry: Variant) -> String:
	var m: MissionDef = _def([CORE_0, entry])
	assert_int(m.errors.size()).override_failure_message("%s: %s" % [str(entry), str(m.errors)]).is_equal(1)
	return m.errors[0] if not m.errors.is_empty() else ""


func test_a_full_list_is_clean() -> void:
	var m: MissionDef = _def([CORE_0,
			{"tag": "ring", "place": {"feature": "crater_0_w0", "bearing_deg": 0, "distance_m": 900, "alt_m": 0}},
			{"tag": "trainer", "def": "dart", "slot": 0, "place": {"dock": "tag:base"}, "respawn_s": 5},
			{"def": "dart", "slot": 1, "place": {"dock": "shipyard"}, "after": "o1", "delay_s": 2.5},
			{"def": "bomber", "slot": 1, "place": {"slot": 1, "alt_m": 400, "facing_deg": -90}, "at_s": 780}])
	assert_array(m.errors).is_empty()
	assert_int(m.entities.size()).is_equal(5)
	assert_array(Array(m.kit_slots())).is_equal([1])
	assert_int(m.team_of(1)).is_equal(1)
	assert_int(m.team_of(4)).is_equal(-1)
	assert_array(Array(_def([], {}).kit_slots())).is_equal([0, 1])
	assert_array(Array(_def([], {"start_kit": null}).team_slots())).is_equal([0, 1])


func test_entry_errors() -> void:
	assert_str(_error("x")).starts_with(MissionDef.ERR_SHAPE)
	assert_str(_error({"tag": "base", "place": PLACE})).starts_with(MissionDef.ERR_DUPLICATE)
	assert_str(_error({"tag": "Bad Tag", "place": PLACE})).contains("tag")
	assert_str(_error({"place": PLACE})).contains("needs a tag")
	assert_str(_error({"tag": "t", "place": PLACE, "at_s": 5})).contains("'at_s'")
	assert_str(_error({"def": "dart", "slot": 3, "place": PLACE})).contains("on no team")
	assert_str(_error({"def": "dart", "place": PLACE})).contains("on no team")
	assert_str(_error({"def": "dart", "slot": 0, "place": PLACE, "respawn": 5})).contains("unknown key")
	assert_str(_error({"def": "dart", "slot": 0, "place": PLACE, "at_s": 5, "after": "o1"})).contains("exclude")
	assert_str(_error({"def": "dart", "slot": 0, "place": PLACE, "delay_s": 5})).contains("needs after")
	assert_str(_error({"def": "dart", "slot": 0, "place": PLACE, "after": "o9"})).contains("o9")
	assert_str(_error({"def": "dart", "slot": 0, "place": PLACE, "respawn_s": -1})).contains("respawn_s")
	assert_str(_error({"def": "dart", "slot": 0})).contains("place is missing")


func test_place_errors() -> void:
	for bad: Array in [[{}, "one anchor"], [{"lat": 1}, "one anchor"], [{"lat": 1, "lon": 2, "slot": 0}, "one anchor"], [{"lat": 95, "lon": 0}, "-90"],
			[{"slot": 0, "bearing_deg": 5}, "go together"], [{"slot": 0, "distance_m": -5, "bearing_deg": 1}, "go together"],
			[{"slot": 0.5}, "start slot"], [{"slot": 0, "alt_m": -1}, "alt_m"], [{"feature": "a", "alt_m": "x"}, "number"],
			[{"slot": 0, "height": 1}, "unknown place key"]]:
		var place: Dictionary = bad[0]
		assert_str(_error({"tag": "t", "place": place})).contains(str(bad[1]))
	assert_str(_error({"def": "dart", "slot": 0, "place": {"slot": 0, "alt_m": 0}})).contains("alt_m")


func test_dock_errors() -> void:
	for bad: Array in [["tag:later", "no earlier"], ["core", "start_kit"], ["refinery", "start_kit"]]:
		assert_str(_error({"def": "dart", "slot": 0, "place": {"dock": bad[0]}})).contains(str(bad[1]))
	assert_str(_error({"def": "dart", "slot": 1, "place": {"dock": "tag:base"}})).contains("another team")
	assert_str(_error({"def": "dart", "slot": 0, "place": {"dock": "tag:base", "facing_deg": 0}})).contains("takes no")
	assert_str(_error({"tag": "t", "place": {"dock": "tag:base"}})).contains("place-only")
	var on_ship: MissionDef = _def([CORE_0, {"tag": "a", "def": "dart", "slot": 0, "place": {"dock": "tag:base"}},
			{"def": "dart", "slot": 0, "place": {"dock": "tag:a"}}])
	assert_str(on_ship.error_of(MissionDef.ERR_PARAM)).contains("not a structure")
	var late: MissionDef = _def([CORE_0, {"tag": "p", "def": "pad", "slot": 0, "place": PLACE, "at_s": 9}, {"def": "dart", "slot": 0, "place": {"dock": "tag:p"}}])
	assert_str(late.error_of(MissionDef.ERR_PARAM)).contains("later")


func test_every_slot_has_exactly_one_core() -> void:
	assert_str(_def([]).error_of(MissionDef.ERR_PARAM)).contains("slot 0 has 0 Cores")
	assert_str(_def([CORE_0], {}).error_of(MissionDef.ERR_PARAM)).contains("slot 0 has 2 Cores")
	assert_str(_def([{"def": "core", "slot": 0, "place": PLACE, "at_s": 5}]).error_of(MissionDef.ERR_PARAM)).contains("before the first tick")


func test_start_kit_is_null_or_slots() -> void:
	for bad: Variant in [{"core": 1}, "all", 1, [7], [0, 0], [0.5], ["0"]]:
		assert_str(_def([], {"start_kit": bad}).error_of(MissionDef.ERR_PARAM)).override_failure_message(str(bad)).contains("start_kit")


func test_start_stock_is_whole() -> void:
	var text: String = JSON.stringify({"id": "m", "map": "cradle", "player_slot": 0, "teams": [[0]], "objectives": [], "fail": [],
			"rules": {"start_ore": 800, "start_ice": 0}})
	var m: MissionDef = MissionDef.from_json(text)                 # through JSON: every number arrives as a float
	assert_array(m.errors).is_empty()
	assert_int(m.start_ore).is_equal(800)
	assert_int(m.start_ice).is_equal(0)
	assert_int(_def([], {}).start_ore).is_equal(-1)
	for bad: Variant in [200.5, -1, "200", true]:
		var b: MissionDef = _def([], {"start_ice": bad})
		assert_str(b.error_of(MissionDef.ERR_PARAM)).override_failure_message(str(bad)).contains("start_ice")
		assert_int(b.start_ice).is_equal(-1)
