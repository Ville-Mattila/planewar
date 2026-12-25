extends GdUnitTestSuite
## NET-41: what goes into a crash report: scrubbing, the log tail and the session marker.

const DIR: String = "user://test_crash_store"
const FIXTURES: String = "res://test/fixtures/crash_scrub.json"
## 16 KB of each: what a hostile or broken log could look like.
const HOSTILE: PackedStringArray = ["a-", "a", "a.", "eyJ", "+", "@", ":", "1.", "users/", "/home/", "\n", "\\", "a1", "::a"]


func after_test() -> void:
	Saves.simulate_unavailable = false
	for file: String in DirAccess.get_files_at(DIR):
		var _r: Result = Saves.try_remove(DIR.path_join(file))


func _store(id: String = "1") -> CrashStore:
	return CrashStore.new(DIR, 16384, id)


func _session(store: CrashStore, lines: String, require_error: bool = false) -> void:
	store.begin("0.1.0+0", "windows", require_error)
	var _w: Result = Saves.try_write_text(store.tail_path(), lines)


func test_the_shared_scrub_fixtures() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURES))
	var doc: Dictionary = parsed
	var cases: Array = doc["cases"]
	assert_int(cases.size()).is_greater(30)
	for entry: Variant in cases:
		var c: Dictionary = entry
		var names: PackedStringArray = PackedStringArray()
		for n: Variant in SettingsDefs.list(c.get("names", [])):
			var _a: bool = names.append(str(n))
		assert_str(CrashScrub.scrub(str(c["in"]), names)).override_failure_message("scrub of " + str(c["in"]).c_escape()).is_equal(str(c["out"]))


## timing: runaway guards only (R0 B.17 A-97)
func test_hostile_tails_are_scrubbed_in_bounded_time() -> void:
	for piece: String in HOSTILE:
		var long_line: String = piece.repeat(16384 / piece.length())
		var capped: String = (piece.repeat(CrashScrub.MAX_LINE_CHARS / piece.length()) + "\n").repeat(33)
		for text: String in [long_line, capped]:
			var t0: int = Time.get_ticks_msec()
			var _out: String = CrashScrub.scrub(text)
			assert_int(Time.get_ticks_msec() - t0).override_failure_message("slow on " + piece.c_escape()).is_less(1000)
	assert_int(CrashScrub.scrub("x\n".repeat(9000)).split("\n").size()).is_equal(CrashScrub.MAX_LINES)


func test_a_dirty_tail_is_scrubbed_on_its_way_into_the_report() -> void:
	_session(_store(), "ERROR: boom\njoin_token=abc\nat: C:\\Users\\O'Brien\\AppData\\x\nmail a@b.fi\n")
	var next: CrashStore = _store("2")
	next.begin("x", "windows", false)
	var tail: String = str(next.pending()["log_tail"])
	assert_str(tail).contains("ERROR: boom")
	for part: String in ["abc", "Brien", "a@b.fi"]:
		assert_str(tail).not_contains(part)


func test_tail_keeps_the_last_whole_lines_inside_the_byte_cap() -> void:
	assert_str(CrashScrub.tail("short", 100)).is_equal("short")
	assert_str(CrashScrub.tail("first\nsecond\nthird", 11)).is_equal("third")
	assert_str(CrashScrub.tail("first\nsecond\nthird", 12)).is_equal("second\nthird")
	var cut: String = CrashScrub.tail("ä".repeat(100), 9)
	assert_int(cut.to_utf8_buffer().size()).is_less_equal(9)
	assert_str(cut).is_equal("ä".repeat(4))


