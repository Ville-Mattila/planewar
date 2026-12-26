extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-01: boot.tscn end to end (headless): boots to the main menu, logs the web smoke marker once on entering it,
## and the cold boot to the menu stays inside the 10 s PC-mid budget (01 s8.2).

const PATH: String = "user://test_boot_root.cfg"
const SETTINGS: String = "user://test_boot_root_settings.cfg"
const BUDGET_MS: int = 10000

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	AppSavesBox.open("boot_root")
	_app_settings = App.settings


func after_test() -> void:
	App.settings = _app_settings
	Engine.time_scale = 1.0
	Engine.max_fps = 0
	var _e: Error = DirAccess.remove_absolute(PATH)
	var _s: Error = DirAccess.remove_absolute(SETTINGS)
	AppSavesBox.close()


func _root(first_run: bool) -> BootRoot:
	if not first_run:
		var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	var root: BootRoot = auto_free(BootRoot.new()) as BootRoot
	root.auto_run = false
	add_child(root)
	root.boot.prefs = BootPrefs.new(PATH)
	root.boot.benchmark_enabled = false
	root.boot.settings_path = SETTINGS
	return root


func test_boot_scene_loads_with_the_launcher_script() -> void:
	var scene: PackedScene = load("res://scenes/app/boot.tscn") as PackedScene
	var n: Node = auto_free(scene.instantiate()) as Node
	assert_object(n).is_instanceof(BootLauncher)


func test_cold_boot_reaches_the_main_menu_with_one_marker_inside_the_budget() -> void:
	var t0: int = Time.get_ticks_msec()
	var root: BootRoot = _root(false)
	var lines: Array[String] = []
	root.marker_sink = func(line: String) -> void: lines.append(line)
	await root.boot.run(root)
	var ms: int = Time.get_ticks_msec() - t0
	assert_that(root.flow.current_id).is_equal(ScreenId.MAIN_MENU)
	assert_array(lines).is_equal([BootFlow.MENU_MARKER])
	assert_int(ms).is_less(BUDGET_MS)
	print("APP-01 boot to main menu (headless, benchmark off): %d ms" % ms)


func test_first_run_stops_at_the_age_prompt_without_a_marker() -> void:
	var root: BootRoot = _root(true)
	var lines: Array[String] = []
	root.marker_sink = func(line: String) -> void: lines.append(line)
	await root.boot.run(root)
	assert_that(root.flow.current_id).is_equal(ScreenId.AGE_GATE)
	assert_array(lines).is_empty()


func test_boot_screen_is_shown_first_and_follows_progress() -> void:
	var root: BootRoot = _root(false)
	assert_that(root.flow.current_id).is_equal(ScreenId.BOOT)
	root._on_progress(BootFlow.LOADING_MAP_PACK, 0.25)
	assert_str((root.flow.current as BootScreen).status_text()).is_equal(tr(&"ui.boot.state.loading_map_pack"))
