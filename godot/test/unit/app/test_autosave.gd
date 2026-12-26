extends GdUnitTestSuite
## UX-42 (06 s8, ADR-10): the autosave stops by itself once there is no game left to continue, and a campaign player
## who is knocked out is not made a spectator.

const MISSIONS: String = "res://test/unit/app/mission/"

var DIR: String = "user://test_autosave_%d" % OS.get_process_id()
var _scale: float = 1.0


func before_test() -> void:
	_scale = Engine.time_scale
	MatchSaves.dir = DIR


func after_test() -> void:
	_wipe()
	var _d: Error = DirAccess.remove_absolute(DIR)
	MatchSaves.dir = MatchSaves.DEFAULT_DIR
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR
	Engine.time_scale = _scale
	App.offline_match = false


func _wipe() -> void:
	for f: String in DirAccess.get_files_at(DIR):
		var _r: Error = DirAccess.remove_absolute(DIR.path_join(f))


func _match(setup: MatchSetup) -> MatchController:
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	add_child(mc)
	assert_bool(mc.start(setup, Ai16Kit.content(), true).ok).is_true()
	mc.tick_once()
	return mc


func _kill_team(mc: MatchController, team: int) -> void:
	var v: SimView = mc.world().view()
	for id: int in v.structures():
		if v.team(id) == team:
			var _c: CommandResult = mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))


## An autosave every 2 ticks: it writes, `end` happens, and from then on the slot stays absent.
func _stops_after(mc: MatchController, end: Callable) -> void:
	var saver: Autosave = auto_free(Autosave.make(mc, 1.0, 30)) as Autosave
	saver.interval_ticks = 2
	for _i: int in 6:
		mc.tick_once()
	assert_bool(MatchSaves.has(MatchSaves.AUTOSAVE)).is_true()
	end.call()
	for _i: int in 30:
		mc.tick_once()
	_wipe()
	for _i: int in 10:
		mc.tick_once()
	assert_bool(MatchSaves.has(MatchSaves.AUTOSAVE)).is_false()
	assert_bool(saver.save_now()).is_false()


func test_it_stops_at_the_end_of_the_match() -> void:
	var mc: MatchController = _match(AppOnlineRig.setup_tiny())
	_stops_after(mc, _kill_team.bind(mc, 1))
	assert_bool(mc.world().view().team_state(0).eliminated).is_false()


func test_it_stops_once_the_local_team_is_out() -> void:
	var mc: MatchController = _match(AppOnlineRig.setup_three())
	_stops_after(mc, _kill_team.bind(mc, 0))


func _mission() -> MissionMatchController:
	MissionCatalog.dir = MISSIONS
	var request: MatchRequest = MissionEntry.request({"mission": "m01_fixture"})
	request.debug_commands = true
	var mc: MissionMatchController = auto_free(request.make_controller()) as MissionMatchController
	add_child(mc)
	var res: Result = request.open(mc, Ai16Kit.content())
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	mc.tick_once()
	return mc


func test_it_stops_once_a_mission_is_decided() -> void:
	var mc: MissionMatchController = _mission()
	_stops_after(mc, func() -> void:
		var _r: CommandResult = mc.release()
		for _i: int in 5:
			mc.tick_once()
		mc.mission.runtime.on_camera_tier(&"commander"))
	assert_int(mc.mission.result()).is_not_equal(MissionRuntime.Result.RUNNING)


func test_a_knocked_out_campaign_player_is_not_made_a_spectator() -> void:
	var mc: MissionMatchController = _mission()
	_kill_team(mc, 0)
	for _i: int in 30:
		mc.tick_once()
	assert_bool(mc.view().team_state(0).eliminated).is_true()
	assert_bool(SpectatorHost.should_spectate(mc)).is_false()
