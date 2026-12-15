extends GdUnitTestSuite
## UX-28 SettingsModel (R0 C2-36): the local file is truth; signed-in clients mirror settings.client, last-write-wins;
## guests never sync.

const TMP: String = "user://test_settings_model/settings.cfg"

var _now: int = 1000


func after_test() -> void:
	if FileAccess.file_exists(TMP):
		var _e: Error = DirAccess.remove_absolute(TMP)


func _model() -> SettingsModel:
	var m: SettingsModel = SettingsModel.new(TMP)
	m.clock = func() -> int: return _now
	return m


func test_guests_never_push_or_pull() -> void:
	var m: SettingsModel = _model()
	var pushes: Array[Dictionary] = []
	m.push_requested.connect(func(b: Dictionary) -> void: pushes.append(b))
	var _a: bool = m.set_value(&"mono", true)
	assert_array(pushes).is_empty()
	assert_bool(m.pull({"updated_at": 99999, "audio": {"mono": false}})).is_false()
	assert_bool(m.get_bool(&"mono")).is_true()
	assert_bool(m.sync_enabled()).is_false()


func test_signed_in_pushes_the_blob_on_every_change() -> void:
	var m: SettingsModel = _model()
	m.set_signed_in(true)
	var pushes: Array[Dictionary] = []
	m.push_requested.connect(func(b: Dictionary) -> void: pushes.append(b))
	_now = 1500
	var _a: bool = m.set_value(&"quality_tier", "low")
	var _b: bool = m.set_value(&"reduced_motion", true)
	assert_int(pushes.size()).is_equal(2)
	var blob: Dictionary = pushes[1]
	assert_int(int(blob["updated_at"])).is_equal(1500)
	assert_str(str(blob["video_tier"])).is_equal("low")
	assert_bool(bool(blob["reduced_motion"])).is_true()


func test_blob_has_the_04_fields_stays_small_and_leaves_device_settings_out() -> void:
	var m: SettingsModel = _model()
	var blob: Dictionary = m.to_blob()
	for k: String in ["updated_at", "input_class_override", "assist_tier_override", "video_tier", "locale",
			"reduced_motion", "colour_blind_mode", "controls", "audio"]:
		assert_bool(blob.has(k)).override_failure_message(k).is_true()
	assert_int(m.blob_bytes()).is_less_equal(SettingsDefs.param_int("max_blob_bytes"))
	var text: String = JSON.stringify(blob)
	assert_bool(text.contains("touch_layout")).is_false()
	assert_bool(text.contains("fullscreen")).is_false()
	var _l: bool = m.set_value(&"touch_layout", TouchLayout.with_mirror(TouchLayout.default_layout(), true))
	assert_bool(JSON.stringify(m.to_blob()).contains("mirror")).is_false()


func test_a_newer_remote_wins_and_an_older_one_is_answered_with_a_push() -> void:
	var m: SettingsModel = _model()
	m.set_signed_in(true)
	_now = 2000
	var _a: bool = m.set_value(&"fov", 80.0)
	var _t: bool = m.set_value(&"touch_layout", TouchLayout.with_mirror(TouchLayout.default_layout(), true))
	var pushes: Array[Dictionary] = []
	m.push_requested.connect(func(b: Dictionary) -> void: pushes.append(b))
	var older: Dictionary = {"updated_at": 1500, "camera": {"fov": 60.0}}
	assert_bool(m.pull(older)).is_false()
	assert_float(m.get_float(&"fov")).is_equal(80.0)
	assert_int(pushes.size()).is_equal(1)
	var newer: Dictionary = {"updated_at": 3000, "camera": {"fov": 65.0}, "video_tier": "high"}
	assert_bool(m.pull(newer)).is_true()
	assert_float(m.get_float(&"fov")).is_equal(65.0)
	assert_str(m.get_str(&"quality_tier")).is_equal("high")
	assert_int(m.updated_at).is_equal(3000)
	assert_int(pushes.size()).is_equal(1)    # applying the remote does not echo a push
	assert_bool(TouchLayout.is_mirrored(TouchLayout.sanitize(m.get_value(&"touch_layout")))).is_true()   # device-local stays
	var again: SettingsModel = SettingsModel.new(TMP)
	assert_int(again.load_file()).is_equal(OK)
	assert_float(again.get_float(&"fov")).is_equal(65.0)
	assert_int(again.updated_at).is_equal(3000)


