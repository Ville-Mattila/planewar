extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-03: a fixture mission through the real `MissionMatchController` (a `MatchController`), headless: won, failed, saved and
## loaded; the trainer rules of GD-30 (kept across a load, never taking the player out of another unit) and MATCH_END.

const DIR: String = "res://test/unit/app/mission/"
const HZ: int = 30

var _content: ContentSet = null
var _made: Array[MatchController] = []


func before_test() -> void:
	MissionCatalog.dir = DIR
	_content = Ai16Kit.content()


func after_test() -> void:
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR
	for mc: MatchController in _made:
		mc.free()
	_made.clear()
	App.offline_match = false


func _controller() -> MissionMatchController:
	var mc: MissionMatchController = MissionMatchController.new()
	_made.append(mc)
	add_child(mc)
	remove_child(mc)   # ticked by hand
	return mc


func _start(id: StringName = &"m1") -> MissionMatchController:
	var mc: MissionMatchController = _controller()
	mc.mission = MissionSession.open(id)
	var res: Result = mc.start(MissionSetup.build(mc.mission.def), _content, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	return mc


func _run(mc: MatchController, n: int) -> void:
	for _i: int in n:
		mc.tick_once()


func _entity(mc: MissionMatchController, i: int) -> int:
	return mc.mission.spawner.entity_id(i)


func _kill(mc: MatchController, id: int) -> void:
	var _r: CommandResult = mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0))
	mc.tick_once()


func _status(mc: MissionMatchController, i: int) -> int:
	return mc.mission.runtime.objective_states()[i].status


func test_the_screen_ids_name_the_files() -> void:
	assert_str(String(MissionCatalog.stem_of(&"m1"))).is_equal("m01_fixture")
	assert_str(String(MissionCatalog.stem_of(&"m01_fixture"))).is_equal("m01_fixture")
	assert_str(String(MissionCatalog.screen_id(&"m01_fixture"))).is_equal("m1")
	assert_str(String(MissionCatalog.stem_of(&"m7"))).is_empty()
	assert_array(Array(MissionCatalog.assist_options(&"m1"))).is_equal(["economy"])   # "pilot" is hidden
	assert_object(MissionSession.open(&"m7")).is_null()
	var setup: MatchSetup = MissionSetup.build(MissionCatalog.load_def(&"m2"))
	assert_int(setup.slot_of(0).kind).is_equal(PlayerTable.KIND_HUMAN)
	assert_int(setup.slot_of(1).team).is_equal(1)
	assert_str(String(setup.slot_of(1).difficulty)).is_empty()   # no bots row, no commander


func test_a_mission_is_won_through_the_match_controller() -> void:
	var mc: MissionMatchController = _start()
	mc.tick_once()
	var dart: int = _entity(mc, 1)
	_run(mc, 2)
	assert_int(mc.possessed_id).is_equal(dart)   # the trainer, before the first step
	assert_int(mc.release().code).is_equal(CommandResult.Code.ACCEPTED)
	_run(mc, 2)
	assert_int(_status(mc, 0)).is_equal(ObjectiveState.Status.DONE)
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.RUNNING)
	mc.mission.runtime.on_camera_tier(&"commander")
	_run(mc, 1)
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.WON)
	var summary: Dictionary = MissionOutcome.summary(mc.mission)
	assert_bool(summary["won"]).is_true()
	assert_str(summary["medal"]).is_equal("bronze")   # the optional landing is not done
	var rows: Array = summary["objectives"]
	assert_int(rows.size()).is_equal(3)


func test_a_mission_is_failed_when_the_core_dies() -> void:
	var mc: MissionMatchController = _start()
	_run(mc, 3)
	_kill(mc, _entity(mc, 0))
	_run(mc, 2)
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.LOST)
	var summary: Dictionary = MissionOutcome.summary(mc.mission)
	assert_bool(summary["won"]).is_false()
	assert_str(summary["lost_by"]).is_equal(tr(&"ui.mission.fail.core_lost"))
	assert_str(summary["medal"]).is_empty()


