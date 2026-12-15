extends GdUnitTestSuite
## APP-01: SettingsApplier: the boot-time slice of the settings snapshot.

var _fps: int
var _speed: float
var _vol: float


func before_test() -> void:
	_fps = Engine.max_fps
	_speed = Engine.time_scale
	_vol = AudioServer.get_bus_volume_db(0)


func after_test() -> void:
	Engine.max_fps = _fps
	Engine.time_scale = _speed
	AudioServer.set_bus_volume_db(0, _vol)


func test_volume_db_scales_on_top_of_the_bus_default() -> void:
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 1.0)).is_equal_approx(0.0, 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 0.5)).is_equal_approx(linear_to_db(0.5), 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MUSIC, 1.0)).is_equal_approx(AudioBuses.default_db(AudioBuses.MUSIC), 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 0.0)).is_equal(SettingsApplier.MIN_DB)


func test_master_volume_reaches_the_audio_server() -> void:
	SettingsApplier.apply_audio({"vol_master": 0.5})
	assert_float(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(AudioBuses.MASTER))).is_equal_approx(linear_to_db(0.5), 0.01)


func test_fps_cap_only_lowers_and_none_leaves_the_tier() -> void:
	Engine.max_fps = 0
	SettingsApplier.apply_fps({"fps_cap": "none"})
	assert_int(Engine.max_fps).is_equal(0)
	SettingsApplier.apply_fps({"fps_cap": "60"})
	assert_int(Engine.max_fps).is_equal(60)
	SettingsApplier.apply_fps({"fps_cap": "120"})
	assert_int(Engine.max_fps).is_equal(60)   # never above the tier's own cap
	SettingsApplier.apply_fps({"fps_cap": "30"})
	assert_int(Engine.max_fps).is_equal(30)


func test_game_speed_and_missing_keys() -> void:
	assert_float(SettingsApplier.game_speed({"game_speed": "75"})).is_equal_approx(0.75, 0.001)
	assert_float(SettingsApplier.game_speed({})).is_equal_approx(1.0, 0.001)
	SettingsApplier.apply_game_speed({"game_speed": "75"})
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	SettingsApplier.apply_game_speed({})
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)   # untouched without the key


func test_text_scale_sets_the_window_factor() -> void:
	var win: Window = auto_free(Window.new()) as Window
	win.size = Vector2i(1280, 720)
	assert_float(SettingsApplier.apply_text_scale({}, win)).is_equal(0.0)
	var f: float = SettingsApplier.apply_text_scale({"text_scale": 1.2}, win)
	assert_float(win.content_scale_factor).is_equal_approx(f, 0.0001)
	assert_float(f).is_greater(0.0)
