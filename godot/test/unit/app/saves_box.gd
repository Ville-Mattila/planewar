class_name AppSavesBox extends RefCounted
## UX-42 test helper: every suite that boots the app or writes a save slot does it in a folder of its own, never in the
## player's `user://saves`. `open` in `before_test`, `close` in `after_test`. `test_saves_isolation.gd` enforces it.


static func open(tag: String) -> void:
	MatchSaves.dir = "user://test_saves_%s_%d" % [tag, OS.get_process_id()]   # two checkouts run at once
	wipe()


static func wipe() -> void:
	assert(MatchSaves.dir != MatchSaves.DEFAULT_DIR, "open() first: this would delete the player's saves")
	if DirAccess.dir_exists_absolute(MatchSaves.dir):
		for f: String in DirAccess.get_files_at(MatchSaves.dir):
			var _r: Error = DirAccess.remove_absolute(MatchSaves.dir.path_join(f))


static func close() -> void:
	wipe()
	var _d: Error = DirAccess.remove_absolute(MatchSaves.dir)
	MatchSaves.dir = MatchSaves.DEFAULT_DIR