func test_the_sim_match_end_ends_a_mission_the_runtime_did_not() -> void:
	var mc: MissionMatchController = _start(&"m2")
	_run(mc, 3)
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.RUNNING)
	_kill(mc, _entity(mc, 1))
	_run(mc, 2)
	assert_int(mc.mission.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.WON)
	assert_str(MissionOutcome.summary(mc.mission)["lost_by"]).is_empty()
	var lost: MissionMatchController = _start(&"m2")
	_run(lost, 3)
	_kill(lost, _entity(lost, 0))
	_run(lost, 2)
	assert_int(lost.mission.result()).is_equal(MissionRuntime.Result.LOST)
	assert_str(MissionOutcome.summary(lost.mission)["lost_by"]).is_equal(tr(&"ui.mission.fail.match_end"))


func test_save_and_load_keep_the_mission_and_the_prompter_and_run_on_equal() -> void:
	var a: MissionMatchController = _start()
	_run(a, 4)
	a.mission.prompter.advance(50.0)
	assert_int(a.release().code).is_equal(CommandResult.Code.ACCEPTED)
	_run(a, 3)
	var bytes: PackedByteArray = a.save_bytes()
	var b: MissionMatchController = _controller()
	var res: Result = b.load_bytes(bytes, _content)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	assert_int(b.tick()).is_equal(a.tick())
	assert_int(_status(b, 0)).is_equal(ObjectiveState.Status.DONE)
	assert_bool(b.save_bytes() == bytes).is_true()
	assert_int(b.mission.prompter.level()).is_equal(a.mission.prompter.level())
	assert_str(String(b.mission.prompter.current().id)).is_equal(String(a.mission.prompter.current().id))
	_run(a, 60)
	_run(b, 60)
	assert_bool(b.world().serialize() == a.world().serialize()).is_true()
	assert_bool(b.mission.runtime.serialize() == a.mission.runtime.serialize()).is_true()
	b.mission.runtime.on_camera_tier(&"commander")
	_run(b, 1)
	assert_int(b.mission.result()).is_equal(MissionRuntime.Result.WON)


func test_a_load_binds_the_bot_script_and_registers_the_units() -> void:
	var a: MissionMatchController = _start(&"m3")
	_run(a, 30)
	var turret: int = _entity(a, 2)
	var b: MissionMatchController = _controller()
	var res: Result = b.load_bytes(a.save_bytes(), _content)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	assert_bool((b.ai().bot_brain() as CommanderBrain).director.has_scripts()).is_true()
	assert_bool(b.ai().register(turret, 0)).is_false()   # already registered: the turret has its brain again
	for m: MissionMatchController in [a, b]:
		var _k: CommandResult = m.world().apply_command(CommandPayload.debug_set(0, turret, CommandPayload.SET_KILL, 0.0))
	_run(a, 90)
	_run(b, 90)
	assert_bool(b.world().serialize() == a.world().serialize()).is_true()


func test_a_load_does_not_pull_the_player_out_of_the_turret() -> void:
	var a: MissionMatchController = _start()
	_run(a, 4)
	var turret: int = _entity(a, 2)
	var _r: CommandResult = a.release()
	_run(a, 2)
	assert_int(a.possess(turret).code).is_equal(CommandResult.Code.ACCEPTED)
	_run(a, 2)
	var b: MissionMatchController = _controller()
	assert_bool(b.load_bytes(a.save_bytes(), _content).ok).is_true()
	_run(b, 40)
	assert_int(b.possessed_id).is_equal(turret)
	assert_int(b.mission.offer_id).is_equal(0)


func test_a_replaced_trainer_is_offered_to_a_player_who_flies_something_else() -> void:
	var mc: MissionMatchController = _start()
	_run(mc, 4)
	var first: int = _entity(mc, 1)
	var turret: int = _entity(mc, 2)
	var _r: CommandResult = mc.release()
	_run(mc, 2)
	assert_int(mc.possess(turret).code).is_equal(CommandResult.Code.ACCEPTED)
	_run(mc, 2)
	_kill(mc, first)
	_run(mc, 3 * HZ)
	var fresh: int = _entity(mc, 1)
	assert_int(fresh).is_not_equal(first)
	assert_int(mc.possessed_id).is_equal(turret)
	assert_int(mc.mission.offer_id).is_equal(fresh)
	assert_bool(mc.mission.take_offer(mc)).is_true()
	_run(mc, 2)
	assert_int(mc.possessed_id).is_equal(fresh)
	assert_int(mc.mission.offer_id).is_equal(0)