func test_pull_rejects_invalid_remote_values() -> void:
	var m: SettingsModel = _model()
	m.set_signed_in(true)
	var evil: Dictionary = {"updated_at": 9000, "camera": {"fov": 9999.0, "heading_mode": "sideways"}, "locale": 7}
	assert_bool(m.pull(evil)).is_true()
	assert_float(m.get_float(&"fov")).is_equal(90.0)
	assert_str(m.get_str(&"heading_mode")).is_equal("free")
	assert_str(m.get_str(&"locale")).is_equal("auto")


func test_bind_hands_the_snapshot_to_quality_and_the_match() -> void:
	var vp: SubViewport = auto_free(SubViewport.new()) as SubViewport
	add_child(vp)
	var q: QualityManager = auto_free(QualityManager.new()) as QualityManager
	add_child(q)
	var probe: QualityProbe = QualityProbe.new()
	probe.processor_count = 12
	assert_int(q.setup(Ai16Kit.content().quality_tiers, probe, vp)).is_equal(OK)
	var m: SettingsModel = _model()
	m.bind(q, null)
	var _a: bool = m.set_value(&"quality_tier", "low")
	assert_str(String(q.preference)).is_equal("low")
	var _b: bool = m.set_value(&"quality_tier", "auto")
	assert_str(String(q.preference)).is_equal("auto")


func test_only_a_quality_tier_change_reaches_apply_prefs_so_a_downshift_survives_other_saves() -> void:
	var vp: SubViewport = auto_free(SubViewport.new()) as SubViewport
	add_child(vp)
	var q: QualityManager = auto_free(QualityManager.new()) as QualityManager
	add_child(q)
	var probe: QualityProbe = QualityProbe.new()
	probe.processor_count = 12
	assert_int(q.setup(Ai16Kit.content().quality_tiers, probe, vp)).is_equal(OK)
	var m: SettingsModel = _model()
	m.bind(q, null)
	q._cap = 1   # white-box: the session ceiling a downshift sets
	var _a: bool = m.set_value(&"text_scale", 1.2)
	var _b: bool = m.set_value(&"vol_master", 0.5)
	assert_int(q._cap).is_equal(1)
	var _c: bool = m.set_value(&"quality_tier", "low")
	assert_int(q._cap).is_equal(-1)   # an explicit quality choice lifts it


func test_worst_case_blob_fits_and_an_over_cap_blob_is_never_pushed() -> void:
	var m: SettingsModel = _model()
	m.set_signed_in(true)
	for k: StringName in SettingsDefs.all_keys():
		if SettingsDefs.syncs(k):
			var v: Variant = SettingsDefs.range_of(k).y if SettingsDefs.kind(k) == SettingsDefs.KIND_RANGE else null
			if v == null and SettingsDefs.kind(k) == SettingsDefs.KIND_CHOICE:
				var o: PackedStringArray = SettingsDefs.options_of(k)
				var longest: String = o[0]
				for id: String in o:
					if id.length() > longest.length():
						longest = id
				v = longest
			if v != null:
				var _ok: bool = m.set_value(k, v)
	assert_int(m.blob_bytes()).is_less_equal(SettingsDefs.param_int("max_blob_bytes"))
	assert_bool(m.to_blob().is_empty()).is_false()
	var pushes: Array[Dictionary] = []
	m.push_requested.connect(func(b: Dictionary) -> void: pushes.append(b))
	m.max_blob_bytes = 100
	assert_bool(m.to_blob().is_empty()).is_true()
	var _w: bool = m.set_value(&"mono", true)
	assert_array(pushes).is_empty()
	assert_bool(m.get_bool(&"mono")).is_true()


func test_an_oversized_remote_is_ignored_and_a_tie_keeps_local() -> void:
	var m: SettingsModel = _model()
	m.set_signed_in(true)
	_now = 2000
	var _a: bool = m.set_value(&"fov", 80.0)
	var big: Dictionary = {"updated_at": 9000, "camera": {"fov": 61.0}, "pad": "x".repeat(SettingsDefs.param_int("max_blob_bytes"))}
	assert_bool(m.pull(big)).is_false()
	assert_float(m.get_float(&"fov")).is_equal(80.0)
	assert_int(m.updated_at).is_equal(2000)
	assert_bool(m.pull({"updated_at": 2000, "camera": {"fov": 61.0}})).is_false()
	assert_float(m.get_float(&"fov")).is_equal(80.0)
