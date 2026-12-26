class_name SafeFile extends RefCounted
## UX-42: replaces a file so that no failure and no kill costs the last whole copy (06 s8 Save/Load). The new bytes go
## to `<path>.tmp` and are read back; the old file moves to `<path>.bak` (kept until the next write, for a power cut);
## only then does the temporary file take `path`, and the backup is put back if that fails. Godot's rename on Windows
## removes its target before it moves, so no step renames onto the only whole copy. `pick` reads in the order path,
## .tmp, .bak. `whole` (Callable(PackedByteArray) -> bool) tells a complete file from a damaged one; without it any
## non-empty file counts.

const TMP_SUFFIX: String = ".tmp"
const BAK_SUFFIX: String = ".bak"

## Test seams: Callable(FileAccess, PackedByteArray) -> bool in place of `FileAccess.store_buffer` (a full disk), and
## Callable(from, to) -> Error in place of the rename (a locked file, a kill).
static var store: Callable = Callable()
static var move: Callable = Callable()


static func exists(path: String) -> bool:
	return not pick(path).is_empty()


## The file to read for `path`: the first whole one of path, .tmp and .bak; else the first there is; "" when none.
static func pick(path: String, whole: Callable = Callable()) -> String:
	var first: String = ""
	for p: String in [path, path + TMP_SUFFIX, path + BAK_SUFFIX]:
		if not FileAccess.file_exists(p):
			continue
		if _whole(p, whole):
			return p
		if first.is_empty():
			first = p
	return first


static func write(path: String, bytes: PackedByteArray, whole: Callable = Callable()) -> Error:
	var tmp: String = path + TMP_SUFFIX
	var sound: bool = _whole(path, whole)
	if not sound and _whole(tmp, whole):   # the only whole copy is where the new bytes would go
		var kept: Error = _rename(tmp, path)
		if kept != OK:
			return kept
		sound = true
	var written: Error = _write_tmp(tmp, bytes)
	if written != OK:
		var _r: Error = DirAccess.remove_absolute(tmp)
		return written
	var bak: String = path + BAK_SUFFIX
	if sound:
		var aside: Error = _rename(path, bak)
		if aside != OK:
			return aside
	var moved: Error = _rename(tmp, path)
	if moved != OK and not FileAccess.file_exists(path) and _whole(bak, whole):
		var _b: Error = _rename(bak, path)
	return moved


static func _write_tmp(tmp: String, bytes: PackedByteArray) -> Error:
	var f: FileAccess = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var stored: bool = store.call(f, bytes) if store.is_valid() else f.store_buffer(bytes)
	var err: Error = f.get_error()
	f.close()
	if stored and err == OK and FileAccess.get_file_as_bytes(tmp) == bytes:
		return OK
	return err if err != OK else ERR_FILE_CANT_WRITE


static func _rename(from: String, to: String) -> Error:
	if not FileAccess.file_exists(from):
		return ERR_FILE_NOT_FOUND   # a rename would remove `to` first
	return move.call(from, to) if move.is_valid() else DirAccess.rename_absolute(from, to)


static func _whole(p: String, whole: Callable) -> bool:
	if not FileAccess.file_exists(p):
		return false
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(p)
	return not bytes.is_empty() and (not whole.is_valid() or whole.call(bytes))
