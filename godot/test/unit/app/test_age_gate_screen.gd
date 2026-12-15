extends GdUnitTestSuite
## APP-01: AgeGateScreen (06 s8 ENTRY / CONFIRM, 06 s9.5 age prompt) and the boot / start gate screens.

const PATH: String = "user://test_age_gate.cfg"
var _gate: AgeGateScreen


func before_test() -> void:
	_gate = auto_free(AgeGateScreen.new()) as AgeGateScreen
	_gate.settings_path = PATH
	_gate.now_year = 2026
	add_child(_gate)


func after_test() -> void:
	var _e: Error = DirAccess.remove_absolute(PATH)
	var _l: String = LocaleSelect.apply("en")


func test_starts_unselected_and_the_year_moves_entry_to_confirm() -> void:
	assert_int(_gate.state).is_equal(AgeGateScreen.State.ENTRY)
	assert_str(_gate.year_field().text).is_empty()
	assert_bool(_gate.confirm_button().disabled).is_true()
	assert_bool(_gate.confirm()).is_false()
	_gate.set_year_text("20")
	assert_int(_gate.state).is_equal(AgeGateScreen.State.ENTRY)
	_gate.set_year_text("2012")
	assert_int(_gate.state).is_equal(AgeGateScreen.State.CONFIRM)
	assert_bool(_gate.confirm_button().disabled).is_false()
	_gate.set_year_text("201")
	assert_bool(_gate.confirm_button().disabled).is_true()


func test_confirm_emits_only_the_band_and_the_locale() -> void:
	var got: Array = []
	var _c: int = _gate.confirmed.connect(func(b: StringName, l: String) -> void: got.append(b); got.append(l))
	_gate.set_year_text("2012")
	assert_bool(_gate.confirm()).is_true()
	assert_that(got[0]).is_equal(&"13_15")
	assert_str(str(got[1])).is_equal(TranslationServer.get_locale())


func test_language_choice_switches_the_locale_and_persists_it() -> void:
	assert_int(_gate.choose_language(&"fi")).is_equal(OK)
	assert_str(TranslationServer.get_locale()).is_equal("fi")
	assert_str(LocaleSelect.saved_override(PATH)).is_equal("fi")
	assert_int(_gate.choose_language(&"en")).is_equal(OK)
	assert_str(TranslationServer.get_locale()).is_equal("en")


func test_blocked_storage_still_switches_the_language_for_the_session() -> void:
	Saves.simulate_unavailable = true
	assert_int(_gate.choose_language(&"fi")).is_equal(ERR_UNAVAILABLE)
	Saves.simulate_unavailable = false
	assert_str(TranslationServer.get_locale()).is_equal("fi")


func test_initial_focus_is_the_year_field_and_language_buttons_exist() -> void:
	assert_object(_gate.initial_focus()).is_same(_gate.year_field())
	assert_object(_gate.language_button(&"fi")).is_not_null()
	assert_object(_gate.language_button(&"en")).is_not_null()


func test_boot_screen_shows_each_state_and_the_storage_banner() -> void:
	var b: BootScreen = auto_free(BootScreen.new()) as BootScreen
	add_child(b)
	b.show_state(BootFlow.PREWARM, 0.5)
	assert_str(b.status_text()).is_equal(tr(&"ui.boot.state.prewarm"))
	assert_float(b._bar.value).is_equal(0.5)
	b.show_state(BootFlow.WARN_STORAGE, 1.0)
	assert_str(b.banner_text()).is_equal(tr(&"ui.boot.state.warn_storage"))
	assert_that(b.state).is_equal(BootFlow.PREWARM)   # the warning is a banner, not a state change
	b.show_state(BootFlow.ERROR_NO_WEBGL2, 1.0)
	assert_str(b.status_text()).is_equal(tr(&"ui.boot.state.error_no_webgl2"))


func test_start_gate_focuses_the_tap_button() -> void:
	var g: StartGateScreen = auto_free(StartGateScreen.new()) as StartGateScreen
	add_child(g)
	assert_object(g.initial_focus()).is_instanceof(Button)
