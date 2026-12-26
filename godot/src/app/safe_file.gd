class_name SafeFile extends RefCounted
## UX-42: replaces a file so that a failed write never costs the old one (06 s8 Save/Load). The bytes go to `<path>.tmp`,
## `store_buffer` and `get_error` are checked, the length on disk is compared, and only then the temporary file is
## renamed over `path`. Any failure removes the temporary file and leaves `path` as it was.

const TMP_SUFFIX: String = ".tmp"

## Test seam: Callable(FileAccess, PackedByteArray) -> bool in place of `FileAccess.store_buffer` (a full disk).
static var store: Callable = Callable()


static func write(path: String, bytes: PackedByteArray) -> Error:
	var tmp: String = path + TMP_SUFFIX
	var f: FileAccess = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var stored: bool = store.call(f, bytes) if store.is_valid() else f.store_buffer(bytes)
	var err: Error = f.get_error()
	f.close()
	if not stored or err != OK or FileAccess.get_file_as_bytes(tmp).size() != bytes.size():
		var _r: Error = DirAccess.remove_absolute(tmp)
		return err if err != OK else ERR_FILE_CANT_WRITE
	var moved: Error = DirAccess.rename_absolute(tmp, path)
	if moved != OK:
		var _d: Error = DirAccess.remove_absolute(tmp)
	return moved
