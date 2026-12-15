extends GdUnitTestSuite
## APP-01: BootPrefs (first-run flag, age band, TA-31 quality keys) through Saves, incl. blocked storage.

const PATH: String = "user://test_boot_prefs.cfg"


func after_test() -> void:
	Saves.simulate_unavailable = false
	var _e: Error = DirAccess.remove_absolute(PATH)


func test_fresh_install_is_a_first_run_and_completing_the_intro_persists() -> void:
	var p: BootPrefs = BootPrefs.new(PATH)
	assert_bool(p.load_file()).is_true()
	assert_bool(p.is_first_run()).is_true()
	assert_int(p.complete_intro(&"18_plus")).is_equal(OK)
	var q: BootPrefs = BootPrefs.new(PATH)
	var _l: bool = q.load_file()
	assert_bool(q.is_first_run()).is_false()
	assert_that(q.age_band()).is_equal(&"18_plus")


func test_quality_keys_round_trip_as_apply_prefs_reads_them() -> void:
	var p: BootPrefs = BootPrefs.new(PATH)
	var _l: bool = p.load_file()
	assert_dict(p.quality_prefs()).is_empty()
	assert_int(p.set_quality_prefs({"quality_tier": "auto", "quality_auto_tier": "medium", "other": 1})).is_equal(OK)
	var q: BootPrefs = BootPrefs.new(PATH)
	var _l2: bool = q.load_file()
	assert_dict(q.quality_prefs()).is_equal({"quality_tier": "auto", "quality_auto_tier": "medium"})


func test_blocked_storage_keeps_session_values_and_flags_the_warning() -> void:
	Saves.simulate_unavailable = true
	var p: BootPrefs = BootPrefs.new(PATH)
	assert_bool(p.load_file()).is_false()
	assert_bool(p.storage_ok).is_false()
	assert_bool(p.is_first_run()).is_true()
	assert_int(p.complete_intro(&"13_15")).is_equal(ERR_UNAVAILABLE)
	assert_bool(p.is_first_run()).is_false()   # in memory for this session
	assert_that(p.age_band()).is_equal(&"13_15")


func test_default_path_is_the_shared_settings_file() -> void:
	assert_str(BootPrefs.new().path).is_equal(Fmt.param_str("settings_path"))
