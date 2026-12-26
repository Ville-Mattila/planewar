extends GdUnitTestSuite
## NET-41: consent, the send and its retry rule against a loopback stand-in, and the log tail writer.
## timing: runaway guards only (R0 B.17 A-97)

const DIR: String = "user://test_crash_reporter"
const WAIT_MS: int = 5000

var _server: TCPServer = null

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	AppSavesBox.open("crash")
	_app_settings = App.settings


func after_test() -> void:
	App.settings = _app_settings
	Engine.time_scale = 1.0
	Engine.max_fps = 0
	if _server != null:
		_server.stop()
		_server = null
	for file: String in DirAccess.get_files_at(DIR):
		var _r: Result = Saves.try_remove(DIR.path_join(file))
	AppSavesBox.close()


func _reporter() -> CrashReporter:
	var reporter: CrashReporter = auto_free(CrashReporter.new()) as CrashReporter
	add_child(reporter)
	return reporter


## Leaves what a session that died leaves.
func _die() -> void:
	var old: CrashStore = CrashStore.new(DIR, 16384, "dead")
	old.begin("0.1.0+0", "windows", false)
	var _w: Result = Saves.try_write_text(old.tail_path(), "ERROR: boom\n")


## A reporter whose last session crashed.
func _crashed() -> CrashReporter:
	_die()
	var reporter: CrashReporter = _reporter()
	reporter.start(DIR, "0.1.0+0", "windows", false)
	return reporter


func _listen() -> String:
	_server = TCPServer.new()
	assert_int(_server.listen(0, "127.0.0.1")).is_equal(OK)
	return "http://127.0.0.1:%d/v1/crash" % _server.get_local_port()


## Answers one request with `status` and returns its text.
func _serve(status: String) -> String:
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	var peer: StreamPeerTCP = null
	var got: String = ""
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if peer == null:
			if _server.is_connection_available():
				peer = _server.take_connection()
			continue
		var _p: Error = peer.poll()
		var n: int = peer.get_available_bytes()
		if n > 0:
			got += peer.get_utf8_string(n)
		if got.ends_with("}"):
			var _e: Error = peer.put_data(("HTTP/1.1 %s\r\nConnection: close\r\nContent-Length: 0\r\n\r\n" % status).to_utf8_buffer())
			break
	return got


func _send(status: String) -> Array:
	var reporter: CrashReporter = _crashed()
	reporter.url = _listen()
	var done: Array = []
	var _c: int = reporter.send_finished.connect(func(sent: bool) -> void: done.append(sent))
	reporter.send_pending(true)
	var request: String = await _serve(status)
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return [reporter, request, done]


func test_consent_needs_the_setting_and_a_known_age_of_13_or_more() -> void:
	assert_bool(SettingsDefs.flag(SettingsDefs.default_of(CrashReporter.SETTING))).is_false()   # opt-in
	assert_bool(SettingsDefs.syncs(CrashReporter.SETTING)).is_false()
	assert_bool(CrashReporter.allowed(true, &"18_plus")).is_true()
	assert_bool(CrashReporter.allowed(true, &"13_15")).is_true()
	assert_bool(CrashReporter.allowed(false, &"18_plus")).is_false()
	assert_bool(CrashReporter.allowed(true, &"under_13")).is_false()
	assert_bool(CrashReporter.allowed(true, &"")).is_false()


func test_shipped_config_sends_nowhere_and_only_https_or_loopback_is_accepted() -> void:
	var reporter: CrashReporter = auto_free(CrashReporter.new()) as CrashReporter
	assert_str(reporter.url).is_empty()
	assert_int(reporter.tail_max_bytes).is_equal(16384)
	assert_bool(CrashReporter.url_ok("https://fleet.example/v1/crash")).is_true()
	assert_bool(CrashReporter.url_ok("http://127.0.0.1:8080/v1/crash")).is_true()
	assert_bool(CrashReporter.url_ok("http://fleet.example/v1/crash")).is_false()
	assert_bool(CrashReporter.url_ok("http://localhost.example/v1/crash")).is_false()
	assert_bool(CrashReporter.url_ok("")).is_false()


func test_without_consent_the_report_is_deleted_and_nothing_connects() -> void:
	var reporter: CrashReporter = _crashed()
	reporter.url = _listen()
	reporter.send_pending(false)
	for i: int in 10:
		await get_tree().process_frame
	assert_bool(_server.is_connection_available()).is_false()
	assert_dict(reporter.store.pending()).is_empty()


