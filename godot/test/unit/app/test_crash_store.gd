extends GdUnitTestSuite
## NET-41: what goes into a crash report: scrubbing, the log tail and the session marker.

const DIR: String = "user://test_crash_store"


func after_test() -> void:
	Saves.simulate_unavailable = false
	for f: String in [CrashStore.SESSION, CrashStore.TAIL, CrashStore.PENDING]:
		var _r: Result = Saves.try_remove(DIR.path_join(f))


func _store() -> CrashStore:
	return CrashStore.new(DIR, 16384)


func _session(store: CrashStore, lines: String, require_error: bool = false) -> void:
	store.begin("0.1.0+0", "windows", require_error)
	var _w: Result = Saves.try_write_text(store.tail_path(), lines)


func test_scrub_removes_everything_that_names_a_person_or_device() -> void:
	var key: String = "a1".repeat(20)
	var dirty: String = "\n".join(PackedStringArray([
		"C:\\Users\\Jane Doe\\AppData\\x.gd", "/home/jane/.local", "mail jane@example.com", "token=" + key,
		"id 0a1b2c3d-0000-4000-8000-000000000000", "peer 203.0.113.9:30001", "peer [2001:db8:1:2::9]",
		"raw " + key, "hello Zed_Player",
	]))
	var clean: String = CrashScrub.scrub(dirty, PackedStringArray(["zed_player"]))
	for part: String in ["Jane Doe", "jane", key, "0a1b2c3d-0000", "203.0.113.9", "2001:db8", "Zed_Player"]:
		assert_str(clean).not_contains(part)
	var plain: String = "ERROR: x\n at: MatchView._process (res://src/app/match_view.gd:12) after 00:12:33, 4.7.2"
	assert_str(CrashScrub.scrub(plain)).is_equal(plain)


func test_tail_keeps_the_last_whole_lines_inside_the_byte_cap() -> void:
	assert_str(CrashScrub.tail("short", 100)).is_equal("short")
	assert_str(CrashScrub.tail("first\nsecond\nthird", 11)).is_equal("third")
	assert_str(CrashScrub.tail("first\nsecond\nthird", 12)).is_equal("second\nthird")
	var cut: String = CrashScrub.tail("ä".repeat(100), 9)
	assert_int(cut.to_utf8_buffer().size()).is_less_equal(9)
	assert_str(cut).is_equal("ä".repeat(4))


func test_a_session_left_behind_becomes_one_report_with_five_fields() -> void:
	_session(_store(), "boot\nERROR: boom\n")
	var next: CrashStore = _store()
	next.begin("0.2.0+0", "windows", false)
	var report: Dictionary = next.pending()
	assert_array(report.keys()).contains_exactly_in_any_order(["build_id", "platform", "signal", "log_tail", "session_kind"])
	assert_str(str(report["build_id"])).is_equal("0.1.0+0")   # the build that crashed, not this one
	assert_str(str(report["signal"])).is_equal(CrashStore.SIGNAL_UNCLEAN)
	assert_str(str(report["session_kind"])).is_equal("menu")
	assert_str(str(report["log_tail"])).contains("ERROR: boom")
	assert_bool(Saves.try_exists(next.tail_path())).is_false()


func test_notes_and_the_crash_handler_mark_reach_the_report() -> void:
	var store: CrashStore = _store()
	_session(store, "handle_crash: Program crashed with signal 11\n")
	store.note("session_kind", "offline")
	store.note("build_id", "0.1.0+0/0a1b2c3d")
	var next: CrashStore = _store()
	next.begin("x", "windows", false)
	assert_str(str(next.pending()["signal"])).is_equal(CrashStore.SIGNAL_HANDLER)
	assert_str(str(next.pending()["session_kind"])).is_equal("offline")
	assert_str(str(next.pending()["build_id"])).is_equal("0.1.0+0/0a1b2c3d")


func test_a_clean_or_suspended_session_leaves_nothing() -> void:
	var store: CrashStore = _store()
	_session(store, "ERROR: boom\n")
	store.suspend()
	var next: CrashStore = _store()
	next.begin("x", "windows", false)
	assert_dict(next.pending()).is_empty()
	next.suspend()
	next.resume()   # back in the foreground: a death now counts again
	var third: CrashStore = _store()
	third.begin("x", "windows", false)
	assert_dict(third.pending()).is_not_empty()


func test_on_web_a_marker_without_an_error_line_is_not_a_crash() -> void:
	_session(_store(), "info only\n", true)
	var next: CrashStore = _store()
	next.begin("x", "web", true)
	assert_dict(next.pending()).is_empty()


func test_blocked_storage_is_quietly_nothing() -> void:
	Saves.simulate_unavailable = true
	var store: CrashStore = _store()
	store.begin("x", "web", true)
	assert_dict(store.pending()).is_empty()
