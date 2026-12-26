extends GdUnitTestSuite
## UX-42: a failed write never costs the old file (06 s8 Save/Load).

var DIR: String = "user://test_safe_file_%d" % OS.get_process_id()   # two checkouts run at once
var PATH: String = DIR.path_join("a.bin")


func before_test() -> void:
	var _m: Error = DirAccess.make_dir_recursive_absolute(DIR)
	_wipe()


func after_test() -> void:
	SafeFile.store = Callable()
	SafeFile.move = Callable()
	_wipe()
	var _r: Error = DirAccess.remove_absolute(DIR)


func _wipe() -> void:
	for f: String in DirAccess.get_files_at(DIR):
		var _r: Error = DirAccess.remove_absolute(DIR.path_join(f))
	for d: String in DirAccess.get_directories_at(DIR):
		var _d: Error = DirAccess.remove_absolute(DIR.path_join(d))


func _old() -> PackedByteArray:
	return PackedByteArray([1, 2, 3])


func _write_old() -> void:
	assert_int(SafeFile.write(PATH, _old())).is_equal(OK)


func test_write_creates_then_replaces_and_leaves_no_temporary_file() -> void:
	_write_old()
	assert_int(SafeFile.write(PATH, PackedByteArray([9, 9]))).is_equal(OK)
	assert_bool(FileAccess.get_file_as_bytes(PATH) == PackedByteArray([9, 9])).is_true()
	assert_bool(FileAccess.file_exists(PATH + SafeFile.TMP_SUFFIX)).is_false()


func test_a_refused_store_keeps_the_old_file() -> void:
	_write_old()
	SafeFile.store = func(_f: FileAccess, _b: PackedByteArray) -> bool: return false
	assert_int(SafeFile.write(PATH, PackedByteArray([7, 7, 7, 7]))).is_not_equal(OK)
	assert_bool(FileAccess.get_file_as_bytes(PATH) == _old()).is_true()
	assert_bool(FileAccess.file_exists(PATH + SafeFile.TMP_SUFFIX)).is_false()


func test_a_short_write_keeps_the_old_file() -> void:
	_write_old()
	SafeFile.store = func(f: FileAccess, b: PackedByteArray) -> bool: return f.store_buffer(b.slice(0, 1))
	assert_int(SafeFile.write(PATH, PackedByteArray([7, 7, 7, 7]))).is_not_equal(OK)
	assert_bool(FileAccess.get_file_as_bytes(PATH) == _old()).is_true()


func test_a_temporary_file_that_cannot_open_keeps_the_old_file() -> void:
	_write_old()
	var _d: Error = DirAccess.make_dir_recursive_absolute(PATH + SafeFile.TMP_SUFFIX)
	assert_int(SafeFile.write(PATH, PackedByteArray([7]))).is_not_equal(OK)
	assert_bool(FileAccess.get_file_as_bytes(PATH) == _old()).is_true()


const NEW: Array[int] = [9, 9, 9, 9]


## "Whole" for these tests: the last byte is what the writer put there.
func _whole(bytes: PackedByteArray) -> bool:
	return bytes == _old() or bytes == PackedByteArray(NEW)


func _raw(path: String, bytes: PackedByteArray) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _w: bool = f.store_buffer(bytes)
	f.close()


func _read() -> PackedByteArray:
	var p: String = SafeFile.pick(PATH, _whole)
	return PackedByteArray() if p.is_empty() else FileAccess.get_file_as_bytes(p)


## A rename that works `n` times; after that the process is "dead" (`delete_target`: it fails as Windows' rename can,
## having removed the target first).
func _dies_after(n: int, delete_target: bool) -> Callable:
	var left: Array[int] = [n]
	return func(from: String, to: String) -> Error:
		if left[0] > 0:
			left[0] -= 1
			return DirAccess.rename_absolute(from, to)
		if delete_target and FileAccess.file_exists(to):
			var _r: Error = DirAccess.remove_absolute(to)
		return FAILED


func test_no_rename_that_fails_loses_the_last_whole_copy(n: int, delete_target: bool,
		_test_parameters := [[0, false], [0, true], [1, false], [1, true]]) -> void:
	_write_old()
	SafeFile.move = _dies_after(n, delete_target)
	var err: Error = SafeFile.write(PATH, PackedByteArray(NEW), _whole)
	assert_bool(_whole(_read())).is_true()
	if err == OK:
		assert_bool(_read() == PackedByteArray(NEW)).is_true()
	SafeFile.move = Callable()                                    # the next save, after a restart
	assert_int(SafeFile.write(PATH, PackedByteArray(NEW), _whole)).is_equal(OK)
	assert_bool(_read() == PackedByteArray(NEW)).is_true()


func test_the_only_whole_copy_in_the_temporary_file_is_not_overwritten_by_the_next_save() -> void:
	_raw(PATH + SafeFile.TMP_SUFFIX, _old())                      # killed before the move into place
	assert_bool(_read() == _old()).is_true()
	assert_bool(SafeFile.exists(PATH)).is_true()
	SafeFile.store = func(f: FileAccess, b: PackedByteArray) -> bool: return f.store_buffer(b.slice(0, 1))
	assert_int(SafeFile.write(PATH, PackedByteArray(NEW), _whole)).is_not_equal(OK)
	assert_bool(_read() == _old()).is_true()


func test_a_damaged_file_falls_back_and_does_not_replace_the_backup() -> void:
	_write_old()
	assert_int(SafeFile.write(PATH, PackedByteArray(NEW), _whole)).is_equal(OK)
	assert_bool(FileAccess.get_file_as_bytes(PATH + SafeFile.BAK_SUFFIX) == _old()).is_true()
	_raw(PATH, PackedByteArray([5]))                              # a power cut
	assert_bool(_read() == _old()).is_true()
	SafeFile.move = _dies_after(0, true)
	var _e: Error = SafeFile.write(PATH, PackedByteArray(NEW), _whole)
	assert_bool(_whole(_read())).is_true()


func test_a_half_written_temporary_file_is_passed_over() -> void:
	_raw(PATH + SafeFile.BAK_SUFFIX, _old())                      # killed between the two renames
	_raw(PATH + SafeFile.TMP_SUFFIX, PackedByteArray([9]))
	assert_bool(_read() == _old()).is_true()


## Another reader (a scanner, a sync client) holds a file open: Windows refuses the move, Linux allows it.
func test_a_held_file_never_costs_the_save(suffix: String, _test_parameters := [[""], [".tmp"], [".bak"]]) -> void:
	_write_old()
	assert_int(SafeFile.write(PATH, _old(), _whole)).is_equal(OK)  # so that a .bak exists too
	if suffix == ".tmp":
		_raw(PATH + suffix, PackedByteArray([1]))
	var held: FileAccess = FileAccess.open(PATH + suffix, FileAccess.READ)
	var err: Error = SafeFile.write(PATH, PackedByteArray(NEW), _whole)
	assert_bool(_whole(_read())).is_true()
	if err == OK:
		assert_bool(_read() == PackedByteArray(NEW)).is_true()
	held.close()
