extends GdUnitTestSuite
## UX-70: RosterModel rows from a fixture roster (06 s7.7 ROSTER row: name, doctrine, what they fly, connection, Auto economy tag, score).

const DART: int = 1000


func _view() -> RosterMockView:
	var v: RosterMockView = RosterMockView.new()
	v.add_player(0, 0, RosterModel.KIND_HUMAN, &"raider", 0)                          # local, commanding
	v.add_player(1, 0, RosterModel.KIND_HUMAN, &"warden", 77, true, false, 2)         # friendly human, Auto economy, flies 77
	v.add_player(2, 1, RosterModel.KIND_BOT, &"raider")                               # enemy bot
	v.add_player(3, 1, RosterModel.KIND_HUMAN, &"warden", 0, false)                   # enemy, disconnected
	v.add_player(5, 0, RosterModel.KIND_HUMAN, &"raider", 0, true, true)              # friendly, eliminated
	v.units[77] = DART
	v.scores[1] = Vector2i(12, 3)
	return v


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()


func test_kind_ordinals_match_the_sim() -> void:
	assert_int(RosterModel.KIND_HUMAN).is_equal(PlayerTable.KIND_HUMAN)
	assert_int(RosterModel.KIND_BOT).is_equal(PlayerTable.KIND_BOT)
	assert_int(RosterModel.KIND_OPEN).is_equal(PlayerTable.KIND_OPEN)


func test_open_slots_are_skipped_and_own_team_comes_first() -> void:
	var rows: Array[RosterRow] = RosterModel.build(_view(), 0, {})
	var slots: Array[int] = []
	for r: RosterRow in rows:
		slots.append(r.slot)
	assert_array(slots).is_equal([0, 1, 5, 2, 3])


func test_fields_of_a_row() -> void:
	var rows: Array[RosterRow] = RosterModel.build(_view(), 0, {1: "Aino"})
	var r: RosterRow = rows[1]
	assert_str(r.name).is_equal("Aino")
	assert_str(String(r.doctrine)).is_equal("warden")
	assert_int(r.flying_id).is_equal(77)
	assert_int(r.flying_def).is_equal(DART)
	assert_bool(r.auto_economy).is_true()
	assert_int(r.pilot_score).is_equal(12)
	assert_int(r.commander_score).is_equal(3)
	assert_bool(r.pickable).is_true()
	assert_bool(rows[0].is_local).is_true()
	assert_bool(rows[0].auto_economy).is_false()


func test_connection_states() -> void:
	var rows: Array[RosterRow] = RosterModel.build(_view(), 0, {})
	assert_int(rows[0].connection).is_equal(RosterRow.Connection.CONNECTED)
	assert_int(rows[2].connection).is_equal(RosterRow.Connection.ELIMINATED)
	assert_int(rows[3].connection).is_equal(RosterRow.Connection.BOT)
	assert_int(rows[4].connection).is_equal(RosterRow.Connection.DISCONNECTED)


func test_only_friendly_flying_teammates_are_pickable() -> void:
	var v: RosterMockView = _view()
	v.add_player(4, 1, RosterModel.KIND_HUMAN, &"raider", 78)   # enemy flying
	v.units[78] = DART
	var rows: Array[RosterRow] = RosterModel.build(v, 0, {})
	var idx: PackedInt32Array = RosterModel.pickable_indices(rows)
	assert_int(idx.size()).is_equal(1)
	assert_int(rows[idx[0]].slot).is_equal(1)


func test_a_dead_unit_is_not_flown() -> void:
	var v: RosterMockView = _view()
	v.units.erase(77)
	var r: RosterRow = RosterModel.build(v, 0, {})[1]
	assert_int(r.flying_id).is_equal(0)
	assert_bool(r.pickable).is_false()


func test_text_line_carries_every_field() -> void:
	var v: RosterMockView = _view()
	var rows: Array[RosterRow] = RosterModel.build(v, 0, {1: "Aino"})
	var line: String = RosterText.line(rows[1], {DART: "Dart"})
	for part: String in ["Aino", "warden", "Dart", "12", "3"]:
		assert_str(line).contains(part)
	assert_str(line).contains(TranslationServer.translate(&"ui.roster.auto_economy"))
	assert_str(RosterText.line(rows[0], {})).not_contains(TranslationServer.translate(&"ui.roster.auto_economy"))
