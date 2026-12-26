extends GdUnitTestSuite
## UX-42: a failed write never costs the old file (06 s8 Save/Load).

const DIR: String = "user://test_safe_file"
const PATH: String = "user://test_safe_file/a.bin"


func before_test() -> void:
	var _m: Error = DirAccess.make_dir_recursive_absolute(DIR)
	var _r: Error = DirAccess.remove_absolute(PATH)


func after_test() -> void:
	SafeFile.store = Callable()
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
