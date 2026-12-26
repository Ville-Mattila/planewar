extends GdUnitTestSuite
## UX-28 SettingsStore: defaults, validation, persistence on every change, ranked locks, preference snapshot.

const TMP: String = "user://test_settings_store/settings.cfg"


func after_test() -> void:
	if FileAccess.file_exists(TMP):
		var _e: Error = DirAccess.remove_absolute(TMP)


func _store() -> SettingsStore:
	return SettingsStore.new(TMP)


func test_every_s8_tab_has_settings_or_is_account_or_about() -> void:
	var tabs: Array[StringName] = SettingsDefs.tabs()
	assert_array(tabs).contains_exactly([&"gameplay", &"controls", &"touch", &"camera", &"graphics", &"audio",
		&"accessibility", &"language", &"account", &"about"])
	for t: StringName in tabs:
		if t != &"account" and t != &"about":
			assert_array(SettingsDefs.keys_of(t)).is_not_empty()


func test_defaults_are_valid_for_their_own_entry() -> void:
	for k: StringName in SettingsDefs.all_keys():
		if SettingsDefs.settable(k):
			assert_bool(SettingsDefs.coerce(k, SettingsDefs.default_of(k)) == SettingsDefs.default_of(k)).is_true()


func test_every_setting_of_every_kind_persists_and_reloads() -> void:
	var s: SettingsStore = _store()
	var wrote: Dictionary = {}
	for k: StringName in SettingsDefs.all_keys():
		if not SettingsDefs.settable(k):
			continue
		var v: Variant = null
		match SettingsDefs.kind(k):
			SettingsDefs.KIND_BOOL:
				v = not s.get_bool(k)
			SettingsDefs.KIND_CHOICE:
				var o: PackedStringArray = SettingsDefs.options_of(k)
				v = o[o.size() - 1]
			SettingsDefs.KIND_RANGE:
				v = SettingsDefs.range_of(k).y
			SettingsDefs.KIND_LAYOUT:
				v = TouchLayout.with_mirror(TouchLayout.with_scale(TouchLayout.default_layout(), &"fire", 1.25), true)
		assert_bool(s.set_value(k, v)).is_true()
		wrote[k] = SettingsDefs.coerce(k, v)
	assert_int(s.state).is_equal(SettingsStore.State.APPLIED)
	var again: SettingsStore = _store()
	assert_int(again.load_file()).is_equal(OK)
	for k: StringName in wrote:
		assert_bool(again.get_value(k) == wrote[k]).override_failure_message("key " + String(k)).is_true()
	assert_int(again.updated_at).is_equal(s.updated_at)
	assert_int(again.state).is_equal(SettingsStore.State.CLEAN)


func test_missing_file_keeps_defaults() -> void:
	var s: SettingsStore = _store()
	assert_int(s.load_file()).is_equal(ERR_FILE_NOT_FOUND)
	assert_float(s.get_float(&"fov")).is_equal(70.0)


func test_values_are_validated() -> void:
	var s: SettingsStore = _store()
	assert_bool(s.set_value(&"fov", 500.0)).is_true()
	assert_float(s.get_float(&"fov")).is_equal(90.0)
	assert_bool(s.set_value(&"vol_music", 0.333)).is_true()
	assert_float(s.get_float(&"vol_music")).is_equal_approx(0.35, 0.001)
	assert_bool(s.set_value(&"steer", "nonsense")).is_true()
	assert_str(s.get_str(&"steer")).is_equal("auto")
	assert_bool(s.set_value(&"invert_pitch", "yes")).is_true()
	assert_bool(s.get_bool(&"invert_pitch")).is_false()
	assert_bool(s.set_value(&"no_such_key", 1)).is_false()
	assert_bool(s.set_value(&"remap", 1)).is_false()


func test_changed_emits_once_and_not_for_an_equal_value() -> void:
	var s: SettingsStore = _store()
	var seen: Array[StringName] = []
	s.changed.connect(func(k: StringName) -> void: seen.append(k))
	assert_bool(s.set_value(&"mono", true)).is_true()
	assert_bool(s.set_value(&"mono", true)).is_true()
	assert_array(seen).contains_exactly([&"mono"])


func test_ranked_locks_refuse_writes_and_give_a_reason() -> void:
	var s: SettingsStore = _store()
	s.ranked = true
	for k: StringName in [&"assist_tier", &"auto_level", &"auto_dock", &"auto_throttle", &"cruise", &"bomb_release",
			&"aim_assist_strength", &"adjutant"]:
		assert_bool(s.is_locked(k)).is_true()
		assert_str(String(s.lock_reason(k))).is_equal("ui.settings.locked_ranked")
		assert_bool(s.set_value(k, SettingsDefs.default_of(k))).is_false()
	assert_bool(s.is_locked(&"fov")).is_false()
	assert_str(String(s.lock_reason(&"fov"))).is_empty()
	assert_bool(s.set_value(&"fov", 80.0)).is_true()
	s.ranked = false
	assert_bool(s.set_value(&"cruise", "on")).is_true()


