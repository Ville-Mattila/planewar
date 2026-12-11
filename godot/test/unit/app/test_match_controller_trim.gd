extends GdUnitTestSuite
## UX-62: the controller builds the profile from the content's assists.json and sets `theta_trim_deg` for the possessed
## ship on every possess (per-ship override, else the default).

var _mc: MatchController


func _start(trim_overrides: Dictionary, aim_range: int) -> void:
	var texts: Dictionary = {}
	for f: String in DirAccess.get_files_at(FlightTestKit.REAL_DEFS_DIR):
		if f.ends_with(".json"):
			texts[f] = FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + f)
	var a: Dictionary = (JSON.parse_string(str(texts["assists.json"])) as Dictionary)
	a["theta_trim_overrides_deg"] = trim_overrides
	a["aim_range_m"] = aim_range
	texts["assists.json"] = JSON.stringify(a)
	var c: ContentSet = ContentLoader.build(texts, {})
	assert_bool(c.ok()).is_true()
	_mc = auto_free(MatchController.new()) as MatchController
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 5
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()


func _spawn_and_possess(def: StringName) -> void:
	var c: ContentSet = Ai16Kit.content()
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var sd: ShipDef = c.ships[int(c.entity_index[def]) - DefRanges.SHIP_BASE]
	var cmd: Command = CommandPayload.debug_spawn(0, int(c.entity_index[def]), 0, 0, dir * (Sphere.PLANET_RADIUS + 400.0), Vector3(0.0, 0.0, 1.0) * sd.v_cruise, Vector3(0.0, 0.0, 1.0))
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	var id: int = 0
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == 0 and DefRanges.kind_of(_mc.view().def_id(e.a)) == DefRanges.K_SHIP:
			id = e.a
	assert_int(id).is_not_equal(0)
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_int(_mc.possessed_id).is_equal(id)


func test_profile_numbers_come_from_the_content_and_trim_follows_the_possessed_ship() -> void:
	_start({"dart": 9}, 650)
	var p: AssistProfile = _mc.assist_profile()
	assert_float(p.aim_range_m).is_equal(650.0)
	assert_float(p.theta_trim_deg).is_equal(4.0)
	_spawn_and_possess(&"dart")
	assert_float(_mc.assist_profile().theta_trim_deg).is_equal(9.0)
	assert_int(_mc.release().code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_float(_mc.assist_profile().theta_trim_deg).is_equal(4.0)


func test_a_ship_without_an_override_gets_the_default_trim() -> void:
	_start({"bomber": 9}, 800)
	_spawn_and_possess(&"dart")
	assert_float(_mc.assist_profile().theta_trim_deg).is_equal(4.0)
