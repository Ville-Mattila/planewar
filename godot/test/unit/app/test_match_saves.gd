extends GdUnitTestSuite
## UX-42: the save slots: what each file is, the round trip, and which one Continue takes.


var _scale: float = 1.0


func before_test() -> void:
	_scale = Engine.time_scale
	AppSavesBox.open("slots")


func after_test() -> void:
	AppSavesBox.close()
	Engine.time_scale = _scale
	App.offline_match = false


func _started() -> MatchController:
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	add_child(mc)
	assert_bool(mc.start(AppOnlineRig.setup_tiny(), Ai16Kit.content(), true).ok).is_true()
	for _i: int in 5:
		mc.tick_once()
	return mc


## `bytes` as the slot's only file.
func _put(id: StringName, bytes: PackedByteArray) -> void:
	var _m: Error = DirAccess.make_dir_recursive_absolute(MatchSaves.dir)
	for suffix: String in [SafeFile.TMP_SUFFIX, SafeFile.BAK_SUFFIX]:
		var _r: Error = DirAccess.remove_absolute(MatchSaves.path(id) + suffix)
	var f: FileAccess = FileAccess.open(MatchSaves.path(id), FileAccess.WRITE)
	var _w: bool = f.store_buffer(bytes)
	f.close()


func _state(id: StringName) -> int:
	return MatchSaves.probe(id, Ai16Kit.content())["state"]


func test_three_manual_slots_and_the_autosave_round_trip() -> void:
	var mc: MatchController = _started()
	for id: StringName in MatchSaves.ids():
		assert_int(_state(id)).is_equal(MatchSaves.State.EMPTY)
	assert_bool(MatchSaves.any()).is_false()
	var ticks: Array[int] = []
	var ids: Array[StringName] = [MatchSaves.AUTOSAVE, &"slot1", &"slot2", &"slot3"]
	for id: StringName in ids:
		mc.tick_once()
		ticks.append(mc.tick())
		assert_int(MatchSaves.write(mc, id)).is_equal(OK)
	for k: int in ids.size():
		var info: Dictionary = MatchSaves.probe(ids[k], Ai16Kit.content())
		assert_int(info["state"]).is_equal(MatchSaves.State.OK)
		assert_int(info["tick"]).is_equal(ticks[k])
		assert_str(String(info["map"])).is_equal("tiny_test")
		assert_int(MatchSaves.trial(ids[k], Ai16Kit.content())).is_equal(MatchSaves.State.OK)
		var other: MatchController = auto_free(MatchController.new()) as MatchController
		assert_bool(other.load_file(MatchSaves.path(ids[k]), Ai16Kit.content()).ok).is_true()
		assert_int(other.tick()).is_equal(ticks[k])
	assert_array(MatchSaves.ids()).contains_exactly([&"autosave", &"slot1", &"slot2", &"slot3"])


func test_damaged_and_foreign_and_other_version_files_are_told_apart() -> void:
	var mc: MatchController = _started()
	var good: PackedByteArray = mc.save_bytes()
	_put(&"slot1", good.slice(0, 7))                       # cut short
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.DAMAGED)
	_put(&"slot1", "not a save at all".to_utf8_buffer())
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.DAMAGED)
	_put(&"slot1", good.slice(0, good.size() - 20))        # body cut short
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.DAMAGED)
	var flipped: PackedByteArray = good.duplicate()
	flipped[flipped.size() - 1] = flipped[flipped.size() - 1] ^ 0xFF
	_put(&"slot1", flipped)
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.DAMAGED)
	var other_container: PackedByteArray = good.duplicate()
	other_container.encode_u32(4, MatchSave.FORMAT + 1)
	_put(&"slot1", other_container)
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.INCOMPATIBLE)
	var s: MatchSave = MatchSave.unpack(good)
	var older: PackedByteArray = s.world_bytes.duplicate()
	older.encode_u32(4, SimSerialize.FORMAT - 1)
	_put(&"slot1", MatchSave.pack(s.setup, s.tick, older))
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.INCOMPATIBLE)
	assert_int(MatchSaves.trial(&"slot1", Ai16Kit.content())).is_equal(MatchSaves.State.INCOMPATIBLE)
	var other: MatchController = auto_free(MatchController.new()) as MatchController
	assert_int(other.load_file(MatchSaves.path(&"slot1"), Ai16Kit.content()).error).is_equal(ERR_FILE_UNRECOGNIZED)


func test_continue_takes_the_newest_save_that_loads() -> void:
	var mc: MatchController = _started()
	assert_str(MatchSaves.newest_loadable(Ai16Kit.content())).is_empty()
	_put(&"slot1", "junk".to_utf8_buffer())
	assert_str(MatchSaves.newest_loadable(Ai16Kit.content())).is_empty()
	assert_int(MatchSaves.write(mc, &"slot2")).is_equal(OK)
	assert_str(MatchSaves.newest_loadable(Ai16Kit.content())).is_equal(MatchSaves.path(&"slot2"))
	_put(MatchSaves.QUICK, mc.save_bytes())
	assert_array(MatchSaves.ids()).contains([&"quick"])


