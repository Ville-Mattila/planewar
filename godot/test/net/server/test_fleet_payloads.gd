extends GdUnitTestSuite
## NET-28: the match process's side of the FleetManager payloads (04 s9.3). `fixtures/fleet_payloads.json` is what
## `server-ops/fleet-manager` sends and accepts (its `fleet_contract_test.ts` holds the other side): the MatchConfig it
## relays is allocatable here, and the result it accepts names this side's fields and `result_hash`.


static func _doc() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://test/net/server/fixtures/fleet_payloads.json"))


static func _int(v: Variant) -> int:
	return roundi(float(str(v)))


func test_the_relayed_match_config_is_accepted_by_the_parser() -> void:
	var content: ContentSet = WorldTestKit.content()
	var c: MatchConfig = MatchConfig.from_dict(_doc()["relay_config"], content)
	assert_array(Array(c.errors)).is_empty()
	assert_str(c.match_id).is_equal(str(_doc()["match_id"]))
	assert_array(Array(c.player_slot)).contains_exactly([0, 2, 4])
	assert_str(c.player_name[2]).is_equal("Väinö")
	assert_int(c.player_user_id.size()).is_equal(3)


func test_the_result_hash_matches_the_services() -> void:
	var doc: Dictionary = _doc()
	var body: Dictionary = doc["result"]
	var r: MatchResult = MatchResult.new()
	r.tick = _int(body["tick"])
	r.winner_team = _int(body["winner_team"])
	var players: Array = body["players"]
	for row: Dictionary in players:
		var p: PlayerResult = PlayerResult.new()
		p.slot = _int(row["slot"])
		p.score_pilot = _int(row["score_pilot"])
		p.score_commander = _int(row["score_commander"])
		r.players.append(p)
	var match_id: String = str(doc["match_id"])
	assert_str(MatchEndMsg.result_hash(match_id, r).hex_encode()).is_equal(str(body["result_hash"]))
	r.winner_team = -1
	assert_str(MatchEndMsg.result_hash(match_id, r).hex_encode()).is_equal(str(doc["result_hash_no_winner"]))


func test_a_result_row_carries_every_field_of_player_result() -> void:
	var process_only: PackedStringArray = ["user_id", "kind", "adjutant_used", "connected_ticks", "abandoned"]
	var expected: PackedStringArray = process_only.duplicate()
	var script: Script = PlayerResult
	for prop: Dictionary in script.get_script_property_list():
		if int(str(prop["usage"])) & PROPERTY_USAGE_SCRIPT_VARIABLE != 0:
			var _a: bool = expected.push_back(str(prop["name"]))
	var players: Array = _doc()["result"]["players"]
	for row: Dictionary in players:
		assert_array(row.keys()).contains_exactly_in_any_order(Array(expected))


func test_heartbeat_phase_and_reasons_are_the_wire_ordinals() -> void:
	var doc: Dictionary = _doc()
	assert_int(_int(doc["heartbeat"]["phase"])).is_equal(Protocol.SessionPhase.PLAYING)
	assert_int(_int(doc["result"]["reason"])).is_equal(Protocol.MatchEndReason.CORES_DESTROYED)
	assert_int(_int(doc["abort"]["reason"])).is_equal(Protocol.MatchEndReason.ABANDONED)
	assert_int(Protocol.MatchEndReason.ADMIN).is_equal(4)   # the service stamps an operator's abort with it