func test_a_report_is_posted_once_without_ids() -> void:
	var out: Array = await _send("204 No Content")
	var reporter: CrashReporter = out[0]
	var request: String = out[1]
	assert_str(request).starts_with("POST /v1/crash")
	var parsed: Variant = JSON.parse_string(request.get_slice("\r\n\r\n", 1))
	assert_bool(parsed is Dictionary).is_true()
	var body: Dictionary = parsed
	assert_array(body.keys()).contains_exactly_in_any_order(["build_id", "platform", "signal", "log_tail", "session_kind"])
	assert_str(request).not_contains(OS.get_unique_id() if not OS.get_unique_id().is_empty() else "no-unique-id")
	assert_array(out[2]).is_equal([true])
	assert_dict(reporter.store.pending()).is_empty()


func test_a_rate_limited_report_waits_for_the_next_launch() -> void:
	var out: Array = await _send("429 Too Many Requests")
	var reporter: CrashReporter = out[0]
	assert_array(out[2]).is_equal([false])
	assert_dict(reporter.store.pending()).is_not_empty()


func test_a_rejected_report_is_dropped() -> void:
	var out: Array = await _send("400 Bad Request")
	var reporter: CrashReporter = out[0]
	assert_array(out[2]).is_equal([false])
	assert_dict(reporter.store.pending()).is_empty()


func test_leaving_the_tree_is_a_clean_exit_and_background_suspends() -> void:
	var reporter: CrashReporter = _crashed()
	var session: String = reporter.store.session_path()
	var log_file: String = reporter.store.tail_path()
	reporter.tail.add_line("x")
	reporter.suspend_in_background = true
	reporter.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_bool(Saves.try_exists(session)).is_false()
	reporter.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	assert_bool(Saves.try_exists(session)).is_true()
	remove_child(reporter)
	assert_bool(Saves.try_exists(session)).is_false()
	assert_bool(Saves.try_exists(log_file)).is_false()


func test_the_tail_holds_the_newest_lines_and_errors_with_their_place() -> void:
	var path: String = DIR.path_join("tail-unit.log")
	var _d: Result = Saves.try_make_dir(DIR)
	var tail: CrashTail = CrashTail.new(path, 200, 80)
	for i: int in 40:
		tail.add_line("line %d" % i)
	tail._log_error("f", "res://a.gd", 7, "code", "boom", false, Logger.ERROR_TYPE_SCRIPT, [])
	tail.add_line("x".repeat(500))
	tail.flush()
	var text: String = str(Saves.try_read_text(path).value)
	assert_int(text.to_utf8_buffer().size()).is_less_equal(201)
	assert_str(text).not_contains("line 0\n")
	assert_str(text).contains("ERROR: boom\n   at: f (res://a.gd:7)")
	assert_str(text).not_contains("x".repeat(81))


func test_the_registered_logger_sees_printed_lines() -> void:
	var reporter: CrashReporter = _crashed()
	print("net41-marker-line")
	reporter.tail.flush()
	assert_str(str(Saves.try_read_text(reporter.store.tail_path()).value)).contains("net41-marker-line")


func test_boot_applies_consent_once_the_settings_are_loaded() -> void:
	var reporter: CrashReporter = _crashed()
	var prefs_path: String = DIR.path_join("prefs.cfg")
	var settings_path: String = DIR.path_join("settings.cfg")
	var _i: Error = BootPrefs.new(prefs_path).complete_intro(&"18_plus")
	var root: BootRoot = auto_free(BootRoot.new()) as BootRoot
	root.auto_run = false
	add_child(root)
	root.crash = reporter
	root.boot.prefs = BootPrefs.new(prefs_path)
	root.boot.benchmark_enabled = false
	root.boot.settings_path = settings_path
	assert_dict(reporter.store.pending()).is_not_empty()
	await root.boot.run(root)
	assert_dict(reporter.store.pending()).is_empty()   # the setting is off by default: deleted, not sent
	var session: Variant = JSON.parse_string(str(Saves.try_read_text(reporter.store.session_path()).value))
	var marker: Dictionary = session
	assert_str(str(marker["build_id"])).contains("/" + ContentDB.content_hash_hex().left(8))
	for on: bool in [true, false]:   # BootRoot records every later change of the setting
		assert_bool(root.boot.settings.set_value(CrashReporter.SETTING, on)).is_true()
		assert_bool(reporter.store.last_consent()).is_equal(on)
	var _p: Result = Saves.try_remove(prefs_path)
	var _s: Result = Saves.try_remove(settings_path)