func test_a_crashed_trainer_is_possessed_again() -> void:
	var mc: MissionMatchController = _start()
	_run(mc, 4)
	var first: int = _entity(mc, 1)
	assert_int(mc.possessed_id).is_equal(first)
	_kill(mc, first)
	_run(mc, 3 * HZ)
	assert_int(mc.possessed_id).is_equal(_entity(mc, 1))
	assert_int(mc.possessed_id).is_not_equal(first)


func test_an_old_match_controller_refuses_nothing_new_and_a_foreign_block_is_refused() -> void:
	var a: MissionMatchController = _start()
	_run(a, 3)
	var s: MatchSave = MatchSave.unpack(a.save_bytes())
	s.mission["spawner"] = {}
	var b: MissionMatchController = _controller()
	var bad: Result = b.load_bytes(MatchSave.pack(s.setup, s.tick, s.world_bytes, s.mission), _content)
	assert_bool(bad.ok).is_false()
	s.mission["id"] = "m77_nothing"
	assert_bool(_controller().load_bytes(MatchSave.pack(s.setup, s.tick, s.world_bytes, s.mission), _content).ok).is_false()


func test_the_medals_follow_optionals_par_and_assist() -> void:
	var req: ObjectiveState = ObjectiveState.new()
	req.status = ObjectiveState.Status.DONE
	var opt: ObjectiveState = ObjectiveState.new()
	opt.optional = true
	var states: Array[ObjectiveState] = [req, opt]
	assert_str(String(MissionOutcome.medal(states, false, 10.0, 60.0, false))).is_empty()
	assert_str(String(MissionOutcome.medal(states, true, 10.0, 60.0, false))).is_equal("bronze")
	opt.status = ObjectiveState.Status.DONE
	assert_str(String(MissionOutcome.medal(states, true, 10.0, 60.0, false))).is_equal("gold")
	assert_str(String(MissionOutcome.medal(states, true, 61.0, 60.0, false))).is_equal("silver")
	assert_str(String(MissionOutcome.medal(states, true, 10.0, 0.0, true))).is_equal("silver")


func test_a_progress_write_that_fails_keeps_the_medals() -> void:
	CampaignProgress.path = "user://test_app03_progress_safe.cfg"
	var files: PackedStringArray = [CampaignProgress.path, CampaignProgress.path + SafeFile.BAK_SUFFIX]
	for p: String in files:
		var _r: Error = DirAccess.remove_absolute(p)
	assert_int(CampaignProgress.record(&"m01_fixture", &"silver")).is_equal(OK)
	SafeFile.store = func(_f: FileAccess, _b: PackedByteArray) -> bool: return false   # a full disk
	assert_int(CampaignProgress.record(&"m01_fixture", &"gold")).is_not_equal(OK)
	SafeFile.store = Callable()
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("silver")
	assert_int(DirAccess.rename_absolute(files[0], files[1])).is_equal(OK)         # killed between the renames
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("silver")
	for p: String in files:
		var _r: Error = DirAccess.remove_absolute(p)
	CampaignProgress.path = CampaignProgress.DEFAULT_PATH


func test_progress_keeps_the_best_medal() -> void:
	CampaignProgress.path = "user://test_app03_progress.cfg"
	var _r: Error = DirAccess.remove_absolute(CampaignProgress.path)
	assert_bool(CampaignProgress.is_complete(&"m01_fixture")).is_false()
	var _a: Error = CampaignProgress.record(&"m01_fixture", &"silver")
	_a = CampaignProgress.record(&"m01_fixture", &"bronze")
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("silver")
	_a = CampaignProgress.record(&"m01_fixture", &"gold")
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("gold")
	var list: Array = MissionEntry.campaign_args(PackedStringArray(["m1", "m2"]))["missions"]
	var first: Dictionary = list[0]
	var second: Dictionary = list[1]
	assert_bool(first["complete"]).is_true()
	assert_bool(second["complete"]).is_false()
	_r = DirAccess.remove_absolute(CampaignProgress.path)
	CampaignProgress.path = CampaignProgress.DEFAULT_PATH