func test_snapshot_maps_to_the_assist_and_quality_prefs() -> void:
	var s: SettingsStore = _store()
	assert_bool(s.snapshot().has("tier")).is_false()           # auto: the input class default stands
	assert_bool(s.snapshot().has("cruise")).is_false()
	var _a: bool = s.set_value(&"assist_tier", "full")
	var _b: bool = s.set_value(&"cruise", "off")
	var _c: bool = s.set_value(&"auto_level", "on")
	var _d: bool = s.set_value(&"steer", "mouse_aim")
	var _e: bool = s.set_value(&"quality_tier", "high")
	var snap: Dictionary = s.snapshot()
	assert_int(int(snap["tier"])).is_equal(AssistProfile.Tier.FULL)
	assert_bool(bool(snap["cruise"])).is_false()
	assert_bool(bool(snap["auto_level"])).is_true()
	assert_int(int(snap["steer"])).is_equal(AssistProfile.Steer.MOUSE_AIM)
	assert_str(str(snap["quality_tier"])).is_equal("high")
	s.ranked = true
	var locked: Dictionary = s.snapshot()
	assert_bool(locked.has("tier") or locked.has("cruise") or locked.has("auto_level")).is_false()
	assert_bool(locked.has("steer")).is_true()


func test_reset_tab_restores_defaults_and_keeps_locked_keys() -> void:
	var s: SettingsStore = _store()
	var _a: bool = s.set_value(&"cruise", "on")
	var _b: bool = s.set_value(&"invert_pitch", true)
	s.ranked = true
	s.reset_tab(&"gameplay")
	assert_bool(s.get_bool(&"invert_pitch")).is_false()
	assert_str(s.get_str(&"cruise")).is_equal("on")


func test_unavailable_storage_leaves_the_state_dirty() -> void:
	var s: SettingsStore = _store()
	Saves.simulate_unavailable = true
	var _ok: bool = s.set_value(&"mono", true)
	Saves.simulate_unavailable = false
	assert_int(s.state).is_equal(SettingsStore.State.DIRTY)
	assert_bool(s.get_bool(&"mono")).is_true()


func test_a_newer_file_format_is_ignored() -> void:
	var cfg: ConfigFile = ConfigFile.new()
	cfg.set_value("meta", "version", 99)
	cfg.set_value("settings", "mono", true)
	var _d: Result = Saves.try_make_dir(TMP.get_base_dir())
	var _w: Result = Saves.try_write_text(TMP, cfg.encode_to_text())
	var s: SettingsStore = _store()
	assert_int(s.load_file()).is_equal(ERR_FILE_UNRECOGNIZED)
	assert_bool(s.get_bool(&"mono")).is_false()


func test_a_corrupt_file_reports_the_parse_error_and_keeps_defaults() -> void:
	var _d: Result = Saves.try_make_dir(TMP.get_base_dir())
	var _w: Result = Saves.try_write_text(TMP, "[settings\nmono = = true\n{{{")
	var s: SettingsStore = _store()
	assert_int(s.load_file()).is_not_equal(OK)
	assert_bool(s.get_bool(&"mono")).is_false()
	assert_float(s.get_float(&"fov")).is_equal(70.0)


func test_every_runtime_composed_key_resolves_in_every_shipped_locale() -> void:
	var keys: Array[StringName] = []
	for t: StringName in SettingsDefs.tabs():
		keys.append(StringName("ui.settings.tab." + String(t)))
	for k: StringName in SettingsDefs.all_keys():
		if SettingsDefs.kind(k) == SettingsDefs.KIND_ACTION:
			keys.append(StringName("ui.settings.action." + String(k)))
		else:
			keys.append(SettingsRows.label_key(k))
		for o: String in SettingsDefs.options_of(k):
			keys.append(SettingsRows.option_key(k, o))
	for id: StringName in TouchLayout.control_ids():
		keys.append(StringName("ui.touch.ctl." + String(id)))
	for d: String in ["left", "up", "down", "right"]:
		keys.append(StringName("ui.touch.nudge." + d))
	for k: String in ["mirror", "reset", "scale", "opacity", "too_many_right", "too_close"]:
		keys.append(StringName("ui.touch." + k))
	for k: String in ["clean", "dirty", "applied"]:
		keys.append(StringName("ui.settings.state." + k))
	keys.append(SettingsStore.REASON_RANKED)
	var _n: int = LocaleSelect.register_translations("res://content/locale")
	for loc: String in Fmt.supported():
		var _l: String = LocaleSelect.apply(loc)
		for key: StringName in keys:
			assert_str(tr(key)).override_failure_message("%s missing in %s" % [key, loc]).is_not_equal(String(key))
	var _b: String = LocaleSelect.apply("en")


func test_a_blocked_key_refuses_writes_with_its_own_reason_until_unblocked() -> void:
	var s: SettingsStore = _store()
	s.set_blocked(&"crash_reports", &"ui.settings.locked_age")
	assert_bool(s.is_locked(&"crash_reports")).is_true()
	assert_str(s.lock_reason(&"crash_reports")).is_equal("ui.settings.locked_age")
	assert_bool(s.set_value(&"crash_reports", true)).is_false()
	assert_bool(s.get_bool(&"crash_reports")).is_false()
	s.set_blocked(&"crash_reports", &"")
	assert_bool(s.is_locked(&"crash_reports")).is_false()
	assert_bool(s.set_value(&"crash_reports", true)).is_true()