func test_a_session_left_behind_becomes_one_report_with_five_fields() -> void:
	_session(_store(), "boot\nERROR: boom\n")
	var next: CrashStore = _store("2")
	next.begin("0.2.0+0", "windows", false)
	var report: Dictionary = next.pending()
	assert_array(report.keys()).contains_exactly_in_any_order(["build_id", "platform", "signal", "log_tail", "session_kind"])
	assert_str(str(report["build_id"])).is_equal("0.1.0+0")   # the build that crashed, not this one
	assert_str(str(report["signal"])).is_equal(CrashStore.SIGNAL_UNCLEAN)
	assert_str(str(report["session_kind"])).is_equal("menu")
	assert_str(str(report["log_tail"])).contains("ERROR: boom")
	assert_bool(Saves.try_exists(_store().tail_path())).is_false()
	assert_bool(Saves.try_exists(_store().session_path())).is_false()


func test_notes_and_the_crash_handler_mark_reach_the_report() -> void:
	var store: CrashStore = _store()
	_session(store, "handle_crash: Program crashed with signal 11\n")
	store.note("session_kind", "offline")
	store.note("build_id", "0.1.0+0/0a1b2c3d")
	var next: CrashStore = _store("2")
	next.begin("x", "windows", false)
	assert_str(str(next.pending()["signal"])).is_equal(CrashStore.SIGNAL_HANDLER)
	assert_str(str(next.pending()["session_kind"])).is_equal("offline")
	assert_str(str(next.pending()["build_id"])).is_equal("0.1.0+0/0a1b2c3d")


func test_a_clean_exit_or_a_background_end_leaves_nothing() -> void:
	var store: CrashStore = _store()
	_session(store, "ERROR: boom\n")
	store.finish()
	assert_bool(Saves.try_exists(store.tail_path())).is_false()
	var next: CrashStore = _store("2")
	next.begin("x", "windows", false)
	assert_dict(next.pending()).is_empty()
	next.finish()
	_session(store, "ERROR: boom\n")
	store.suspend()
	var third: CrashStore = _store("3")
	third.begin("x", "windows", false)
	assert_dict(third.pending()).is_empty()
	assert_bool(Saves.try_exists(store.tail_path())).is_false()   # the orphan tail went
	third.finish()
	store.resume()   # back in the foreground: a death now counts again
	var fourth: CrashStore = _store("4")
	fourth.begin("x", "windows", false)
	assert_dict(fourth.pending()).is_not_empty()


func test_a_running_copy_keeps_its_marker_and_is_no_crash() -> void:
	var first: CrashStore = _store("1")
	_session(first, "ERROR: still here\n")
	var second: CrashStore = _store("2")
	second.alive = func(_marker: Dictionary) -> bool: return true
	second.begin("x", "windows", false)
	assert_dict(second.pending()).is_empty()
	assert_bool(Saves.try_exists(first.session_path())).is_true()
	assert_bool(Saves.try_exists(first.tail_path())).is_true()
	second.finish()
	assert_bool(Saves.try_exists(first.session_path())).is_true()   # its clean exit leaves the other's marker
	var third: CrashStore = _store("3")
	third.alive = func(_marker: Dictionary) -> bool: return false
	third.begin("x", "windows", false)
	assert_str(str(third.pending()["log_tail"])).contains("still here")


func test_on_web_a_marker_without_an_error_line_is_not_a_crash() -> void:
	_session(_store(), "info only\n", true)
	var next: CrashStore = _store("2")
	next.begin("x", "web", true)
	assert_dict(next.pending()).is_empty()


func test_blocked_storage_is_quietly_nothing() -> void:
	Saves.simulate_unavailable = true
	var store: CrashStore = _store()
	store.begin("x", "web", true)
	assert_dict(store.pending()).is_empty()


func test_the_os_user_name_is_removed_from_the_report() -> void:
	var was: String = OS.get_environment("USERNAME")
	OS.set_environment("USERNAME", "Zed_Player")
	_session(_store(), "ERROR: cannot open D:/dev/zed_player/x\n")
	var next: CrashStore = _store("2")
	next.begin("x", "windows", false)
	OS.set_environment("USERNAME", was)
	assert_str(str(next.pending()["log_tail"])).contains("D:/dev/<os>/x")
