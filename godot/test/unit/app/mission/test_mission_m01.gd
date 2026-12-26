extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## GD-30: the shipped `m01_landfall` from the campaign screen through the real `BootRoot` screens and
## `MissionMatchController`: the trainer is possessed and the first prompt shows.

const PATH: String = "user://test_mission_m01.cfg"
const SETTINGS: String = "user://test_mission_m01_settings.cfg"
const PROGRESS: String = "user://test_mission_m01_progress.cfg"
const FRAMES_MAX: int = 3000

var _root: BootRoot
var _fps: int = 0
var _scale: float = 1.0


func before_test() -> void:
	AppSavesBox.open("m01")
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR
	CampaignProgress.path = PROGRESS
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	var _r: Error = DirAccess.remove_absolute(PROGRESS)
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	var _m: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))


func after_test() -> void:
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false
	CampaignProgress.path = CampaignProgress.DEFAULT_PATH
	for p: String in [PATH, SETTINGS, PROGRESS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


func _screen() -> Control:
	var host: ScreenHost = _root.flow.current as ScreenHost
	return host.inner if host != null else _root.flow.current


func _until(cond: Callable) -> bool:
	for _i: int in FRAMES_MAX:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


func _controller() -> MissionMatchController:
	return _root.match_flow.host.controller as MissionMatchController


func test_mission_1_starts_from_the_campaign_screen_with_the_trainer_flown_and_the_first_prompt() -> void:
	var _a: bool = ScreenRoutes.on_menu_item(_root.flow, _root.boot, MenuModel.CAMPAIGN)
	(_screen() as CampaignScreen).mission_chosen.emit(&"m1")
	(_screen() as BriefingScreen).launch_requested.emit(&"m1")
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	assert_bool(await _until(func() -> bool: return _controller().possessed_id != 0)).is_true()
	var mc: MissionMatchController = _controller()
	assert_str(String(mc.mission.def.id)).is_equal("m01_landfall")
	assert_int(mc.possessed_id).is_equal(mc.mission.trainer_entity(mc.view()))
	assert_str(String(mc.mission.prompter.current().id)).is_equal("take_off")
	assert_str(_root.match_flow.host.mission_ui.prompt_view.text()).is_not_empty()
	assert_int(mc.mission.result()).is_equal(MissionRuntime.Result.RUNNING)