func test_the_autosave_stops_once_the_match_is_over() -> void:
	var mc: MatchController = _started()
	var saver: Autosave = auto_free(Autosave.make(mc, 100.0, 30)) as Autosave
	assert_int(saver.interval_ticks).is_equal(3000)
	saver.interval_ticks = 2
	mc.tick_once()
	assert_bool(MatchSaves.has(MatchSaves.AUTOSAVE)).is_false()
	mc.tick_once()
	assert_bool(MatchSaves.has(MatchSaves.AUTOSAVE)).is_true()
	saver._over = true
	assert_bool(saver.save_now()).is_false()
	saver._over = false
	saver._notification(NOTIFICATION_APPLICATION_PAUSED)
	assert_int(MatchSaves.probe(MatchSaves.AUTOSAVE, Ai16Kit.content())["tick"]).is_equal(mc.tick())


## A save with a mission block starts through the mission controller, never as a plain match.
func test_a_mission_save_is_loaded_by_the_mission_controller_from_slots_and_continue() -> void:
	var content: ContentSet = Ai16Kit.content()
	MissionCatalog.dir = "res://test/unit/app/mission/"
	var request: MatchRequest = MissionEntry.request({"mission": "m01_fixture"})
	assert_object(request).is_not_null()
	var mc: MatchController = auto_free(request.make_controller()) as MatchController
	add_child(mc)
	var res: Result = request.open(mc, content)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	for _i: int in 5:
		mc.tick_once()
	for id: StringName in [MatchSaves.AUTOSAVE, &"slot1"]:
		assert_int(MatchSaves.write(mc, id)).is_equal(OK)
		assert_int(_state(id)).is_equal(MatchSaves.State.OK)
		assert_int(MatchSaves.trial(id, content)).is_equal(MatchSaves.State.OK)
		var load_it: MatchRequest = MatchRequest.saved(MatchSaves.path(id))
		var other: MatchController = auto_free(load_it.make_controller()) as MatchController
		assert_bool(other is MissionMatchController).is_true()
		add_child(other)
		assert_bool(load_it.open(other, content).ok).is_true()
		assert_int(other.tick()).is_equal(mc.tick())
	var newest: MatchRequest = MatchRequest.saved(MatchSaves.newest_loadable(content))
	assert_bool((auto_free(newest.make_controller()) as MatchController) is MissionMatchController).is_true()
	var saved: MatchSave = MatchSave.unpack(mc.save_bytes())
	saved.mission["id"] = "not_a_mission"
	_put(&"slot2", MatchSave.pack(saved.setup, saved.tick, saved.world_bytes, saved.mission))
	assert_int(_state(&"slot2")).is_equal(MatchSaves.State.INCOMPATIBLE)
	saved = MatchSave.unpack(mc.save_bytes())
	saved.mission["hash"] = "another"
	_put(&"slot2", MatchSave.pack(saved.setup, saved.tick, saved.world_bytes, saved.mission))
	assert_int(_state(&"slot2")).is_equal(MatchSaves.State.INCOMPATIBLE)
	assert_str(str(MatchSaves.probe(&"slot2", content).get("reason", ""))).is_equal("ui.save.mission_changed")
	assert_int(MatchSaves.trial(&"slot2", content)).is_equal(MatchSaves.State.INCOMPATIBLE)
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR


func test_a_slot_that_is_missing_or_damaged_is_read_from_what_is_left_beside_it() -> void:
	var mc: MatchController = _started()
	var good: PackedByteArray = mc.save_bytes()
	var tick: int = mc.tick()
	for suffix: String in [SafeFile.TMP_SUFFIX, SafeFile.BAK_SUFFIX]:
		AppSavesBox.wipe()
		_put(&"slot1", good)
		assert_int(DirAccess.rename_absolute(MatchSaves.path(&"slot1"), MatchSaves.path(&"slot1") + suffix)).is_equal(OK)
		assert_bool(MatchSaves.has(&"slot1")).is_true()
		assert_int(_state(&"slot1")).is_equal(MatchSaves.State.OK)
		assert_bool(MatchSaves.probe(&"slot1", Ai16Kit.content()).has("reason")).is_false()   # nothing was lost
		assert_int(MatchSaves.trial(&"slot1", Ai16Kit.content())).is_equal(MatchSaves.State.OK)
		var other: MatchController = auto_free(MatchController.new()) as MatchController
		assert_bool(other.load_file(MatchSaves.newest_loadable(Ai16Kit.content()), Ai16Kit.content()).ok).is_true()
		assert_int(other.tick()).is_equal(tick)
	_put(&"slot1", good)
	mc.tick_once()
	assert_int(MatchSaves.write(mc, &"slot1")).is_equal(OK)            # leaves a .bak of the earlier one
	var cut: FileAccess = FileAccess.open(MatchSaves.path(&"slot1"), FileAccess.WRITE)
	var _w: bool = cut.store_buffer(good.slice(0, good.size() - 20))
	cut.close()
	assert_int(_state(&"slot1")).is_equal(MatchSaves.State.OK)
	var info: Dictionary = MatchSaves.probe(&"slot1", Ai16Kit.content())
	assert_int(info["tick"]).is_equal(tick)
	assert_str(String(info["reason"])).is_equal("ui.save.older_copy")
	assert_bool(MatchSaves.older_copy(MatchSaves.newest_loadable(Ai16Kit.content()))).is_true()


func test_continue_takes_the_newest_save() -> void:
	var mc: MatchController = _started()
	for id: StringName in [&"slot2", &"slot1", &"slot3", &"slot1"]:
		mc.tick_once()
		assert_int(MatchSaves.write(mc, id)).is_equal(OK)
		assert_str(MatchSaves.newest_loadable(Ai16Kit.content())).is_equal(MatchSaves.path(id))
		OS.delay_msec(1100)                                            # file times are whole seconds
