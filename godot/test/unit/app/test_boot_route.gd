extends GdUnitTestSuite
## APP-01: BootRoute (06 s8 flowchart): start gate on web without activation, age prompt on a first run, Mission 1.

const DIR: String = "user://test_boot_route_campaign"


func after_test() -> void:
	for f: String in DirAccess.get_files_at(DIR):
		var _e: Error = DirAccess.remove_absolute(DIR.path_join(f))
	var _d: Error = DirAccess.remove_absolute(DIR)


func test_after_boot_matrix() -> void:
	assert_that(BootRoute.after_boot(true, false, true)).is_equal(ScreenId.START_GATE)
	assert_that(BootRoute.after_boot(true, false, false)).is_equal(ScreenId.START_GATE)
	assert_that(BootRoute.after_boot(true, true, true)).is_equal(ScreenId.AGE_GATE)
	assert_that(BootRoute.after_boot(true, true, false)).is_equal(ScreenId.MAIN_MENU)
	assert_that(BootRoute.after_boot(false, false, true)).is_equal(ScreenId.AGE_GATE)
	assert_that(BootRoute.after_boot(false, false, false)).is_equal(ScreenId.MAIN_MENU)


func test_after_start_gate_and_age() -> void:
	assert_that(BootRoute.after_start_gate(true)).is_equal(ScreenId.AGE_GATE)
	assert_that(BootRoute.after_start_gate(false)).is_equal(ScreenId.MAIN_MENU)
	assert_that(BootRoute.after_age(&"m01_first_light")).is_equal(ScreenId.LOADING)
	assert_that(BootRoute.after_age(&"")).is_equal(ScreenId.MAIN_MENU)


func test_every_route_is_an_allowed_flow_edge() -> void:
	for target: StringName in [ScreenId.START_GATE, ScreenId.AGE_GATE, ScreenId.MAIN_MENU]:
		assert_bool(ScreenId.targets(ScreenId.BOOT).has(target)).is_true()
	assert_bool(ScreenId.targets(ScreenId.AGE_GATE).has(ScreenId.LOADING)).is_true()
	assert_bool(ScreenId.targets(ScreenId.AGE_GATE).has(ScreenId.MAIN_MENU)).is_true()


func test_mission_one_is_absent_until_a_file_exists() -> void:
	assert_that(BootRoute.mission_one(DIR)).is_equal(&"")   # no directory
	var _m: Error = DirAccess.make_dir_recursive_absolute(DIR)
	assert_that(BootRoute.mission_one(DIR)).is_equal(&"")
	for name: String in ["m02_second.json", "m01_b_late.json", "m01_a_first.json", "notes.txt"]:
		var f: FileAccess = FileAccess.open(DIR.path_join(name), FileAccess.WRITE)
		f.store_string("{}")
		f.close()
	assert_that(BootRoute.mission_one(DIR)).is_equal(&"m01_a_first")
	assert_that(BootRoute.mission_args(&"m01_a_first")).is_equal({"mission": "m01_a_first", "mode": "campaign", "first_run": true})


func test_shipped_campaign_dir_has_no_mission_yet() -> void:
	# GD-30 authors the missions; until then first run falls through to the menu (the age prompt still shows).
	var present: StringName = BootRoute.mission_one()
	assert_bool(present == &"" or String(present).begins_with(BootRoute.MISSION_ONE_PREFIX)).is_true()
