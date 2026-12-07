extends GdUnitTestSuite
## UX-39: the offline match starts from a setup record, ticks, pauses, saves, loads and resumes on the same tick (and then
## stays byte-identical to an uninterrupted run); possession follows the session (router mode, assist context, render pose).

const TICKS_HZ: int = 30

var _mc: MatchController


static func _content() -> ContentSet:
	return Ai16Kit.content()


static func _setup() -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 11
	s.mode = &"skirmish"
	s.local_slot = 0
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"normal"))
	return s


func _make(debug: bool = false) -> MatchController:
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	var res: Result = mc.start(_setup(), _content(), debug)
	assert_bool(res.ok).override_failure_message("start: %s" % res.message).is_true()
	return mc


func _run(mc: MatchController, n: int) -> void:
	for _i: int in n:
		mc.tick_once()


func before_test() -> void:
	_mc = _make()


func test_start_builds_world_session_and_bots() -> void:
	assert_bool(_mc.is_running()).is_true()
	assert_int(_mc.tick()).is_equal(0)
	assert_int(_mc.session().bot_slot.size()).is_equal(1)
	assert_int(_mc.session().bot_slot[0]).is_equal(2)
	assert_int(_mc.view().structures().size()).is_greater(1)   # both start kits
	assert_object(_mc.terrain()).is_not_null()
	assert_int(_mc.possessed_id).is_equal(0)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)


func test_start_refuses_a_bad_map_and_an_empty_setup() -> void:
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	var bad: MatchSetup = _setup()
	bad.map_id = &"no_such_map"
	assert_bool(mc.start(bad, _content()).ok).is_false()
	assert_bool(mc.start(MatchSetup.new(), _content()).ok).is_false()
	assert_bool(mc.is_running()).is_false()


func test_ticks_at_tick_hz_through_the_frame_driver() -> void:
	_mc.advance(1.0)   # one second of frames in one call: capped, never a burst of 30
	assert_int(_mc.tick()).is_equal(MatchController.MAX_CATCH_UP)
	var before: int = _mc.tick()
	for _i: int in TICKS_HZ:
		_mc.advance(1.0 / float(TICKS_HZ))
	assert_int(_mc.tick() - before).is_equal(TICKS_HZ)


func test_pause_stops_the_clock_and_menu_modes_the_router() -> void:
	_run(_mc, 5)
	_mc.set_paused(true)
	assert_bool(_mc.is_paused()).is_true()
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.MENU)
	_mc.advance(2.0)
	_mc.tick_once()
	assert_int(_mc.tick()).is_equal(5)
	_mc.set_paused(false)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)
	_run(_mc, 1)
	assert_int(_mc.tick()).is_equal(6)


func test_save_load_resumes_on_the_same_tick_and_stays_identical() -> void:
	_run(_mc, 90)
	_mc.set_paused(true)
	var bytes: PackedByteArray = _mc.save_bytes()
	var at_save: PackedByteArray = _mc.world().serialize()
	_run(_mc, 10)   # paused: nothing moves
	assert_bool(_mc.world().serialize() == at_save).is_true()
	_mc.set_paused(false)
	_run(_mc, 60)   # the uninterrupted run: ticks 91..150
	var uninterrupted: PackedByteArray = _mc.world().serialize()
	var other: MatchController = auto_free(MatchController.new()) as MatchController
	var res: Result = other.load_bytes(bytes, _content())
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	assert_int(other.tick()).is_equal(90)
	assert_bool(other.world().serialize() == at_save).is_true()
	assert_int(other.session().bot_slot.size()).is_equal(1)
	_run(other, 60)
	assert_int(other.tick()).is_equal(150)
	assert_bool(other.world().serialize() == uninterrupted).override_failure_message("diverged after the load").is_true()


func test_load_in_place_while_paused_stays_paused_and_resumes() -> void:
	_run(_mc, 30)
	var bytes: PackedByteArray = _mc.save_bytes()
	_run(_mc, 30)
	_mc.set_paused(true)
	var res: Result = _mc.load_bytes(bytes, _content())
	assert_bool(res.ok).is_true()
	assert_int(_mc.tick()).is_equal(30)
	assert_bool(_mc.is_paused()).is_true()
	_mc.set_paused(false)
	_run(_mc, 1)
	assert_int(_mc.tick()).is_equal(31)


func test_save_file_round_trip_and_refusals() -> void:
	_run(_mc, 20)
	var path: String = "user://ux39_test_save.pwms"
	assert_int(_mc.save_file(path)).is_equal(OK)
	var other: MatchController = auto_free(MatchController.new()) as MatchController
	assert_bool(other.load_file(path, _content()).ok).is_true()
	assert_int(other.tick()).is_equal(20)
	DirAccess.remove_absolute(path)
	assert_bool(other.load_file(path, _content()).ok).is_false()
	assert_bool(other.load_bytes(PackedByteArray([1, 2, 3]), _content()).ok).is_false()
	var good: PackedByteArray = _mc.save_bytes()
	good[good.size() - 1] = good[good.size() - 1] ^ 0xFF   # world SHA-256 mismatch
	assert_bool(other.load_bytes(good, _content()).ok).is_false()


func test_match_save_container_round_trip() -> void:
	var packed: PackedByteArray = MatchSave.pack(_setup(), 7, PackedByteArray([9, 8, 7]))
	var s: MatchSave = MatchSave.unpack(packed)
	assert_object(s).is_not_null()
	assert_int(s.tick).is_equal(7)
	assert_array(s.world_bytes).contains_exactly([9, 8, 7])
	assert_int(s.setup.slots.size()).is_equal(2)
	assert_int(s.setup.slot_of(2).kind).is_equal(PlayerTable.KIND_BOT)
	assert_str(s.setup.slot_of(2).difficulty).is_equal("normal")
	assert_object(MatchSave.unpack(packed.slice(0, 10))).is_null()


func test_bindings_are_shared_with_the_mappers() -> void:
	assert_object(_mc.router.ground_mapper.bindings).is_same(_mc.bindings)
	assert_object(_mc.router.kbm_mapper.bindings).is_same(_mc.bindings)
	assert_object(_mc.router.gamepad_mapper.bindings).is_same(_mc.bindings)


func test_set_assist_profile_follows_class_and_settings() -> void:
	var seen: Array[int] = []
	_mc.router.input_class_changed.connect(func(k: int) -> void: seen.append(k))
	var ev: InputEventJoypadButton = InputEventJoypadButton.new()
	ev.pressed = true
	ev.button_index = JOY_BUTTON_A
	_mc.router.route_event(ev, 1000)
	assert_int(_mc.router.input_class()).is_equal(InputClass.Kind.GAMEPAD)
	assert_array(seen).contains([InputClass.Kind.GAMEPAD])
	assert_int(_mc.router._profile.tier).is_equal(InputClass.TIER_STANDARD)   # gamepad default
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	assert_int(_mc.router._profile.tier).is_equal(InputClass.TIER_RAW)
	assert_object(_mc.router._context).is_same(_mc.assists.ctx)
