extends GdUnitTestSuite
## AI-28 (R0 A-181): `AiDriver.add_bot(slot, profile_id)` resolves the tier from the bot_profiles tier rows and schedules it;
## an unknown id, an `adjutant_*` id or a bad slot is Log.error and no change. `bot_brain()` is the Commander brain.

var _errors: Array[String] = []


func _driver() -> AiDriver:
	var d: AiDriver = AiDriver.new(Rng.new(1))
	d.bind_profiles(Ai23Kit.content())
	return d


func _sink(_level: int, _tag: StringName, msg: String) -> void:
	_errors.append(msg)


func before_test() -> void:
	_errors.clear()
	Log.set_sink(_sink)


func after_test() -> void:
	Log.set_sink(Callable())


func test_the_four_tier_ids_resolve_to_their_tiers() -> void:
	var d: AiDriver = _driver()
	var ids: Array[StringName] = [&"easy", &"normal", &"hard", &"brutal"]
	for t: int in 4:
		d.add_bot(t + 1, ids[t])
	assert_array(Array(d._bots_t.slot)).contains_exactly([1, 2, 3, 4])
	assert_array(Array(d._bots_t.tier)).contains_exactly([0, 1, 2, 3])
	assert_array(_errors).is_empty()
	assert_bool(d.bot_due(1, 0, 86)).is_true()      # (86 + 4) % 90: Easy's period
	assert_bool(d.bot_due(2, 1, 22)).is_true()      # (22 + 8) % 30


func test_a_second_add_bot_for_a_slot_changes_its_tier() -> void:
	var d: AiDriver = _driver()
	d.add_bot(2, &"easy")
	d.add_bot(2, &"brutal")
	assert_array(Array(d._bots_t.slot)).contains_exactly([2])
	assert_array(Array(d._bots_t.tier)).contains_exactly([3])


func test_an_unknown_id_is_an_error_and_no_change() -> void:
	var d: AiDriver = _driver()
	d.add_bot(1, &"impossible")
	d.add_bot(1, &"")
	assert_array(Array(d._bots_t.slot)).is_empty()
	assert_int(_errors.size()).is_equal(2)


func test_an_adjutant_id_is_an_error_and_no_change() -> void:
	var d: AiDriver = _driver()
	d.add_bot(1, &"adjutant_economy")
	d.add_bot(1, &"adjutant_assist")
	assert_array(Array(d._bots_t.slot)).is_empty()
	assert_int(_errors.size()).is_equal(2)
	assert_str(_errors[0]).contains("adjutant_economy")


func test_a_bad_slot_is_an_error_and_no_change() -> void:
	var d: AiDriver = _driver()
	d.add_bot(-1, &"easy")
	d.add_bot(PlayerTable.SLOTS, &"easy")
	assert_array(Array(d._bots_t.slot)).is_empty()
	assert_int(_errors.size()).is_equal(2)


func test_a_driver_without_bound_profiles_refuses_every_id() -> void:
	var d: AiDriver = AiDriver.new(Rng.new(1))
	d.add_bot(1, &"easy")
	assert_array(Array(d._bots_t.slot)).is_empty()
	assert_int(_errors.size()).is_equal(1)


func test_schedule_and_unschedule_keep_their_contract() -> void:
	var d: AiDriver = _driver()
	d.schedule_bot(3, 2)
	d.schedule_bot(3, 1)
	assert_array(Array(d._bots_t.tier)).contains_exactly([1])
	d.unschedule_bot(3)
	assert_array(Array(d._bots_t.slot)).is_empty()


func test_bot_brain_is_the_brain_set_with_the_bot_flag() -> void:
	var d: AiDriver = _driver()
	assert_object(d.bot_brain()).is_null()
	var cb: CommanderBrain = Ai23Kit.commander()
	d.set_brain(15, cb, true)
	assert_object(d.bot_brain()).is_same(cb)
