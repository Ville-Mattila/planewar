extends GdUnitTestSuite
## UX-42: no suite touches the player's saves. A suite that boots the app or writes a slot must run in `AppSavesBox`,
## and only the box may point `MatchSaves.dir` anywhere.

const ROOT: String = "res://test"
const EXEMPT: PackedStringArray = ["saves_box.gd", "test_saves_isolation.gd"]
const SAVING: PackedStringArray = ["BootRoot.new(", "MatchSaves.write(", "MatchSaves.path(", "Autosave.make(", "SaveMenu.save(", ".save_file("]
const FORBIDDEN: PackedStringArray = ["MatchSaves.dir =", "MatchSaves.DEFAULT_DIR", "MatchSaves.QUICK]", "user://saves"]


func _scripts(dir: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for d: String in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir.path_join(d)))
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(".gd") and not EXEMPT.has(f):
			var _a: bool = out.append(dir.path_join(f))
	return out


func _any(text: String, needles: PackedStringArray) -> bool:
	for n: String in needles:
		if text.contains(n):
			return true
	return false


func test_every_suite_that_can_save_uses_its_own_folder() -> void:
	var seen: int = 0
	for path: String in _scripts(ROOT):
		var text: String = FileAccess.get_file_as_string(path)
		assert_bool(_any(text, FORBIDDEN)).override_failure_message("%s points at saves itself; use AppSavesBox" % path) \
				.is_false()
		if _any(text, SAVING):
			seen += 1
			assert_bool(text.contains("AppSavesBox.open(") and text.contains("AppSavesBox.close()")) \
					.override_failure_message("%s can save: AppSavesBox.open / close" % path).is_true()
	assert_int(seen).is_greater(8)   # the scan found the suites it is meant to hold
