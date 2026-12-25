extends GdUnitTestSuite
## NET-41: the real boot scene on a slow start. The engine's first frame comes later than the send deadline, after the
## early send has been asked; the report must still arrive.
## timing: runaway guards only (R0 B.17 A-97)

const DIR: String = "user://test_crash_boot"
const PROBE: String = "res://test/unit/app/crash_boot_probe.gd"
const TIMEOUT_S: float = 1.5
const DELAY_MS: int = 3000
const WAIT_MS: int = 60000

var _server: TCPServer = null


func after_test() -> void:
	if _server != null:
		_server.stop()
	for file: String in DirAccess.get_files_at(DIR):
		var _r: Result = Saves.try_remove(DIR.path_join(file))


## Consent on record and in the settings, an adult, one dead session, and a config that names the local listener.
func _prepare(url: String) -> void:
	var _d: Result = Saves.try_make_dir(DIR)
	var store: CrashStore = CrashStore.new(DIR, 16384, "dead")
	store.begin("0.1.0+0", "windows", false)
	store.remember_consent(true)
	var _w: Result = Saves.try_write_text(store.tail_path(), "ERROR: boom\n")
	var path: String = DIR.path_join("settings.cfg")
	var _i: Error = BootPrefs.new(path).complete_intro(&"18_plus")
	var settings: SettingsModel = SettingsModel.new(path)
	var _l: Error = settings.load_file()
	assert_bool(settings.set_value(CrashReporter.SETTING, true)).is_true()
	var prefs: BootPrefs = BootPrefs.new(path)   # the settings write replaced the file: put the intro back
	var _p: bool = prefs.load_file()
	var _j: Error = prefs.complete_intro(&"18_plus")
	var _c: Result = Saves.try_write_text(DIR.path_join("crash.json"), JSON.stringify({"url": url, "timeout_s": TIMEOUT_S}))


func test_a_first_frame_later_than_the_deadline_still_delivers_the_report() -> void:
	_server = TCPServer.new()
	assert_int(_server.listen(0, "127.0.0.1")).is_equal(OK)
	_prepare("http://127.0.0.1:%d/v1/crash" % _server.get_local_port())
	var pid: int = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", PROBE, "--", "--dir=" + DIR, "--delay-ms=%d" % DELAY_MS])
	assert_int(pid).is_greater(0)
	var request: String = ""
	var peer: StreamPeerTCP = null
	var answered: bool = false
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if peer == null:
			if _server.is_connection_available():
				peer = _server.take_connection()
			continue
		var _e: Error = peer.poll()
		var n: int = peer.get_available_bytes()
		if n > 0:
			request += peer.get_utf8_string(n)
		if not answered and request.ends_with("}"):
			answered = true
			var _s: Error = peer.put_data("HTTP/1.1 204 No Content\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".to_utf8_buffer())
	if OS.is_process_running(pid):
		var _k: Error = OS.kill(pid)
	assert_str(request).starts_with("POST /v1/crash")
	assert_str(request).contains("ERROR: boom")
	assert_str(str(Saves.try_read_text(DIR.path_join("result.txt")).value)).is_equal("[true]")   # one send, answered 204
	assert_dict(CrashStore.new(DIR, 16384, "check").pending()).is_empty()