func test_only_an_allowed_url_is_ever_contacted() -> void:
	var reporter: CrashReporter = _crashed()
	_server = TCPServer.new()
	assert_int(_server.listen(0, "127.0.0.2")).is_equal(OK)   # loopback, but not one url_ok takes over plain http
	reporter.url = "http://127.0.0.2:%d/v1/crash" % _server.get_local_port()
	reporter.send_pending(true)
	for i: int in 30:
		await get_tree().process_frame
	assert_bool(_server.is_connection_available()).is_false()
	assert_dict(reporter.store.pending()).is_not_empty()


func test_the_early_send_needs_a_recorded_yes() -> void:
	var reporter: CrashReporter = _crashed()
	reporter.url = _listen()
	reporter.send_early()   # nothing on record
	for i: int in 10:
		await get_tree().process_frame
	assert_bool(_server.is_connection_available()).is_false()
	reporter.store.remember_consent(true)
	var done: Array = []
	var _c: int = reporter.send_finished.connect(func(sent: bool) -> void: done.append(sent))
	reporter.send_early()
	reporter.send_pending(true)   # the settings load while it is in flight: still one request
	var request: String = await _serve("204 No Content")
	assert_str(request).starts_with("POST /v1/crash")
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while done.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_array(done).is_equal([true])
	assert_bool(_server.is_connection_available()).is_false()


func test_switching_the_setting_off_is_recorded_and_drops_the_report() -> void:
	var reporter: CrashReporter = _crashed()
	reporter.remember_consent(true)
	assert_bool(reporter.store.last_consent()).is_true()
	reporter.remember_consent(false)
	assert_bool(reporter.store.last_consent()).is_false()
	assert_dict(reporter.store.pending()).is_empty()


func test_a_second_copy_sees_that_the_first_one_runs() -> void:
	var first: CrashReporter = _reporter()
	first.start(DIR, "0.1.0+0", "windows", false)
	var marker: Variant = JSON.parse_string(str(Saves.try_read_text(first.store.session_path()).value))
	var as_dict: Dictionary = marker
	assert_bool(first._copy_alive(as_dict)).is_true()
	remove_child(first)
	assert_bool(first._copy_alive(as_dict)).is_false()


func test_one_file_write_per_second_however_fast_the_log_grows() -> void:
	var _d: Result = Saves.try_make_dir(DIR)
	var tail: CrashTail = CrashTail.new(DIR.path_join("tail-rate.log"), 16384, 1000)
	var now: Array[int] = [5000]
	tail.clock = func() -> int: return now[0]
	for frame: int in 300:   # 5 s at 60 fps, several lines and an error each frame
		for i: int in 5:
			tail.add_line("ERROR: again %d" % i)
		tail.flush_due()
		now[0] += 16
	assert_int(tail.writes).is_equal(5)
	tail.add_line("-- END OF C++ BACKTRACE --")   # the engine is dying: no later chance
	assert_int(tail.writes).is_equal(6)


func test_under_13_the_switch_is_disabled_with_a_reason() -> void:
	var prefs_path: String = DIR.path_join("prefs.cfg")
	var boot: BootFlow = auto_free(BootFlow.new()) as BootFlow
	boot.settings = SettingsModel.new(DIR.path_join("settings.cfg"))
	boot.probe = QualityProbe.detect()
	for band: StringName in [&"under_13", &"", &"18_plus"]:
		var _i: Error = BootPrefs.new(prefs_path).complete_intro(band)
		boot.prefs = BootPrefs.new(prefs_path)
		var _l: bool = boot.prefs.load_file()
		var _a: Dictionary = ScreenRoutes.args_for(ScreenId.SETTINGS, boot)
		var why: String = "ui.settings.locked_age" if band == &"under_13" else ("ui.settings.locked_age_unknown" if band == &"" else "")
		assert_bool(boot.settings.is_locked(CrashReporter.SETTING)).is_equal(not why.is_empty())
		assert_str(boot.settings.lock_reason(CrashReporter.SETTING)).is_equal(why)
		assert_bool(boot.settings.set_value(CrashReporter.SETTING, true)).is_equal(why.is_empty())


func test_a_silent_server_times_out_and_a_send_asked_meanwhile_runs_again() -> void:
	var reporter: CrashReporter = _crashed()
	reporter.url = _listen()   # accepts, never answers
	reporter.timeout_s = 0.3
	var done: Array = []
	var _c: int = reporter.send_finished.connect(func(sent: bool) -> void: done.append(sent))
	reporter.send_pending(true)
	reporter.send_pending(true)   # while the first is open
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while done.size() < 2 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_array(done).is_equal([false, false])
	assert_dict(reporter.store.pending()).is_not_empty()
